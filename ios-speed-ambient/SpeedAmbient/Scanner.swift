import Foundation
import CoreBluetooth
import SwiftUI

struct CharacteristicRecord: Codable, Identifiable {
    var uuid: String
    var properties: [String]
    var valueHex: String?
    var error: String?
    var id: String { uuid }
}

struct ServiceRecord: Codable, Identifiable {
    var uuid: String
    var primary: Bool
    var characteristics: [CharacteristicRecord] = []
    var id: String { uuid }
}

struct DeviceRecord: Codable, Identifiable {
    let id: UUID
    var name: String
    var lastSeen: Date
    var rssi: Int
    var advertisement: [String: String]
    var services: [ServiceRecord] = []
    var discoveryStatus = "尚未探索"
    var inspectedAt: Date?
    var likelyLight: Bool {
        let nameMatch = name.lowercased()
        let manufacturer = advertisement[CBAdvertisementDataManufacturerDataKey]?.lowercased() ?? ""
        return ["lednet", "iotb", "zengge", "controller", "控制器"].contains { nameMatch.contains($0) }
            || manufacturer.contains("0865f0")
    }
}

final class Scanner: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var records: [DeviceRecord] = []
    @Published private(set) var scanning = false
    @Published private(set) var status = "等待藍牙"
    @Published private(set) var activeID: UUID?
    @Published private(set) var connected = false
    @Published private(set) var nearby: Set<UUID> = []
    @Published private(set) var storageError: String?
    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var wantsScan = true
    private var saveWork: DispatchWorkItem?
    private var connectionTimeout: DispatchWorkItem?
    private var pendingServices = Set<ObjectIdentifier>()
    private var discoveryErrors: [String] = []
    private var storageURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpeedAmbient", isDirectory: true)
            .appendingPathComponent("devices.json")
    }

    override init() {
        super.init()
        if FileManager.default.fileExists(atPath: storageURL.path) {
            do { records = try JSONDecoder().decode([DeviceRecord].self, from: Data(contentsOf: storageURL)) }
            catch { storageError = "讀取紀錄失敗：\(error.localizedDescription)" }
        }
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            status = "藍牙已就緒"
            if wantsScan { beginScan() }
        case .unauthorized: resetRadio("請在設定允許藍牙權限")
        case .poweredOff: resetRadio("請開啟藍牙")
        case .unsupported: resetRadio("此裝置不支援 BLE")
        case .resetting: resetRadio("藍牙重新啟動中")
        default: resetRadio("等待藍牙")
        }
    }

    private func resetRadio(_ message: String) {
        scanning = false
        status = message
        nearby.removeAll()
        if let id = activeID { update(id) { $0.discoveryStatus = message } }
        connectionTimeout?.cancel()
        activeID = nil
        connected = false
        pendingServices.removeAll()
        peripherals.removeAll()
    }

    func beginScan() {
        wantsScan = true
        guard central.state == .poweredOn, !scanning else { return }
        nearby.removeAll()
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanning = true
        status = "正在掃描 BLE 裝置"
    }

    func stopScan() {
        wantsScan = false
        if central.state == .poweredOn { central.stopScan() }
        scanning = false
        if central.state == .poweredOn { status = "掃描已暫停" }
        saveNow()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = peripheral.identifier
        peripherals[id] = peripheral
        nearby.insert(id)
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let advertisement = advertisementData.mapValues { Self.describe($0) }
        let now = Date()
        if let i = records.firstIndex(where: { $0.id == id }) {
            // Limit UI refresh and disk writes from repeated advertisements.
            guard now.timeIntervalSince(records[i].lastSeen) >= 1 || records[i].advertisement != advertisement else { return }
            records[i].lastSeen = now
            records[i].rssi = RSSI.intValue
            if let name, !name.isEmpty { records[i].name = name }
            records[i].advertisement.merge(advertisement) { _, new in new }
        } else {
            records.append(DeviceRecord(id: id, name: name ?? "未命名裝置", lastSeen: now,
                                        rssi: RSSI.intValue, advertisement: advertisement))
        }
        prune()
        scheduleSave()
    }

    func isNearby(_ id: UUID) -> Bool {
        guard nearby.contains(id), let item = records.first(where: { $0.id == id }) else { return false }
        return Date().timeIntervalSince(item.lastSeen) < 30
    }

    func connect(_ id: UUID) {
        guard central.state == .poweredOn else { return }
        guard activeID == nil, let peripheral = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            update(id) { $0.discoveryStatus = "請重新掃描並靠近裝置" }
            return
        }
        peripherals[id] = peripheral
        activeID = id
        connected = false
        discoveryErrors = []
        pendingServices.removeAll()
        peripheral.delegate = self
        update(id) { $0.discoveryStatus = "連線中…" }
        central.connect(peripheral, options: nil)
        armTimeout(id, seconds: 15)
    }

    private func armTimeout(_ id: UUID, seconds: Double) {
        connectionTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activeID == id else { return }
            self.update(id) { $0.discoveryStatus = "逾時，請確認裝置已通電且未被其他 App 佔用" }
            if let peripheral = self.peripherals[id] { self.central.cancelPeripheralConnection(peripheral) }
            self.activeID = nil
            self.connected = false
            self.pendingServices.removeAll()
        }
        connectionTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func disconnect() {
        guard let id = activeID else { return }
        connectionTimeout?.cancel()
        if let peripheral = peripherals[id] { central.cancelPeripheralConnection(peripheral) }
        update(id) { $0.discoveryStatus = "已中斷連線；探索紀錄已保留" }
        activeID = nil
        connected = false
        pendingServices.removeAll()
        saveNow()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard activeID == peripheral.identifier else { central.cancelPeripheralConnection(peripheral); return }
        connected = true
        update(peripheral.identifier) { $0.discoveryStatus = "探索服務中…" }
        armTimeout(peripheral.identifier, seconds: 20)
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        finishDisconnected(peripheral, message: error?.localizedDescription ?? "連線失敗")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        finishDisconnected(peripheral, message: error?.localizedDescription ?? "已斷線；探索紀錄已保留")
    }

    private func finishDisconnected(_ peripheral: CBPeripheral, message: String) {
        guard activeID == peripheral.identifier else { return }
        connectionTimeout?.cancel()
        update(peripheral.identifier) { $0.discoveryStatus = message }
        connected = false
        activeID = nil
        pendingServices.removeAll()
        saveNow()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard activeID == peripheral.identifier else { return }
        if let error {
            update(peripheral.identifier) { $0.discoveryStatus = "探索失敗：\(error.localizedDescription)" }
            connectionTimeout?.cancel()
            return
        }
        let services = peripheral.services ?? []
        pendingServices = Set(services.map { ObjectIdentifier($0) })
        update(peripheral.identifier) {
            $0.services = services.map { ServiceRecord(uuid: $0.uuid.uuidString, primary: $0.isPrimary) }
            $0.inspectedAt = Date()
            $0.discoveryStatus = services.isEmpty ? "未發現服務" : "探索特徵中…"
        }
        if services.isEmpty { connectionTimeout?.cancel(); saveNow() }
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard activeID == peripheral.identifier else { return }
        if let error { discoveryErrors.append("\(service.uuid): \(error.localizedDescription)") }
        let items = (service.characteristics ?? []).map {
            CharacteristicRecord(uuid: $0.uuid.uuidString, properties: Self.properties($0.properties))
        }
        pendingServices.remove(ObjectIdentifier(service))
        update(peripheral.identifier) { record in
            if let index = record.services.firstIndex(where: { $0.uuid == service.uuid.uuidString }) {
                record.services[index].characteristics = items
            }
            if pendingServices.isEmpty {
                record.discoveryStatus = discoveryErrors.isEmpty ? "探索完成" : "部分探索失敗：" + discoveryErrors.joined(separator: " / ")
                record.inspectedAt = Date()
            }
        }
        if pendingServices.isEmpty { connectionTimeout?.cancel(); saveNow() }
    }

    func readReadable(_ id: UUID) {
        guard activeID == id, connected, let peripheral = peripherals[id], pendingServices.isEmpty else { return }
        for service in peripheral.services ?? [] {
            for characteristic in service.characteristics ?? [] where characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard activeID == peripheral.identifier, let service = characteristic.service else { return }
        update(peripheral.identifier) { record in
            guard let s = record.services.firstIndex(where: { $0.uuid == service.uuid.uuidString }),
                  let c = record.services[s].characteristics.firstIndex(where: { $0.uuid == characteristic.uuid.uuidString }) else { return }
            record.services[s].characteristics[c].valueHex = characteristic.value.map(Self.hex)
            record.services[s].characteristics[c].error = error?.localizedDescription
        }
    }

    private func update(_ id: UUID, _ change: (inout DeviceRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
        scheduleSave()
    }

    private func prune() {
        guard records.count > 150 else { return }
        let removable = records.filter { $0.services.isEmpty && $0.id != activeID && !$0.likelyLight }
            .sorted { $0.lastSeen < $1.lastSeen }
        let remove = Set(removable.prefix(records.count - 150).map(\.id))
        records.removeAll { remove.contains($0.id) }
        for id in remove { peripherals.removeValue(forKey: id); nearby.remove(id) }
    }

    private func scheduleSave() {
        guard saveWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        do {
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(records).write(to: storageURL, options: .atomic)
            storageError = nil
        } catch { storageError = "儲存失敗：\(error.localizedDescription)" }
    }

    func export(_ record: DeviceRecord) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("SpeedAmbient-BLE-\(record.id.uuidString.prefix(8)).json")
        try encoder.encode(record).write(to: url, options: .atomic)
        return url
    }

    private static func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined() }
    private static func describe(_ value: Any) -> String {
        if let data = value as? Data { return hex(data) }
        if let uuid = value as? CBUUID { return uuid.uuidString }
        if let data = value as? [CBUUID: Data] {
            return data.map { "\($0.key.uuidString): \(hex($0.value))" }.sorted().joined(separator: ", ")
        }
        if let array = value as? [Any] { return array.map(describe).joined(separator: ", ") }
        return String(describing: value)
    }
    private static func properties(_ properties: CBCharacteristicProperties) -> [String] {
        let mapping: [(CBCharacteristicProperties, String)] = [
            (.broadcast, "Broadcast"), (.read, "Read"), (.writeWithoutResponse, "Write Without Response"),
            (.write, "Write"), (.notify, "Notify"), (.indicate, "Indicate"),
            (.authenticatedSignedWrites, "Signed Writes"), (.extendedProperties, "Extended Properties"),
            (.notifyEncryptionRequired, "Notify (Encrypted)"), (.indicateEncryptionRequired, "Indicate (Encrypted)")
        ]
        return mapping.filter { properties.contains($0.0) }.map { $0.1 }
    }
}
