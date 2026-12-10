// trackpad-scroll: hace que el scroll del trackpad funcione, de forma natural, en la ventana nativa del emulador.
//
// El problema: la ventana nativa convierte cada evento del trackpad en un gesto táctil. Al subir recarga la página, la
// inercia de macOS se convierte en más gestos (llega hasta el final) y no hay scroll lateral. scrcpy no tiene ese
// problema porque entrega a Android una RUEDA real, pero muestra el video por adb y se cierra cuando adb se cae.
//
// La solución: la ventana nativa (que no usa adb para mostrar nada) + este programa. Intercepta el scroll del trackpad
// sobre la ventana, impide que la ventana lo convierta en gestos, y lo reenvía a Android como eventos de rueda reales
// (`input mouse scroll`) por una shell de adb que se mantiene abierta. La inercia de macOS se reenvía tal cual, así que
// el frenado es el natural de un Mac. Si adb se cae, solo se pausa el scroll unos instantes: la ventana no se cierra.
//
// Compilar: swiftc -swift-version 5 -O tools/trackpad-scroll.swift -o trackpad-scroll
// Uso:      trackpad-scroll [-v] [--info]
// Variables: TS_GAIN (ganancia, 1.0 por defecto), TS_SERIAL (emulator-5554), TS_MAX_WIDTH/TS_MAX_HEIGHT (1080x2424).
// Necesita el permiso de Accesibilidad / Monitoreo de entrada para la app que lo lanza (Terminal, Kiro…).
import ApplicationServices
import CoreGraphics
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
signal(SIGPIPE, SIG_IGN)                           // escribir en una shell caída no debe matar el programa
let env = ProcessInfo.processInfo.environment
let verbose = CommandLine.arguments.contains("-v")
func log(_ s: String) {
    guard verbose else { return }
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
    print("\(f.string(from: Date())) \(s)")
}

// MARK: - Ajustes
let serial = env["TS_SERIAL"] ?? "emulator-5554"
let phoneW = Double(env["TS_MAX_WIDTH"] ?? "") ?? 1080
let phoneH = Double(env["TS_MAX_HEIGHT"] ?? "") ?? 2424
let gain = Double(env["TS_GAIN"] ?? "") ?? 1.0
// 1 paso de rueda de Android = 64 px CSS. Un punto de trackpad sobre la ventana equivale a ~1,03 px CSS (la ventana
// muestra el teléfono a ~0,37x y la densidad es ~2,63), así que 1 punto = 1,03 / 64 pasos.
let unitsPerPoint = 1.03 / 64.0 * gain
let titleBar: CGFloat = 28
let flushInterval = 1.0 / 60.0

// MARK: - Ventana del emulador
var windowRect: CGRect?
var lastLookup = Date.distantPast

/// Mayor ventana visible de qemu-system (la pantalla del teléfono; la barra de herramientas es mucho más pequeña).
func lookupWindow() -> CGRect? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
    var best: CGRect?
    for w in list {
        guard let owner = w[kCGWindowOwnerName as String] as? String, owner.hasPrefix("qemu-system") else { continue }
        guard (w[kCGWindowLayer as String] as? Int) == 0 else { continue }
        guard let dict = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: dict as! CFDictionary) else { continue }
        guard r.width > 150, r.height > 300 else { continue }
        if best == nil || r.width * r.height > best!.width * best!.height { best = r }
    }
    return best
}

func currentRect() -> CGRect? {
    if Date().timeIntervalSince(lastLookup) > 1.0 { windowRect = lookupWindow(); lastLookup = Date() }
    return windowRect
}

// MARK: - Shell de adb persistente
var shell: Process?
var shellInput: FileHandle?
var shellUp = false
var reconnectDelay = 0.5

