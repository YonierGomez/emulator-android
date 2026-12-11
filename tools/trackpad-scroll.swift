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
// Variables: TS_GAIN (ganancia, 1.0 por defecto), TS_SERIAL (emulator-5554), TS_MAX_WIDTH/TS_MAX_HEIGHT (1080x2424),
//            TS_WEB_PACKAGES (apps con el eje lateral al revés que las nativas; por defecto las de Chrome).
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
/// Ventanas normales (capa 0) visibles, de la de delante a la de atrás, y cuál de ellas es la pantalla del teléfono.
struct Screen {
    var windows: [(rect: CGRect, isPhone: Bool)] = []
    var phone: CGRect? { windows.first(where: { $0.isPhone })?.rect }
}
var screen = Screen()
var lastLookup = Date.distantPast

/// La pantalla del teléfono es la mayor ventana de qemu-system (la barra de herramientas es mucho más pequeña).
func lookupScreen() -> Screen {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return Screen() }
    var s = Screen(), phoneIndex: Int?
    for w in list {                                 // macOS las devuelve ordenadas de delante a atrás
        guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
        guard let dict = w[kCGWindowBounds as String], let r = CGRect(dictionaryRepresentation: dict as! CFDictionary) else { continue }
        let emu = (w[kCGWindowOwnerName as String] as? String)?.hasPrefix("qemu-system") ?? false
        if emu, r.width > 150, r.height > 300,
           phoneIndex == nil || r.width * r.height > s.windows[phoneIndex!].rect.width * s.windows[phoneIndex!].rect.height {
            phoneIndex = s.windows.count
        }
        s.windows.append((r, false))
    }
    if let i = phoneIndex { s.windows[i].isPhone = true }
    return s
}

func refreshScreen(force: Bool = false) {
    if force || Date().timeIntervalSince(lastLookup) > 1.0 { screen = lookupScreen(); lastLookup = Date() }
}

