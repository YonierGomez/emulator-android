// trackpad-scroll: hace que el scroll del trackpad funcione en la ventana nativa del emulador de Android.
//
// El problema: la ventana nativa convierte cada evento del trackpad en un gesto táctil. Resultado: al subir recarga
// la página, al bajar llega hasta el final (la inercia de macOS se convierte en más gestos) y no hay scroll lateral.
//
// La solución: este programa intercepta el scroll continuo del trackpad sobre la ventana del emulador, impide que la
// ventana lo reciba, y lo convierte en UN arrastre de ratón por gesto (pulsar al empezar, mover siguiendo los dedos,
// soltar al terminar). Ese arrastre sí funciona como un dedo real, en los dos ejes. Los eventos de inercia de macOS se
// descartan: al soltar, el "lanzamiento" lo hace Android con su propia física.
//
// Compilar: swiftc -swift-version 5 -O tools/trackpad-scroll.swift -o trackpad-scroll
// Uso:      trackpad-scroll [-v] [--info]
// Necesita el permiso de Accesibilidad / Monitoreo de entrada para la app que lo lanza (Terminal, Kiro…).
import ApplicationServices
import CoreGraphics
import Foundation

setvbuf(stdout, nil, _IOLBF, 0)
let verbose = CommandLine.arguments.contains("-v")
func log(_ s: String) {
    guard verbose else { return }
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
    print("\(f.string(from: Date())) \(s)")
}

// MARK: - Ventana del emulador
let titleBar: CGFloat = 28      // la barra de título no es pantalla del teléfono
let edgeMargin: CGFloat = 30    // al acercarse al borde se "recoloca el dedo" en el centro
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

// MARK: - Arrastre
var dragging = false
var cur = CGPoint.zero
var origin = CGPoint.zero
var idleTimer: DispatchSourceTimer?

func post(_ type: CGEventType, _ p: CGPoint) {
    guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { return }
    e.setIntegerValueField(.mouseEventClickState, value: 1)
    e.post(tap: .cghidEventTap)
}

func beginDrag(at p: CGPoint) {
    if releasing { finishRelease() }                // un gesto nuevo llega mientras el anterior se asienta
    origin = p; cur = p; dragging = true
    post(.leftMouseDown, p)
    log("dedo abajo en \(Int(p.x)),\(Int(p.y))")
}

// Android lanza ("fling") el contenido según la velocidad del dedo al soltar. Un dedo que se detiene antes de levantarse
// no lanza nada. Se imita eso: unos 130 ms quieto y luego se suelta, así el scroll para donde paran los dedos.
let settleSteps = 5
let settleGap = 0.026
var releasing = false
var releaseGeneration = 0

func finishRelease() {
    guard releasing else { return }
    releasing = false
    post(.leftMouseUp, cur)
    CGWarpMouseCursorPosition(origin)               // el cursor vuelve a donde estaba
    CGAssociateMouseAndMouseCursorPosition(1)
    log("dedo arriba")
}

func endDrag(settle: Bool = true) {
    guard dragging else { return }
    dragging = false
    idleTimer?.cancel(); idleTimer = nil
    releasing = true
    releaseGeneration += 1
    let gen = releaseGeneration
    if !settle { finishRelease(); return }
    for i in 1...settleSteps {
        DispatchQueue.main.asyncAfter(deadline: .now() + settleGap * Double(i)) {
            guard releasing, gen == releaseGeneration else { return }
            post(.leftMouseDragged, cur)            // misma posición: velocidad cero
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + settleGap * Double(settleSteps + 1)) {
        guard gen == releaseGeneration else { return }
        finishRelease()
    }
}

func scheduleIdleEnd() {
    idleTimer?.cancel()
    let t = DispatchSource.makeTimerSource(queue: .main)
    t.schedule(deadline: .now() + 0.35)
    t.setEventHandler { endDrag() }                 // red de seguridad si se pierde el evento "ended"
    t.resume(); idleTimer = t
}

func move(dx: CGFloat, dy: CGFloat, in rect: CGRect) {
    let safe = CGRect(x: rect.minX + edgeMargin, y: rect.minY + titleBar + edgeMargin,
                      width: rect.width - 2 * edgeMargin, height: rect.height - titleBar - 2 * edgeMargin)
    var next = CGPoint(x: cur.x + dx, y: cur.y + dy)
    if !safe.contains(next) {
        // Se acabó el espacio: se levanta el dedo y se vuelve a apoyar en el centro para seguir desplazando.
        // (Si Android lanza el contenido al levantar, el nuevo toque lo detiene al instante.)
        post(.leftMouseUp, cur)
        cur = CGPoint(x: safe.midX, y: safe.midY)
        post(.leftMouseDown, cur)
        next = CGPoint(x: cur.x + dx, y: cur.y + dy)
        next.x = min(max(next.x, safe.minX), safe.maxX); next.y = min(max(next.y, safe.minY), safe.maxY)
        log("dedo recolocado en el centro")
    }
    cur = next
    post(.leftMouseDragged, cur)
}

// MARK: - Interceptor de scroll
var tapRef: CFMachPort?

let callback: CGEventTapCallBack = { _, type, event, _ in
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = tapRef { CGEvent.tapEnable(tap: t, enable: true) }
        return Unmanaged.passUnretained(event)
    }
    guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
    // La rueda de un ratón normal no es "continua": se deja pasar tal cual.
    guard event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 else { return Unmanaged.passUnretained(event) }
    guard let rect = currentRect(), rect.contains(event.location), event.location.y > rect.minY + titleBar else {
        if dragging { endDrag() }
        return Unmanaged.passUnretained(event)
    }

    let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
    let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
    if momentum != 0 { return nil }                 // inercia de macOS: descartada

    let dy = CGFloat(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
    let dx = CGFloat(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
    log("scroll fase=\(phase) dx=\(Int(dx)) dy=\(Int(dy))")

    switch phase {
    case 128:                                       // mayBegin: dos dedos apoyados
        break
    case 1:                                         // began
        if dragging { endDrag() }
        beginDrag(at: event.location)
        if dx != 0 || dy != 0 { move(dx: dx, dy: dy, in: rect) }
    case 4, 8:                                      // ended / cancelled
        if dragging {
            if dx != 0 || dy != 0 { move(dx: dx, dy: dy, in: rect) }
            endDrag()
        }
    default:                                        // changed (2) o dispositivos sin fases (0)
        if !dragging { beginDrag(at: event.location) }
        if dx != 0 || dy != 0 { move(dx: dx, dy: dy, in: rect) }
        if phase == 0 { scheduleIdleEnd() }
    }
    return nil                                      // el evento original no llega a la ventana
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
let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
CGEvent.tapEnable(tap: tap, enable: true)

var signalSources: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let s = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    s.setEventHandler { endDrag(settle: false); exit(0) }   // nunca dejar el botón del ratón pulsado
    s.resume(); signalSources.append(s)
}
print("trackpad-scroll activo (pid \(getpid()))")
CFRunLoopRun()
