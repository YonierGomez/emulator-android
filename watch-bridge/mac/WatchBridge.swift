// WatchBridge: lado Mac del puente. Habla Bluetooth clásico con el Pixel Watch real (IOBluetooth)
// y retransmite el canal RFCOMM de Wear OS, byte a byte, hacia `fake_watch.py --relay PUERTO` por TCP.
//
// Compilar: swiftc -swift-version 5 -O WatchBridge.swift -o watch-bridge
//
// Comandos:
//   watch-bridge probe  <dirección>                    conecta (banda base) y muestra el estado
//   watch-bridge sdp    <dirección>                    consulta SDP y lista servicios/canales RFCOMM
//   watch-bridge bridge <dirección> <canal> <puerto>   abre RFCOMM <canal> y lo expone en 127.0.0.1:<puerto>
//
// La primera vez macOS muestra SU diálogo de emparejamiento (con el código que enseña el reloj): hay que pulsar "Conectar".
import Foundation
import IOBluetooth

setvbuf(stdout, nil, _IOLBF, 0)
func say(_ s: String) {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
    print("\(f.string(from: Date())) \(s)")
}
// Cierra canales abiertos antes de salir: si un RFCOMM queda abierto en bluetoothd, macOS rechaza
// todas las conexiones siguientes al reloj hasta quitar el emparejamiento y resetear el reloj.
var cleanupHooks: [() -> Void] = []
func cleanupAndExit(_ code: Int32) -> Never {
    cleanupHooks.forEach { $0() }
    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.7))
    exit(code)
}
func fail(_ s: String) -> Never { say("ERROR: \(s)"); cleanupAndExit(1) }

// Wear OS RFCOMM service que anuncia el reloj
let wearUUIDBytes: [UInt8] = [0x5E, 0x89, 0x45, 0xB0, 0x95, 0x25, 0x11, 0xE3, 0xA5, 0xE2, 0x08, 0x00, 0x20, 0x0C, 0x9A, 0x66]

func openDevice(_ addr: String) -> IOBluetoothDevice {
    let norm = addr.replacingOccurrences(of: ":", with: "-")
    guard let d = IOBluetoothDevice(addressString: norm) else { fail("dirección inválida: \(addr)") }
    say("dispositivo \(d.addressString ?? "?") nombre=\(d.name ?? "(sin nombre)") emparejado=\(d.isPaired()) conectado=\(d.isConnected())")
    return d
}

func connectBaseband(_ d: IOBluetoothDevice) {
    if d.isConnected() && d.isPaired() { say("ya conectado y emparejado"); return }
    if d.isConnected() {
        // Enlace viejo sin emparejar: macOS no pedirá emparejar sobre él. Se cierra y se reabre.
        say("conectado sin emparejar: cierro el enlace viejo y reconecto")
        _ = d.closeConnection()
        let end = Date().addingTimeInterval(5)
        while d.isConnected() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
    }
    say("abriendo conexión de banda base (si macOS pide emparejar, pulsa «Conectar»)…")
    let r = d.openConnection()
    if r != kIOReturnSuccess { fail("openConnection falló: 0x\(String(UInt32(bitPattern: r), radix: 16))") }
    say("conectado=\(d.isConnected()) emparejado=\(d.isPaired())")
}

final class NameQuery: NSObject {
    var done = false
    var status: IOReturn = -1
    @objc func remoteNameRequestComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        self.status = status; done = true
    }
}

// MARK: - SDP
final class SDPQuery: NSObject {
    var done = false
    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        say("SDP terminó, estado=\(status)")
        done = true
    }
}