/// ¿El puntero está sobre la pantalla del teléfono y no hay otra ventana encima? Antes bastaba con estar dentro del
/// rectángulo, así que una ventana del Mac que tapara el emulador se quedaba sin scroll.
func overPhone(_ p: CGPoint) -> CGRect? {
    guard let top = screen.windows.first(where: { $0.rect.contains(p) }), top.isPhone,
          p.y > top.rect.minY + titleBar else { return nil }
    return top.rect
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

// MARK: - App en primer plano (para el sentido del scroll lateral)
// Las apps de Android y Chrome leen el eje horizontal de la rueda (HSCROLL) con signos opuestos (medido en el
// emulador): con el mismo evento, una lista nativa (RecyclerView, Compose) se mueve a un lado y una página de Chrome al
// otro. Por eso hay que saber qué app está delante. Otra shell de adb consulta la ventana enfocada cada medio segundo
// (`dumpsys window displays` tarda ~6 ms en el emulador).
let webPackages = Set((env["TS_WEB_PACKAGES"] ?? "com.android.chrome,com.chrome.beta,com.chrome.dev,com.chrome.canary")
    .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
var foregroundPackage = ""
var focusWatcher: Process?
var focusBuffer = ""

func startFocusWatcher() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["adb", "-s", serial, "shell",
                   "while :; do dumpsys window displays 2>/dev/null | grep -m1 mCurrentFocus; sleep 0.5; done"]
    let out = Pipe()
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { h in
        let chunk = String(decoding: h.availableData, as: UTF8.self)
        DispatchQueue.main.async {
            focusBuffer += chunk
            while let nl = focusBuffer.firstIndex(of: "\n") {
                let line = String(focusBuffer[..<nl]); focusBuffer.removeSubrange(...nl)
                // mCurrentFocus=Window{cf3f792 u0 com.android.vending/com.google...MainActivity}
                guard let r = line.range(of: #" u\d+ [^ /}]+"#, options: .regularExpression) else { continue }
                let pkg = String(line[r].split(separator: " ").last ?? "")
                if pkg != foregroundPackage { foregroundPackage = pkg; log("app en primer plano: \(pkg)") }
            }
        }
    }
    p.terminationHandler = { _ in
        out.fileHandleForReading.readabilityHandler = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { startFocusWatcher() }
    }
    do { try p.run(); focusWatcher = p } catch {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { startFocusWatcher() }
    }
}

/// Signo de HSCROLL para que el contenido siga a los dedos, como en el eje vertical.
/// Apps nativas: HSCROLL positivo mueve el contenido a la izquierda, así que va el delta de los dedos cambiado de signo.
/// Chrome: al revés que las apps nativas, así que va el delta tal cual.
func hscrollSign() -> Double { webPackages.contains(foregroundPackage) ? 1 : -1 }

// MARK: - Acumulador: como máximo una orden cada ~16 ms, aunque el trackpad envíe más eventos
var pendingX = 0.0, pendingY = 0.0
var phonePoint = CGPoint(x: phoneW / 2, y: phoneH / 2)
var sentCount = 0

func flush() {
    guard pendingX != 0 || pendingY != 0 else { return }
    let vx = pendingX, vy = pendingY                // ya en pasos de rueda de Android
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

// Fases de un gesto de trackpad (NSEvent.Phase): 1 began, 2 changed, 4 ended, 8 cancelled, 128 mayBegin.
// Fases de la inercia: 1 begin, 2 continue, 3 end.
// La decisión de "este gesto es del emulador" se toma al empezar el gesto y se mantiene hasta que acaba su inercia,
// como hace macOS con las ventanas. Si se decidiera evento a evento, al salir el puntero de la ventana durante la
// inercia la mitad del gesto iría a Android y la otra mitad a la ventana nativa (que lo convierte en arrastres).
var latched: CGRect?                                // ventana del teléfono si el gesto en curso es del emulador
var inGesture = false                               // hay un gesto de trackpad (o su inercia) en curso

func phoneRect(for event: CGEvent) -> CGRect? {
    let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
    let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
    if phase == 1 || phase == 128 {                 // empieza un gesto: decide con la lista de ventanas al día
        refreshScreen(force: true)
        latched = overPhone(event.location); inGesture = true
        return latched
    }
    if momentum == 1 { inGesture = true; return latched }        // la inercia sigue la decisión de su gesto
    if inGesture && (phase != 0 || momentum != 0) {
        if momentum == 3 { inGesture = false }
        return latched
    }
    // Sin fases (rueda de ratón o un gesto del que no vimos el comienzo): se decide evento a evento.
    refreshScreen()
    return overPhone(event.location)
}

let callback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = tapRef { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
    guard let rect = phoneRect(for: event) else { return Unmanaged.passUnretained(event) }

    // Sentido: los deltas siguen a los dedos (scroll "natural" de macOS). Con la rueda de Android, VSCROLL negativo
    // desplaza el contenido hacia arriba, igual que un delta negativo de los dedos. El eje lateral depende de la app.
    let hs = hscrollSign()
    if event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 {
        pendingY += Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) * unitsPerPoint
        pendingX += Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)) * unitsPerPoint * hs
    } else {
        // Rueda de un ratón: un "clic" de rueda del Mac = un paso de rueda de Android. Antes se dejaba pasar y la
        // ventana nativa la convertía en arrastres de dedo, con el mismo scroll tosco que el trackpad.
        pendingY += Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)) * gain
        pendingX += Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) * gain * hs
    }
    let px = (event.location.x - rect.minX) / rect.width * phoneW
    let py = (event.location.y - rect.minY - titleBar) / (rect.height - titleBar) * phoneH
    phonePoint = CGPoint(x: min(max(px, 1), phoneW - 1), y: min(max(py, 1), phoneH - 1))
    return nil                                      // la ventana no recibe el evento y no lo convierte en gestos
}

// MARK: - main
if CommandLine.arguments.contains("--info") {
    if let r = lookupScreen().phone { print("ventana del emulador: x=\(Int(r.minX)) y=\(Int(r.minY)) w=\(Int(r.width)) h=\(Int(r.height))"); exit(0) }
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
startFocusWatcher()
let ticker = DispatchSource.makeTimerSource(queue: .main)
ticker.schedule(deadline: .now(), repeating: flushInterval)
ticker.setEventHandler { flush() }
ticker.resume()

var signalSources: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { shell?.terminate(); focusWatcher?.terminate(); exit(0) }
    s.resume(); signalSources.append(s)
}
print("trackpad-scroll activo (pid \(getpid()), rueda real por adb, ganancia \(gain))")
CFRunLoopRun()