func startShell() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["adb", "-s", serial, "shell"]
    let pipe = Pipe()
    p.standardInput = pipe
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    p.terminationHandler = { _ in
        DispatchQueue.main.async {
            shellUp = false; shellInput = nil
            log("shell de adb cerrada; reintento en \(reconnectDelay) s")
            DispatchQueue.main.asyncAfter(deadline: .now() + reconnectDelay) { startShell() }
            reconnectDelay = min(reconnectDelay * 2, 5)
        }
    }
    do {
        try p.run()
        shell = p; shellInput = pipe.fileHandleForWriting; shellUp = true
        log("shell de adb abierta (\(serial))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if shellUp { reconnectDelay = 0.5 } }
    } catch {
        log("no pude abrir adb: \(error)")
        DispatchQueue.main.asyncAfter(deadline: .now() + reconnectDelay) { startShell() }
        reconnectDelay = min(reconnectDelay * 2, 5)
    }
}

func send(_ line: String) {
    guard shellUp, let h = shellInput else { return }   // sin shell: se descarta (no se acumula retraso)
    try? h.write(contentsOf: Data((line + "\n").utf8))
}

// MARK: - Acumulador: como máximo una orden cada ~16 ms, aunque el trackpad envíe más eventos
var pendingX = 0.0, pendingY = 0.0
var phonePoint = CGPoint(x: phoneW / 2, y: phoneH / 2)
var sentCount = 0

func flush() {
    guard pendingX != 0 || pendingY != 0 else { return }
    let vx = pendingX * unitsPerPoint, vy = pendingY * unitsPerPoint
    pendingX = 0; pendingY = 0
    var cmd = "input mouse scroll \(Int(phonePoint.x)) \(Int(phonePoint.y))"
    if abs(vy) > 0.0005 { cmd += String(format: " --axis VSCROLL,%.4f", vy) }
    if abs(vx) > 0.0005 { cmd += String(format: " --axis HSCROLL,%.4f", vx) }
    guard cmd.contains("--axis") else { return }
    sentCount += 1
    if sentCount % 20 == 1 { log("→ \(cmd)") }
    send(cmd)
}

// MARK: - Interceptor de scroll
var tapRef: CFMachPort?

let callback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = tapRef { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
    // La rueda de un ratón normal no es "continua": se deja pasar tal cual (la ventana la maneja sola).
    guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return Unmanaged.passUnretained(event) }
    guard let rect = currentRect(), rect.contains(event.location), event.location.y > rect.minY + titleBar else {
        return Unmanaged.passUnretained(event)
    }

    // Sentido: los deltas siguen a los dedos (scroll "natural" de macOS). Con la rueda de Android, VSCROLL negativo
    // desplaza el contenido hacia arriba, igual que un delta negativo de los dedos.
    pendingY += Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
    pendingX += Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
    let px = (event.location.x - rect.minX) / rect.width * phoneW
    let py = (event.location.y - rect.minY - titleBar) / (rect.height - titleBar) * phoneH
    phonePoint = CGPoint(x: min(max(px, 1), phoneW - 1), y: min(max(py, 1), phoneH - 1))
    return nil                                      // la ventana no recibe el evento y no lo convierte en gestos
}

// MARK: - main
if CommandLine.arguments.contains("--info") {
    if let r = lookupWindow() { print("ventana del emulador: x=\(Int(r.minX)) y=\(Int(r.minY)) w=\(Int(r.width)) h=\(Int(r.height))"); exit(0) }
    print("no encuentro la ventana del emulador"); exit(1)
}

let mask = CGEventMask(1 << CGEventType.scrollWheel.rawValue)
guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                  eventsOfInterest: mask, callback: callback, userInfo: nil) else {
    FileHandle.standardError.write(Data("""
    No puedo interceptar el scroll: macOS no concede el permiso a este proceso.
    Ajustes del Sistema → Privacidad y seguridad → «Device Control and Data Access» (Accesibilidad / Monitoreo de
    entrada): activa la app que ejecuta esto (Terminal, Kiro…), y vuelve a ejecutarlo.\n
    """.utf8))
    exit(2)
}
tapRef = tap
CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0), .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)

startShell()
let ticker = DispatchSource.makeTimerSource(queue: .main)
ticker.schedule(deadline: .now(), repeating: flushInterval)
ticker.setEventHandler { flush() }
ticker.resume()

var signalSources: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { shell?.terminate(); exit(0) }
    s.resume(); signalSources.append(s)
}
print("trackpad-scroll activo (pid \(getpid()), rueda real por adb, ganancia \(gain))")
CFRunLoopRun()