func runSDP(_ d: IOBluetoothDevice) {
    let q = SDPQuery()
    let r = d.performSDPQuery(q)
    say("performSDPQuery → \(r)")
    let end = Date().addingTimeInterval(15)
    while !q.done && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.2)) }
    guard let services = d.services as? [IOBluetoothSDPServiceRecord] else { say("sin servicios (¿la consulta no respondió?)"); return }
    say("servicios: \(services.count)")
    for rec in services {
        var ch: BluetoothRFCOMMChannelID = 0
        let hasCh = rec.getRFCOMMChannelID(&ch) == kIOReturnSuccess
        say("• \(rec.getServiceName() ?? "(sin nombre)")  rfcomm=\(hasCh ? String(ch) : "-")")
    }
    let wear = IOBluetoothSDPUUID(bytes: wearUUIDBytes, length: 16)
    if let rec = d.getServiceRecord(for: wear) {
        var ch: BluetoothRFCOMMChannelID = 0
        if rec.getRFCOMMChannelID(&ch) == kIOReturnSuccess { say("★ servicio Wear OS en RFCOMM canal \(ch)") }
    } else { say("servicio Wear OS no encontrado en la caché de SDP de macOS") }
}

// MARK: - SDP directo por L2CAP (macOS solo responde desde su caché)
final class SDPLink: NSObject, IOBluetoothL2CAPChannelDelegate {
    let device: IOBluetoothDevice
    var channel: IOBluetoothL2CAPChannel?
    var response = Data()
    var gotResponse = false
    var alive = true

    init(device: IOBluetoothDevice) { self.device = device }

    func closeLink() {
        alive = false
        _ = channel?.close()
        channel = nil
    }

    func open() -> Bool {
        var ch: IOBluetoothL2CAPChannel?
        let r = device.openL2CAPChannelSync(&ch, withPSM: 1, delegate: self)
        channel = ch
        say("SDP/L2CAP abierto → \(r)")
        return r == kIOReturnSuccess
    }

    /// Pide al reloj el registro del servicio Wear OS y devuelve el canal RFCOMM (nil si aún no existe).
    func queryWearChannel() -> UInt8? {
        guard let channel = channel else { return nil }
        var pdu: [UInt8] = [0x06, 0x00, 0x01, 0x00, 0x1D]            // ServiceSearchAttributeRequest, TID=1, len=29
        pdu += [0x35, 0x11, 0x1C] + wearUUIDBytes                     // patrón: UUID128 del servicio Wear OS
        pdu += [0x03, 0xF0]                                           // máx. bytes de atributos
        pdu += [0x35, 0x05, 0x0A, 0x00, 0x00, 0xFF, 0xFF]             // todos los atributos
        pdu += [0x00]                                                 // sin continuación
        response = Data(); gotResponse = false
        let r = channel.writeSync(&pdu, length: UInt16(pdu.count))
        if r != kIOReturnSuccess { say("  SDP: writeSync falló \(r)"); alive = false; return nil }
        let end = Date().addingTimeInterval(4)
        while !gotResponse && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
        guard gotResponse else { say("  SDP: sin respuesta"); return nil }
        say("  SDP respuesta \(response.count) bytes: " + response.map { String(format: "%02x", $0) }.joined())
        // Busca ProtocolDescriptorList: ... 19 00 03 08 <canal>  (UUID16 RFCOMM + uint8)
        let b = [UInt8](response)
        if b.count >= 5 {
            for i in 0..<(b.count - 4) where b[i] == 0x19 && b[i+1] == 0x00 && b[i+2] == 0x03 && b[i+3] == 0x08 { return b[i+4] }
        }
        return nil
    }

    func l2capChannelData(_ l2capChannel: IOBluetoothL2CAPChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        response.append(Data(bytes: dataPointer, count: dataLength)); gotResponse = true
    }
    func l2capChannelClosed(_ l2capChannel: IOBluetoothL2CAPChannel!) { say("SDP/L2CAP cerrado por el reloj"); alive = false }
}

// MARK: - Puente RFCOMM ⇄ TCP
final class Bridge: NSObject, IOBluetoothRFCOMMChannelDelegate {
    let device: IOBluetoothDevice
    let channelID: UInt8
    let port: UInt16
    var rfcomm: IOBluetoothRFCOMMChannel?
    var client: Int32 = -1
    var listenFD: Int32 = -1
    var toWatch = 0, fromWatch = 0

    var candidates: [UInt8] = []
    var current = 0
    var openedOK = false
    var attemptToken = 0
    var sdpLink: SDPLink?

    init(device: IOBluetoothDevice, channel: UInt8, port: UInt16) {
        self.device = device; self.channelID = channel; self.port = port
    }

