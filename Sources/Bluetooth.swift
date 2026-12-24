import SwiftUI
import CoreBluetooth
import Charts

struct Device: Identifiable {
    let peripheral: CBPeripheral
    var name: String
    var rssi: [Int]
    var id: UUID { peripheral.identifier }
}

final class BLE: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var devices: [Device] = []
    @Published var services: [CBService] = []
    @Published var values: [String: String] = [:]
    @Published var status = "Поиск…"
    @Published var history = UserDefaults.standard.dictionary(forKey: "ble") as? [String: String] ?? [:]
    private var central: CBCentralManager!

    override init() { super.init(); central = CBCentralManager(delegate: self, queue: .main) }

    func scan() {
        guard central.state == .poweredOn else { return }
        status = "Поиск…"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }
    func connect(_ p: CBPeripheral) { services = []; values = [:]; status = "Подключение…"; central.connect(p) }
    func disconnect(_ p: CBPeripheral) { central.cancelPeripheralConnection(p) }
    func key(_ c: CBCharacteristic) -> String { "\(c.service?.uuid.uuidString ?? "")/\(c.uuid.uuidString)" }
    private func addRSSI(_ value: Int, at i: Int) {
        devices[i].rssi = Array((devices[i].rssi + [value]).suffix(40))
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn { scan() } else { status = "Включите Bluetooth и разрешите доступ" }
    }
    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        guard rssi.intValue != 127 else { return }
        let name = p.name ?? ad[CBAdvertisementDataLocalNameKey] as? String ?? "Без имени"
        if let i = devices.firstIndex(where: { $0.id == p.identifier }) {
            addRSSI(rssi.intValue, at: i)
        } else {
            devices.append(Device(peripheral: p, name: name, rssi: [rssi.intValue]))
            history[p.identifier.uuidString] = name
            UserDefaults.standard.set(history, forKey: "ble")
        }
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        status = "Подключено"; p.delegate = self; p.discoverServices(nil)
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { status = "Не удалось подключиться" }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { status = "Отключено" }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        p.services?.forEach { p.discoverCharacteristics(nil, for: $0) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) { services.append(s) }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        values[key(c)] = c.value?.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
    func peripheral(_ p: CBPeripheral, didReadRSSI value: NSNumber, error: Error?) {
        if let i = devices.firstIndex(where: { $0.id == p.identifier }) { addRSSI(value.intValue, at: i) }
    }
}

struct BLEList: View {
    @StateObject private var ble = BLE()
    var body: some View {
        List {
            Section(ble.status) {
                ForEach(ble.devices) { d in
                    NavigationLink { DeviceView(ble: ble, id: d.id) } label: {
                        LabeledContent(d.name, value: "\(d.rssi.last ?? 0) dBm")
                    }
                }
            }
            Section("История") {
                ForEach(ble.history.sorted { $0.value < $1.value }, id: \.key) { item in
                    VStack(alignment: .leading) {
                        Text(item.value)
                        Text(item.key).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .onAppear { ble.scan() }
    }
}

struct DeviceView: View {
    @ObservedObject var ble: BLE
    let id: UUID
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        if let d = ble.devices.first(where: { $0.id == id }) {
            List {
                Section(ble.status) {
                    Text(d.id.uuidString).font(.caption).textSelection(.enabled)
                    Chart(Array(d.rssi.enumerated()), id: \.offset) {
                        LineMark(x: .value("Время", $0.offset), y: .value("RSSI", $0.element))
                    }.frame(height: 140)
                }
                ForEach(ble.services, id: \.self) { s in
                    Section(s.uuid.description) {
                        ForEach(s.characteristics ?? [], id: \.self) { c in
                            Button { read(d.peripheral, c) } label: {
                                LabeledContent(c.uuid.description, value: ble.values[ble.key(c)] ?? "—")
                            }
                        }
                    }
                }
            }
            .navigationTitle(d.name)
            .onAppear { ble.connect(d.peripheral) }
            .onDisappear { ble.disconnect(d.peripheral) }
            .onReceive(timer) { _ in if d.peripheral.state == .connected { d.peripheral.readRSSI() } }
        }
    }
    private func read(_ p: CBPeripheral, _ c: CBCharacteristic) {
        haptic()
        if c.properties.contains(.read) { p.readValue(for: c) }
        if c.properties.contains(.notify) || c.properties.contains(.indicate) { p.setNotifyValue(true, for: c) }
    }
}
