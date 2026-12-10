// WatchScan: escanea anuncios BLE cercanos y muestra nombre, RSSI, datos del fabricante y servicios.
// Sirve para ver exactamente qué anuncia el Pixel Watch (para que el "reloj falso" lo imite).
//
// Compilar: swiftc -O WatchScan.swift -o watch-scan
// Uso:      ./watch-scan [segundos] [--google]     (--google = solo dispositivos con datos de Google)
import CoreBluetooth
import Foundation

let args = CommandLine.arguments.dropFirst()
let seconds = args.compactMap { Double($0) }.first ?? 15
let onlyGoogle = args.contains("--google")

func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

final class Scanner: NSObject, CBCentralManagerDelegate {
    var central: CBCentralManager!
    var seen: [UUID: String] = [:]

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            fputs("Escaneando \(Int(seconds)) s…\n", stderr)
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        case .unauthorized:
            fputs("SIN PERMISO de Bluetooth: Ajustes del Sistema → Privacidad y seguridad → Bluetooth → activa tu Terminal.\n", stderr)
            exit(2)
        case .poweredOff:
            fputs("El Bluetooth del Mac está apagado.\n", stderr); exit(2)
        default:
            fputs("Estado Bluetooth: \(c.state.rawValue)\n", stderr)
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        let mfr = (ad[CBAdvertisementDataManufacturerDataKey] as? Data) ?? Data()
        // Los dos primeros bytes de los datos del fabricante son el "company id" (little endian). Google = 0x00E0.
        let company = mfr.count >= 2 ? Int(mfr[0]) | (Int(mfr[1]) << 8) : -1
        let services = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.map { $0.uuidString } ?? []
        let sdata = (ad[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]) ?? [:]
        let isGoogle = company == 0x00E0 || sdata.keys.contains { $0.uuidString.uppercased().contains("FE2C") }
        if onlyGoogle && !isGoogle { return }

        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? "(sin nombre)"
        var line = "\(isGoogle ? "★" : " ") \(name)  rssi=\(rssi)  id=\(p.identifier.uuidString.prefix(8))"
        if !mfr.isEmpty { line += "\n    mfr(company=0x\(String(format: "%04X", company))): \(hex(mfr))" }
        if !services.isEmpty { line += "\n    services: \(services.joined(separator: ", "))" }
        for (k, v) in sdata { line += "\n    service-data \(k.uuidString): \(hex(v))" }
        if let tx = ad[CBAdvertisementDataTxPowerLevelKey] { line += "\n    tx-power: \(tx)" }
        if let conn = ad[CBAdvertisementDataIsConnectable] { line += "\n    connectable: \(conn)" }
        let key = line
        if seen[p.identifier] != key { seen[p.identifier] = key; print(line); fflush(stdout) }
    }
}

let scanner = Scanner()
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
    fputs("Fin. Dispositivos vistos: \(scanner.seen.count)\n", stderr)
    exit(0)
}
RunLoop.main.run()