    /// Un solo enlace SDP (L2CAP PSM 1) que se mantiene abierto y pregunta al reloj por el servicio Wear OS
    /// hasta que lo publique. Devuelve el canal RFCOMM, o nil si no aparece en `timeout` segundos.
    func discoverChannel(timeout: TimeInterval) -> UInt8? {
        let end = Date().addingTimeInterval(timeout)
        func pause(_ t: TimeInterval) { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(t)) }
        while Date() < end {
            if sdpLink == nil || !(sdpLink!.alive) {
                sdpLink?.closeLink()
                let l = SDPLink(device: device)
                if l.open() { sdpLink = l } else { sdpLink = nil; pause(1.5); continue }
            }
            if let ch = sdpLink!.queryWearChannel() { return ch }
            say("SDP: el reloj aún no publica el servicio Wear OS")
            pause(1.5)
        }
        return nil
    }

    /// channel == 0 → descubre el canal por SDP (y si no aparece, prueba candidatos en paralelo).
    func start() {
        cleanupHooks.append { [self] in
            say("cerrando canales antes de salir…")
            rfcomm?.close()
            for (_, c) in pending { _ = c.close() }
            sdpLink?.closeLink()
        }
        // Espera (hasta 60 s) a que macOS termine de emparejar: el diálogo «Conectar» se resuelve aquí.
        let end = Date().addingTimeInterval(60)
        while !device.isPaired() && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1)) }
        say("emparejado=\(device.isPaired()) conectado=\(device.isConnected())")
        if channelID != 0 {
            lazyList = [channelID]
        } else if let ch = discoverChannel(timeout: 45) {
            say("★ el reloj publica Wear OS en RFCOMM canal \(ch)")
            lazyList = [ch]
        } else {
            say("SDP no devolvió el servicio; probaré canales candidatos")
            lazyList = [5, 4, 6, 3, 7, 2, 8]
        }
        // Volvemos a lógica lazy: esperar TCP del emulador antes de abrir RFCOMM
        listenTCP()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [self] _ in
            guard !rfcommRequested else { return }
            if sdpLink == nil || !(sdpLink!.alive) {
                sdpLink?.closeLink()
                let l = SDPLink(device: device)
                sdpLink = l.open() ? l : nil
            }
        }
    }

    var lazyList: [UInt8] = []
    var rfcommRequested = false
    var queued = Data()

    /// Se llama cuando el reloj falso conecta por TCP: ahora sí se abre el canal real.
    func openRealChannel() {
        guard !rfcommRequested else { return }
        rfcommRequested = true
        say("el teléfono abrió su canal → abro RFCOMM \(lazyList) con el reloj real")
        for ch in lazyList {
            var c: IOBluetoothRFCOMMChannel?
            let r = device.openRFCOMMChannelAsync(&c, withChannelID: ch, delegate: self)
            if let c = c { pending[ch] = c }
            say("openRFCOMMChannelAsync(canal \(ch)) → \(r)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [self] in
            if !openedOK { fail("ningún canal RFCOMM respondió en 20 s (¿el enlace con el reloj se cayó?)") }
        }
    }

    var pending: [UInt8: IOBluetoothRFCOMMChannel] = [:]

    func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        let id = rfcommChannel?.getID() ?? 0
        say("RFCOMM canal \(id): openComplete estado=\(error) mtu=\(rfcommChannel?.getMTU() ?? 0)")
        if error != kIOReturnSuccess { pending[id] = nil; return }
        if openedOK { rfcommChannel.close(); return }
        openedOK = true
        rfcomm = rfcommChannel
        for (ch, c) in pending where ch != id { c.close() }
        pending = [:]
        sdpLink?.closeLink(); sdpLink = nil
        say("★ RFCOMM abierto con el reloj real (canal \(id))")
        if !queued.isEmpty {
            var bytes = [UInt8](queued); queued = Data()
            say("volcando \(bytes.count) bytes encolados del teléfono")
            _ = rfcommChannel.writeSync(&bytes, length: UInt16(bytes.count))
        }
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        fromWatch += dataLength
        say("reloj → teléfono \(dataLength) bytes " + Data(bytes: dataPointer, count: min(dataLength, 24)).map { String(format: "%02x", $0) }.joined())
        guard client >= 0 else { say("  (sin cliente TCP; descartado)"); return }
        var off = 0
        while off < dataLength {
            let n = Darwin.write(client, dataPointer.advanced(by: off), dataLength - off)
            if n <= 0 { break }
            off += n
        }
    }

    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        say("RFCOMM cerrado por el reloj")
        if client >= 0 { close(client); client = -1 }
        exit(3)
    }

    func rfcommChannelWriteComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status error: IOReturn, bytesWritten length: Int) {}
    func rfcommChannelWriteComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status error: IOReturn) {}

    func listenTCP() {
        listenFD = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(listenFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if bound != 0 || listen(listenFD, 1) != 0 { fail("no se pudo escuchar en 127.0.0.1:\(port)") }
        say("listo: esperando al reloj falso en 127.0.0.1:\(port) (arranca fake_watch.py --relay \(port))")
        Thread.detachNewThread { [self] in
            while true {
                let c = accept(listenFD, nil, nil)
                if c < 0 { continue }
                say("reloj falso conectado por TCP")
                client = c
                DispatchQueue.main.async { [self] in openRealChannel() }
                var buf = [UInt8](repeating: 0, count: 4096)
                while true {
                    let n = read(c, &buf, buf.count)
                    if n <= 0 { break }
                    let chunk = Data(buf[0..<n])
                    DispatchQueue.main.async { [self] in
                        toWatch += n
                        say("teléfono → reloj \(n) bytes " + chunk.prefix(24).map { String(format: "%02x", $0) }.joined())
                        if rfcomm == nil { queued.append(chunk); say("  (canal real aún cerrado; encolado)"); return }
                        var off = 0
                        let mtu = Int(rfcomm?.getMTU() ?? 127)
                        while off < chunk.count {
                            let len = min(mtu, chunk.count - off)
                            var piece = [UInt8](chunk[off..<(off + len)])
                            let r = rfcomm?.writeSync(&piece, length: UInt16(len)) ?? kIOReturnError
                            if r != kIOReturnSuccess { say("  writeSync falló: \(r)"); break }
                            off += len
                        }
                    }
                }
                say("el reloj falso cerró la conexión TCP")
                close(c); client = -1
            }
        }
    }
}

// MARK: - Proxy Flow15 (reloj → teléfono)
// El reloj sale a internet durante la configuración por un servicio RFCOMM del "teléfono" (Flow15) que busca en el
// dispositivo con el que está emparejado: este Mac. Aquí se publica ese servicio y cada canal que abra el reloj
// se entrega por TCP a fake_watch.py (que abre el canal equivalente hacia la app del emulador).
// 6a1eafb1-61c0-42a0-8bb0-a336fb1c3f00 (servicio "Flow15" que el teléfono registra, visto en su logcat)
let flow15UUIDBytes: [UInt8] = [0x6A, 0x1E, 0xAF, 0xB1, 0x61, 0xC0, 0x42, 0xA0, 0x8B, 0xB0, 0xA3, 0x36, 0xFB, 0x1C, 0x3F, 0x00]
// fafbdd20-83f0-4389-addf-917ac9dae5b2 (servicio "Flow", el otro que registra el teléfono)
let flowUUIDBytes: [UInt8] = [0xFA, 0xFB, 0xDD, 0x20, 0x83, 0xF0, 0x43, 0x89, 0xAD, 0xDF, 0x91, 0x7A, 0xC9, 0xDA, 0xE5, 0xB2]

final class Flow15Proxy: NSObject, IOBluetoothRFCOMMChannelDelegate {
    let port: UInt16
    let wantedChannel: UInt8
    let uuidBytes: [UInt8]
    let serviceName: String
    var record: IOBluetoothSDPServiceRecord?
    var notification: IOBluetoothUserNotification?
    var sockets: [ObjectIdentifier: Int32] = [:]
    var channels: [ObjectIdentifier: IOBluetoothRFCOMMChannel] = [:]

    init(port: UInt16, channel: UInt8, uuidBytes: [UInt8], serviceName: String) {
        self.port = port; self.wantedChannel = channel; self.uuidBytes = uuidBytes; self.serviceName = serviceName
    }

    func start() {
        let uuid = IOBluetoothSDPUUID(bytes: uuidBytes, length: 16)
        let l2cap = IOBluetoothSDPUUID(uuid16: 0x0100)
        let rfcommU = IOBluetoothSDPUUID(uuid16: 0x0003)
        let chElem: [String: Any] = ["DataElementType": 1, "DataElementSize": 1, "DataElementValue": Int(wantedChannel)]
        let dict: [String: Any] = [
            "0001 - ServiceClassIDList": [uuid],
            "0004 - ProtocolDescriptorList": [[l2cap], [rfcommU, chElem]],
            "0100 - ServiceName*": serviceName,
        ]
        guard let rec = IOBluetoothSDPServiceRecord.publishedServiceRecord(with: dict) else { fail("no se pudo publicar Flow15 en SDP") }
        record = rec
        var ch: BluetoothRFCOMMChannelID = 0
        guard rec.getRFCOMMChannelID(&ch) == kIOReturnSuccess else { fail("el registro Flow15 no tiene canal RFCOMM") }
        say("Flow15 publicado en RFCOMM canal \(ch) (pedido \(wantedChannel))")
        notification = IOBluetoothRFCOMMChannel.register(forChannelOpenNotifications: self,
            selector: #selector(channelOpened(_:channel:)), withChannelID: ch,
            direction: kIOBluetoothUserNotificationChannelDirectionIncoming)
        cleanupHooks.append { [self] in
            say("proxy: cerrando canales antes de salir…")
            for (_, c) in channels { _ = c.close() }
            for (_, fd) in sockets { close(fd) }
            if let rec = record { rec.remove() }
        }
        say("proxy listo: esperando canales del reloj → TCP 127.0.0.1:\(port)")
    }

    @objc func channelOpened(_ note: IOBluetoothUserNotification, channel: IOBluetoothRFCOMMChannel) {
        say("proxy: el reloj abrió un canal Flow15 (mtu=\(channel.getMTU()))")
        channel.setDelegate(self)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        if r != 0 { say("proxy: fake_watch no responde en el puerto \(port); cierro el canal"); close(fd); _ = channel.close(); return }
        let id = ObjectIdentifier(channel)
        sockets[id] = fd; channels[id] = channel
        Thread.detachNewThread { [self] in
            var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = read(fd, &buf, buf.count)
                if n <= 0 { break }
                let chunk = Data(buf[0..<n])
                DispatchQueue.main.async {
                    var off = 0
                    let mtu = Int(channel.getMTU())
                    while off < chunk.count {
                        let len = min(mtu, chunk.count - off)
                        var piece = [UInt8](chunk[off..<(off + len)])
                        if channel.writeSync(&piece, length: UInt16(len)) != kIOReturnSuccess { break }
                        off += len
                    }
                }
            }
            DispatchQueue.main.async {
                say("proxy: el teléfono cerró el TCP; cierro el canal del reloj")
                _ = channel.close(); self.channels[id] = nil; self.sockets[id] = nil
            }
        }
    }

    func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        guard let fd = sockets[ObjectIdentifier(rfcommChannel)] else { return }
        var off = 0
        while off < dataLength {
            let n = Darwin.write(fd, dataPointer.advanced(by: off), dataLength - off)
            if n <= 0 { break }
            off += n
        }
    }
    func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        say("proxy: el reloj cerró un canal Flow15")
        let id = ObjectIdentifier(rfcommChannel)
        if let fd = sockets[id] { close(fd) }
        sockets[id] = nil; channels[id] = nil
    }
    func rfcommChannelWriteComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status error: IOReturn, bytesWritten length: Int) {}
    func rfcommChannelWriteComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status error: IOReturn) {}
}

// MARK: - Espía de conexiones entrantes (diagnóstico): registra cualquier canal que el reloj abra hacia el Mac
final class Sniffer: NSObject {
    var tokens: [IOBluetoothUserNotification?] = []
    func start() {
        tokens.append(IOBluetoothRFCOMMChannel.register(forChannelOpenNotifications: self, selector: #selector(rfcommIn(_:channel:))))
        tokens.append(IOBluetoothL2CAPChannel.register(forChannelOpenNotifications: self, selector: #selector(l2capIn(_:channel:))))
        tokens.append(IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:))))
        say("espía: vigilando RFCOMM, L2CAP y conexiones entrantes")
    }
    @objc func rfcommIn(_ n: IOBluetoothUserNotification, channel: IOBluetoothRFCOMMChannel) {
        say("ESPÍA RFCOMM entrante: canal \(channel.getID()) de \(channel.getDevice()?.addressString ?? "?")")
    }
    @objc func l2capIn(_ n: IOBluetoothUserNotification, channel: IOBluetoothL2CAPChannel) {
        say("ESPÍA L2CAP entrante: de \(channel.device?.addressString ?? "?")")
    }
    @objc func deviceConnected(_ n: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        say("ESPÍA dispositivo conectado: \(device.addressString ?? "?") (\(device.name ?? "sin nombre"))")
    }
}
var sniffer: Sniffer?

// MARK: - main
var signalSources: [DispatchSourceSignal] = []
let args = CommandLine.arguments
guard args.count >= 3 else {
    print("uso: watch-bridge probe|sdp <dir>   |   watch-bridge bridge <dir> <canal-rfcomm> <puerto>")
    exit(2)
}
for sig in [SIGINT, SIGTERM] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    src.setEventHandler { say("señal \(sig) recibida"); cleanupAndExit(0) }
    src.resume()
    signalSources.append(src)
}
if args[1] == "proxy" {
    // uso: proxy <puerto-TCP> [canal-RFCOMM]   (canal por defecto 12; usa uno distinto en cada ejecución, ver notas)
    guard let tcpPort = UInt16(args[2]) else { fail("uso: proxy <puerto> [canal]") }
    let chan: UInt8 = args.count >= 4 ? (UInt8(args[3]) ?? 12) : 12
    // Flow15 → TCP <puerto> en el canal <chan>;  Flow → TCP <puerto+1> en el canal <chan+1>
    let proxy15 = Flow15Proxy(port: tcpPort, channel: chan, uuidBytes: flow15UUIDBytes, serviceName: "Flow15")
    let proxyFlow = Flow15Proxy(port: tcpPort + 1, channel: chan + 1, uuidBytes: flowUUIDBytes, serviceName: "Flow")
    proxy15.start()
    proxyFlow.start()
    sniffer = Sniffer(); sniffer?.start()
    RunLoop.main.run()
    exit(0)
}
let device = openDevice(args[2])
switch args[1] {
case "name":
    // Prueba no intrusiva: pide el nombre remoto (no empareja).
    let q = NameQuery()
    let r = device.remoteNameRequest(q)
    let end = Date().addingTimeInterval(12)
    while !q.done && Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.2)) }
    say("remoteNameRequest → \(r)  completado=\(q.done) estado=\(q.status) nombre=\(device.name ?? "(ninguno)")")
case "findchannel":
    connectBaseband(device)
    let link = SDPLink(device: device)
    var opened = false
    for attempt in 1...6 {
        if link.open() { opened = true; break }
        say("apertura SDP/L2CAP falló (intento \(attempt)); reintento en 2 s")
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(2))
    }
    guard opened else { fail("no se pudo abrir L2CAP PSM 1 (SDP) en el reloj") }
    for attempt in 1...6 {
        if let ch = link.queryWearChannel() { say("★ servicio Wear OS en RFCOMM canal \(ch)"); break }
        say("intento \(attempt): aún no hay servicio Wear OS")
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(2))
    }
case "probe":
    connectBaseband(device)
case "sdp":
    connectBaseband(device)
    runSDP(device)
case "bridge":
    guard args.count >= 5, let port = UInt16(args[4]) else { fail("uso: bridge <dir> <canal|auto> <puerto>") }
    let ch: UInt8 = args[3] == "auto" ? 0 : (UInt8(args[3]) ?? 0)
    connectBaseband(device)
    let bridge = Bridge(device: device, channel: ch, port: port)
    bridge.start()
    RunLoop.main.run()
default:
    fail("comando desconocido: \(args[1])")
}
