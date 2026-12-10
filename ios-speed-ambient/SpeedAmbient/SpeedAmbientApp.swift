import SwiftUI
import CoreBluetooth
import CoreLocation
import Combine
import UIKit

@main
struct SpeedAmbientApp: App {
    @StateObject private var scanner: Scanner
    @StateObject private var drive: SmartDrive
    init() {
        let scanner = Scanner()
        _scanner = StateObject(wrappedValue: scanner)
        _drive = StateObject(wrappedValue: SmartDrive(scanner: scanner))
    }
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = 1
    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                DeviceList(scanner: scanner)
                    .tabItem { Label("藍牙裝置", systemImage: "antenna.radiowaves.left.and.right") }.tag(0)
                SmartDriveView(model: drive, scanner: scanner)
                    .tabItem { Label("智慧駕駛", systemImage: "speedometer") }.tag(1)
            }
            .preferredColorScheme(.dark)
            .tint(Color(red: 0.34, green: 0.78, blue: 1))
            .onChange(of: scenePhase) { phase in
                if phase != .active { scanner.saveNow() } else { scanner.resumePreferredIfNeeded() }
                drive.phaseChanged(phase)
            }
        }
    }
}

struct DeviceList: View {
    @ObservedObject var scanner: Scanner
    @State private var query = ""
    @State private var onlyLights = false
    var filtered: [DeviceRecord] {
        scanner.records.filter { record in
            (!onlyLights || record.likelyLight) &&
            (query.isEmpty || record.name.localizedCaseInsensitiveContains(query) ||
             record.id.uuidString.localizedCaseInsensitiveContains(query) ||
             record.advertisement.values.contains { $0.localizedCaseInsensitiveContains(query) })
        }.sorted {
            if $0.likelyLight != $1.likelyLight { return $0.likelyLight }
            return $0.lastSeen > $1.lastSeen
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Image(systemName: scanner.scanning ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                                .font(.title2)
                                .foregroundStyle(scanner.scanning ? Color.cyan : Color.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(scanner.status).font(.headline)
                                Text("已發現 \(scanner.nearby.count) 個 · 儲存 \(scanner.records.count) 筆")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        Button {
                            scanner.scanning ? scanner.stopScan() : scanner.beginScan()
                        } label: {
                            Label(scanner.scanning ? "暫停掃描" : "開始掃描", systemImage: scanner.scanning ? "pause.fill" : "play.fill")
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent)
                        if let error = scanner.storageError { Text(error).foregroundStyle(.orange).font(.caption) }
                    }.padding(.vertical, 6)
                    Toggle("僅顯示疑似燈具", isOn: $onlyLights)
                } footer: {
                    Text("首次設定或更換裝置才需手動掃描。")
                }
                Section("記憶裝置") {
                    LabeledContent("上次控制器", value: scanner.preferredName ?? (scanner.preferredID == nil ? "未設定" : "已記憶 UUID"))
                    Toggle("開啟 App 自動連線",isOn:Binding(get:{scanner.autoConnectEnabled},set:{scanner.setAutoConnect($0)}))
                    Button("連線記憶裝置") { scanner.connectPreferred() }
                        .disabled(scanner.preferredID == nil || scanner.activeID != nil)
                    if scanner.activeID != nil {
                        Button("中斷目前連線",role:.destructive) { scanner.disconnect() }
                    } else if scanner.preferredID != nil {
                        Button("清除記憶裝置",role:.destructive) { scanner.forgetPreferred() }
                    }
                    Text("只連線已確認的裝置 UUID；無法直接連線才短暫尋找同一裝置。").font(.caption).foregroundStyle(.secondary)
                }
                Section("裝置清單") {
                    if filtered.isEmpty {
                        Text("尚無符合條件的裝置").foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { device in
                        NavigationLink {
                            DeviceDetail(scanner: scanner, id: device.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(device.name).font(.headline).lineLimit(1)
                                    Spacer()
                                    if device.likelyLight {
                                        Text("疑似燈具").font(.caption2).padding(5)
                                            .background(Color.cyan.opacity(0.15), in: Capsule()).foregroundStyle(.cyan)
                                    }
                                }
                                HStack {
                                    Text(scanner.isNearby(device.id) ? "近期發現" : "歷史紀錄")
                                    Spacer()
                                    Text("\(device.rssi) dBm")
                                }.font(.caption).foregroundStyle(.secondary)
                                Text(device.id.uuidString).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                            }.padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Speed Ambient")
            .searchable(text: $query, prompt: "名稱、UUID、廣播資料")
        }
    }
}

struct DeviceDetail: View {
    @ObservedObject var scanner: Scanner
    let id: UUID
    @State private var exportURL: URL?
    @State private var showingShare = false
    @State private var exportError: String?
    var body: some View {
        Group {
            if let device = scanner.records.first(where: { $0.id == id }) {
                List {
                    Section("裝置資訊") {
                        LabeledContent("名稱", value: device.name)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("iOS 裝置 UUID").font(.caption).foregroundStyle(.secondary)
                            Text(id.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                        }
                        LabeledContent("訊號強度", value: "\(device.rssi) dBm")
                        LabeledContent("最後發現", value: device.lastSeen.formatted(date: .abbreviated, time: .standard))
                        Text(device.discoveryStatus).font(.footnote).foregroundStyle(.secondary)
                        if scanner.activeID == id {
                            Button("中斷連線", role: .destructive) { scanner.disconnect() }
                            if scanner.connected { Button("讀取可讀特徵值") { scanner.readReadable(id) } }
                        } else {
                            Button("連線並探索服務") { scanner.connect(id) }
                                .disabled(scanner.activeID != nil)
                        }
                    }
                    Section("廣播資料") {
                        if device.advertisement.isEmpty { Text("無資料").foregroundStyle(.secondary) }
                        ForEach(device.advertisement.keys.sorted(), id: \.self) { key in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(key.replacingOccurrences(of: "kCBAdvData", with: "")).font(.caption).foregroundStyle(.secondary)
                                Text(device.advertisement[key] ?? "").font(.footnote.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                    Section("GATT 服務與特徵") {
                        if device.services.isEmpty {
                            Text("連線探索後會列出 UUID 和可讀寫屬性。").foregroundStyle(.secondary)
                        }
                        ForEach(device.services) { service in
                            VStack(alignment: .leading, spacing: 9) {
                                Text("Service · \(service.uuid)").font(.subheadline.bold()).foregroundStyle(.cyan).textSelection(.enabled)
                                ForEach(service.characteristics) { characteristic in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(characteristic.uuid).font(.footnote.monospaced()).textSelection(.enabled)
                                        Text(characteristic.properties.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                                        if let hex = characteristic.valueHex {
                                            Text(hex.isEmpty ? "(空值)" : hex).font(.caption.monospaced()).textSelection(.enabled)
                                        }
                                        if let error = characteristic.error { Text(error).font(.caption).foregroundStyle(.orange) }
                                    }.padding(.leading, 10)
                                }
                            }.padding(.vertical, 4)
                        }
                        if let date = device.inspectedAt { Text("探索時間：\(date.formatted())").font(.caption).foregroundStyle(.secondary) }
                    }
                    Section("匯出診斷") {
                        Button {
                            do { exportURL = try scanner.export(device); showingShare = true; exportError = nil }
                            catch { exportError = error.localizedDescription }
                        } label: {
                            Label("匯出此裝置的 JSON", systemImage: "square.and.arrow.up")
                        }
                        if let exportError { Text(exportError).foregroundStyle(.orange) }
                        Text("只包含此裝置的藍牙資訊。你可儲存至檔案或手動分享給我。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else { Text("裝置紀錄已不存在") }
        }
        .navigationTitle("藍牙診斷")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingShare) {
            if let exportURL {
                VStack(spacing: 20) {
                    Image(systemName: "doc.text").font(.system(size: 40)).foregroundStyle(.cyan)
                    Text("診斷資料已準備完成").font(.headline)
                    ShareLink(item: exportURL) {
                        Label("分享或儲存 JSON", systemImage: "square.and.arrow.up")
                    }.buttonStyle(.borderedProminent)
                    Button("完成") { showingShare = false }
                }.padding(30).presentationDetents([.medium])
            }
        }
    }
}


enum DriveState: String, CaseIterable, Codable, Hashable {
    case idle, launch, accel, cruise, decel
    var title: String {
        switch self {
        case .idle: return "停等 / 靜止"
        case .launch: return "起步"
        case .accel: return "持續加速"
        case .cruise: return "穩定巡航"
        case .decel: return "減速"
        }
    }
}

enum DriveEffect: Int, CaseIterable, Codable, Hashable {
    case wave = 1, streamer = 3, breathe = 9
    var title: String {
        switch self {
        case .wave: return "波浪"
        case .streamer: return "流光"
        case .breathe: return "呼吸"
        }
    }
}

struct RGB: Codable, Equatable {
    var r: Double
    var g: Double
    var b: Double
    init(_ rgb: UInt32) {
        r = Double((rgb >> 16) & 255) / 255
        g = Double((rgb >> 8) & 255) / 255
        b = Double(rgb & 255) / 255
    }
    init(_ color: Color) {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        r = Double(red); g = Double(green); b = Double(blue)
    }
    var color: Color { Color(red: r, green: g, blue: b) }
    func mixed(with other: RGB, t: Double) -> RGB {
        var v = self
        v.r = r + (other.r-r)*t; v.g = g + (other.g-g)*t; v.b = b + (other.b-b)*t
        return v
    }
    func delta(_ other: RGB) -> Double { max(abs(r-other.r), max(abs(g-other.g), abs(b-other.b))) }
    var entry: [UInt8] {
        let red = min(1,max(0,r)), green = min(1,max(0,g)), blue = min(1,max(0,b))
        let hi = max(red,max(green,blue)), lo = min(red,min(green,blue)), d = hi-lo
        var h = 0.0
        if d > 0 {
            if hi == red { h = 60 * ((green-blue)/d).truncatingRemainder(dividingBy: 6) }
            else if hi == green { h = 60 * ((blue-red)/d+2) }
            else { h = 60 * ((red-green)/d+4) }
        }
        if h < 0 { h += 360 }
        let hs = (Int(h + 0.000000001) << 7) | Int((hi > 0 ? d/hi : 0)*100 + 0.000000001)
        return [0xA1, UInt8((hs >> 8) & 255), UInt8(hs & 255), UInt8(Int(hi*100 + 0.000000001))]
    }
}

struct DriveProfile: Codable, Equatable, Identifiable {
    var state: DriveState
    var effect: DriveEffect
    var speed: Double
    var colors: [RGB]
    var id: DriveState { state }
    static let defaults: [DriveProfile] = [
        .init(state: .idle, effect: .wave, speed: 14, colors: [RGB(0x2459B8),RGB(0x4862C9),RGB(0x6255B2)]),
        .init(state: .launch, effect: .wave, speed: 27, colors: [RGB(0x366AFF),RGB(0x36A8E7),RGB(0x65DADA)]),
        .init(state: .accel, effect: .streamer, speed: 43, colors: [RGB(0x4175EF),RGB(0x34A8FF),RGB(0x72DDEF)]),
        .init(state: .cruise, effect: .wave, speed: 29, colors: [RGB(0x3578D6),RGB(0x3A92D4),RGB(0x5EB9C7)]),
        .init(state: .decel, effect: .wave, speed: 17, colors: [RGB(0x5068B7),RGB(0x6657B8),RGB(0x927ACB)])
    ]
}

struct LightScene: Equatable {
    var effect: DriveEffect
    var speed: Int
    var brightness: Int
    var direction: Int
    var colors: [RGB]
    func interpolated(to other: LightScene, progress t: Double) -> LightScene {
        if t >= 1 { return other }
        let u = t*t*(3-2*t)
        return LightScene(effect: effect, speed: Int((Double(speed)+Double(other.speed-speed)*u).rounded()),
                          brightness: Int((Double(brightness)+Double(other.brightness-brightness)*u).rounded()),
                          direction: direction, colors: zip(colors,other.colors).map { $0.0.mixed(with:$0.1,t:u) })
    }
    var payload: Data {
        var bytes: [UInt8] = [0xE1,0x01,0,UInt8(brightness),UInt8(effect.rawValue),0,UInt8(direction),100,UInt8(speed),0,0xA1,0,0,0,UInt8(colors.count)]
        bytes += colors.flatMap { $0.entry }
        return Data(bytes)
    }
    func packet(sequence: UInt8, command: UInt8) -> Data {
        let body = payload
        return Data([0,sequence,0x80,0,UInt8(body.count >> 8),UInt8(body.count & 255),UInt8(body.count+1),command]) + body
    }
}

struct DriveDetector {
    var state: DriveState?
    var acceleration = 0.0
    private var previous: (Double, Date)?
    private var entered = Date.distantPast
    private var candidate: DriveState?
    private var candidateAt = Date.distantPast
    mutating func reset() { self = DriveDetector() }
    mutating func update(_ v: Double, at now: Date) {
        guard v.isFinite, v >= 0 else { return }
        guard let prev = previous else {
            previous = (v,now); state = v <= 2.2 ? .idle : .cruise; entered = now; return
        }
        let dt = now.timeIntervalSince(prev.1)
        guard dt >= 0.25 else { return }
        previous = (v, now)
        if dt > 5 {
            acceleration = 0; candidate = nil; state = v <= 2.2 ? .idle : .cruise; entered = now; return
        }
        let a = max(-4,min(4,(v-prev.0)/(3.6*dt)))
        acceleration = 0.6*a+0.4*acceleration
        let next: DriveState
        if v <= 2.2 || (state == .idle && v < 4.5) { next = .idle }
        else if state == .idle { next = .launch }
        else if state == .launch && now.timeIntervalSince(entered)<4 { next = .launch }
        else if acceleration >= 0.45 || (state == .accel && acceleration >= 0.18) { next = .accel }
        else if acceleration <= -0.45 || (state == .decel && acceleration <= -0.18) { next = .decel }
        else { next = .cruise }
        if next == state { candidate = nil; return }
        if next != candidate { candidate = next; candidateAt = now; return }
        if now.timeIntervalSince(candidateAt) >= (next == .launch ? 1 : 2) {
            state = next; entered = now; candidate = nil
        }
    }
}

final class SmartDrive: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Source: String { case manual, gps, demo }
    @Published var barMode = true
    @Published private(set) var autoStartGPS = false
    private var autoStartPending = false
    var selectedModeVerified: Bool {
        barMode ? (barVerified && barCountConfirmed && barTarget) : verified.contains(.wave)
    }
    @Published var barCount = 100
    @Published private(set) var barCountConfirmed = false
    @Published var barReverse = false
    @Published var barCompatibility = false // false = documented paint opcode 0x0A
    @Published var barBrightness = 20.0
    @Published private(set) var barVerified = false
    @Published private(set) var barTestSpeeds = Set<Int>()
    @Published private(set) var barShrinkTested = false
    @Published private(set) var barInfo = "尚未讀取 LED 數量"
    @Published private(set) var barColorSpan = 60
    @Published private(set) var barLengths: [Int] = []
    @Published private(set) var barAnimatedSpeed = 0.0
    private var barAnimationAt = Date()
    private var barLast: SmoothBarFrame?
    private var barPreviousTest: Int?
    private var barQueryDeadline: Date?
    var barTarget: Bool {
        guard let id = scanner.activeID, let record = scanner.records.first(where: { $0.id == id }) else { return false }
        return record.name.uppercased().hasPrefix("IOTBT")
    }
    var barFrame: SmoothBarFrame {
        SmoothBarFrame(count:barCount,speed:barAnimatedSpeed,brightness:Int(barBrightness),
                       reversed:barReverse,colorSpan:barColorSpan,independentLengths:barLengths)
    }
    private func advanceBar(_ now: Date) {
        let dt = now.timeIntervalSince(barAnimationAt)
        barAnimationAt = now
        guard barMode, fresh, let speed else { return }
        let next = BarMotion.step(current:barAnimatedSpeed,target:speed,elapsed:dt)
        if next != barAnimatedSpeed { barAnimatedSpeed = next }
    }
    var canConfirmBar: Bool {
        !running && !writing && barCountConfirmed && barTestSpeeds.contains(100) && barTestSpeeds.contains(0) &&
        barTestSpeeds.contains(where: { $0 >= 20 && $0 <= 60 }) && barShrinkTested
    }
    @Published var profiles = DriveProfile.defaults
    @Published var brightness = 25.0
    @Published var direction = 1
    @Published var fadeSeconds = 5.0
    @Published var reconnect = true
    @Published var compatibility = false
    @Published var testEffect: DriveEffect = .wave
    @Published private(set) var verified = Set<DriveEffect>()
    @Published private(set) var tested: DriveEffect?
    @Published private(set) var writing = false
    @Published private(set) var running = false
    @Published private(set) var speed: Double?
    @Published private(set) var acceleration = 0.0
    @Published private(set) var state: DriveState = .idle
    @Published private(set) var source: Source = .manual
    @Published var simulated = 0.0
    @Published private(set) var status = "先連線、讀取像素數、停車實測進度燈。"
    @Published private(set) var gpsStatus = "未啟用 GPS"
    @Published private(set) var backgroundStatus = "原生定位與 BLE，需 iOS 授權"
    @Published private(set) var preview: LightScene
    private let scanner: Scanner
    private let location = CLLocationManager()
    private var timer: Timer?
    private var detector = DriveDetector()
    private var lastFix: Date?
    private var filtered: Double?
    private var lastSample = Date.distantPast
    private var demoStart: Date?
    private var lastTarget: LightScene?
    private var transition: (from: LightScene, to: LightScene, at: Date, duration: Double)?
    private var lastApplied: LightScene?
    private var lastPayload: Data?
    private var lastSent = Date.distantPast
    private var sequence: UInt8 = 0
    private var device: UUID?
    private var generation = 0
    private var reconnectCount = 0
    private var reconnectWork: DispatchWorkItem?
    private let settingsKey = "SpeedAmbientSmart04"

    struct Settings: Codable {
        var profiles: [DriveProfile]
        var brightness: Double
        var direction: Int
        var fade: Double
        var reconnect: Bool
        var compatibility: Bool
    }

    init(scanner: Scanner) {
        self.scanner = scanner
        let p = DriveProfile.defaults[0]
        preview = LightScene(effect:p.effect,speed:Int(p.speed),brightness:25,direction:1,colors:p.colors)
        super.init()
        if let data = UserDefaults.standard.data(forKey: settingsKey),
           let x = try? JSONDecoder().decode(Settings.self, from: data),
           Set(x.profiles.map(\.state)) == Set(DriveState.allCases), x.profiles.count == 5,
           x.profiles.allSatisfy({ $0.colors.count==3 && $0.speed.isFinite && (1...100).contains($0.speed) &&
               $0.colors.allSatisfy({ $0.r.isFinite && $0.g.isFinite && $0.b.isFinite && (0...1).contains($0.r) && (0...1).contains($0.g) && (0...1).contains($0.b) }) }) {
            profiles = x.profiles
            brightness = x.brightness.isFinite ? min(100,max(1,x.brightness)) : 25
            direction = [1,2,5].contains(x.direction) ? x.direction : 1
            fadeSeconds = [0.0,3,5,7].contains(x.fade) ? x.fade : 5
            reconnect = x.reconnect; compatibility = x.compatibility
        }
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.activityType = .automotiveNavigation
        location.distanceFilter = kCLDistanceFilterNone
        location.pausesLocationUpdatesAutomatically = false
        location.showsBackgroundLocationIndicator = true
        scanner.onConnecting = { [weak self] id in
            guard let self else { return }
            if self.device != id {
                self.saveControl()
                self.stop("正在連線控制器")
                self.generation += 1; self.writing = false
                self.device = id; self.tested = nil
                self.lastPayload = nil; self.lastApplied = nil; self.sequence = 0
                self.barQueryDeadline = nil
                self.restoreControl(id)
            }
            if !self.running { self.autoStartPending = self.autoStartGPS }
        }
        scanner.onNotification = { [weak self] data in self?.handleBarInfo(data) }
        scanner.onConnectionLost = { [weak self] id, manual in self?.disconnected(id, manual: manual) }
        let t = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); timer = t
        sample(0, at: Date())
    }
    private func restoreControl(_ id: UUID) {
        var x = RememberedControl()
        if let data = UserDefaults.standard.data(forKey: RememberedControl.key(for:id)),
           let saved = try? JSONDecoder().decode(RememberedControl.self, from:data) { x = saved }
        x.validate()
        barMode = x.barMode; barCount = x.count; barCountConfirmed = x.countConfirmed
        barReverse = x.reversed; barBrightness = x.barBrightness
        barCompatibility = x.paintCompatibility; compatibility = x.waveCompatibility
        barColorSpan = x.colorSpan ?? max(1,Int(Double(x.count)*0.60))
        barLengths = x.independentLengths ?? []
        // Keep the remembered device and pixel count; validate the new
        // multi-colour renderer once while parked before enabling auto GPS.
        barVerified = x.paintVerified && x.smoothVersion == 7
        verified = Set(x.verifiedEffects.compactMap { DriveEffect(rawValue:$0) })
        barTestSpeeds.removeAll(); barShrinkTested = false
        barPreviousTest = nil; barLast = nil
        barAnimatedSpeed = 0; barAnimationAt = Date()
        let storedModeVerified = barMode ? (barVerified && barCountConfirmed) : verified.contains(.wave)
        autoStartGPS = x.autoStartGPS && storedModeVerified
        barInfo = x.countConfirmed ? "已記憶 \(x.count) 個像素" : "請讀取 LED 數量或手動確認"
        status = storedModeVerified ? "已載入此裝置的確認設定" : "請停車確認新版柔和漸層及完整熄滅"
    }

    private func saveControl() {
        guard let id = device else { return }
        var x = RememberedControl(barMode:barMode,count:barCount,countConfirmed:barCountConfirmed,
            reversed:barReverse,paintCompatibility:barCompatibility,barBrightness:barBrightness,
            paintVerified:barVerified,waveCompatibility:compatibility,
            verifiedEffects:Set(verified.map(\.rawValue)),autoStartGPS:autoStartGPS,
            colorSpan:barColorSpan,independentLengths:barLengths.isEmpty ? nil : barLengths,smoothVersion:7)
        x.validate()
        if let data = try? JSONEncoder().encode(x) {
            UserDefaults.standard.set(data, forKey:RememberedControl.key(for:id))
        }
    }

    func setAutoStartGPS(_ enabled: Bool) {
        // This is an explicit opt-in; never restore a manual or demo speed as a real driving session.
        guard !enabled || (scanner.transportReady && scanner.activeID == device && selectedModeVerified) else { return }
        autoStartGPS = enabled
        autoStartPending = false
        saveControl()
    }
    private func tryAutoStart() {
        guard autoStartPending, autoStartGPS, !running, !writing,
              scanner.transportReady, scanner.activeID == device,
              selectedModeVerified,
              UIApplication.shared.applicationState == .active else { return }
        autoStartPending = false
        choose(.gps)
        start()
    }
    func stopByUser() {
        autoStartGPS = false; autoStartPending = false; saveControl()
        stop()
    }
    func setBarReverse(_ value: Bool) {
        guard !running, !writing, barReverse != value else { return }
        barReverse = value; invalidateBarTest()
    }
    func setBarCompatibility(_ value: Bool) {
        guard !running, !writing, barCompatibility != value else { return }
        barCompatibility = value; invalidateBarTest()
    }
    func setCompatibility(_ value: Bool) {
        guard !running, !writing, compatibility != value else { return }
        compatibility = value; changeCompatibility()
    }
    func setBarBrightness(_ value: Double) {
        barBrightness = value
        saveControl()
    }

    func persist() {
        let x = Settings(profiles:profiles, brightness:brightness, direction:direction, fade:fadeSeconds, reconnect:reconnect, compatibility:compatibility)
        if let data = try? JSONEncoder().encode(x) { UserDefaults.standard.set(data, forKey: settingsKey) }
        saveControl()
    }
    func setMode(_ bar: Bool) {
        guard !running, !writing else { return }
        barMode = bar; barLast = nil; lastPayload = nil
        autoStartPending = false
        status = selectedModeVerified ? "已載入確認設定，可直接啟用" :
            (bar ? "讀取 LED 數量，停車測試進度燈後啟用" : "先測試並確認原本的波浪燈效")
        saveControl()
    }
    func invalidateBarTest() {
        barVerified = false; barTestSpeeds.removeAll(); barShrinkTested = false
        barPreviousTest = nil; barLast = nil
        autoStartPending = false
        saveControl()
    }
    func changeBarCount(_ value: Int) {
        let n = max(1,min(1944,value))
        // A read-only settings notification can arrive before its write ack.
        guard !running else { return }
        if n != barCount {
            let ratio = Double(barColorSpan)/Double(barCount)
            barCount = n; barColorSpan = min(n,max(1,Int((Double(n)*ratio).rounded())))
            barLengths = []; barCountConfirmed = false; invalidateBarTest()
        }
    }
    func setBarColorSpan(_ value: Int) {
        guard !running, !writing else { return }
        let span = min(barCount,max(1,value))
        guard span != barColorSpan else { return }
        barColorSpan = span; invalidateBarTest()
    }
    func setBarLengths(_ lengths: [Int]) {
        guard !running, !writing else { return }
        guard lengths.isEmpty || SmoothBarFrame.validLengths(lengths,count:barCount) else {
            status = "各段像素數須為正整數，總和等於遮罩像素數 (barCount)"; return
        }
        guard lengths != barLengths else { return }
        barLengths = lengths; invalidateBarTest()
        status = lengths.isEmpty ? "已使用共用地址模式，請停車重新測試" : "已使用獨立連續地址配置，請停車逐段確認"
    }
    func confirmBarCount() {
        guard !running, !writing, barTarget else { return }
        barCountConfirmed = true; barQueryDeadline = nil
        barInfo = "手動確認：遮罩共 \(barCount) 個可控制像素"
        saveControl()
    }
    func readBarCount() {
        guard !running, !writing, barTarget, scanner.transportReady else { return }
        barQueryDeadline = Date().addingTimeInterval(7)
        barInfo = "讀取控制器設定中…"
        sequence &+= 1
        let packet = SpeedBarFrame.wrap(Data([0xEA,0x81,0x8A,0x8B]),sequence:sequence,command:0x0A)
        let g = generation
        writing = true
        let accepted = scanner.sendScene(packet) { [weak self] ok in
            guard let self, self.generation == g else { return }
            self.writing = false
            if !ok {
                self.barQueryDeadline = nil
                self.barInfo = "讀取失敗；可依 Zengge 的 LED 設定手動輸入"
            }
        }
        if !accepted { writing = false; barQueryDeadline = nil; barInfo = "尚無法讀取，請稍後再試" }
    }
    private func handleBarInfo(_ data: Data) {
        guard let deadline = barQueryDeadline, Date() <= deadline,
              let info = SpeedBarDeviceInfo.parse(data) else { return }
        barQueryDeadline = nil
        if let count = info.count {
            changeBarCount(count)
            if info.segments == 1 {
                barCountConfirmed = true
                barInfo = "產品 ID \(info.product) · 已讀取 \(count) 像素"
            } else {
                barCountConfirmed = false; invalidateBarTest()
                barInfo = "產品 ID \(info.product) · \(count) 像素/段 · \(info.segments ?? 0) 段；需手動確認"
            }
        } else {
            barCountConfirmed = false; invalidateBarTest()
            barInfo = "產品 ID \(info.product) · 無法確認像素數，請依原 App 設定輸入"
        }
        saveControl()
    }
    func testBar(_ kmh: Int) {
        guard barMode, !running, !writing, scanner.transportReady, barTarget, barCountConfirmed else { return }
        barQueryDeadline = nil
        if source != .manual { choose(.manual) }
        simulated = Double(kmh); sample(simulated,at:Date())
        barAnimatedSpeed = Double(kmh); barAnimationAt = Date()
        barVerified = false; autoStartPending = false; saveControl()
        transmitBar(barFrame, manualSpeed: kmh)
    }
    func confirmBarTest() {
        guard canConfirmBar, barTarget, scanner.transportReady else { return }
        barVerified = true; saveControl()
        status = "已記憶實體進度燈確認結果；選 GPS 後啟用"
    }
    private func transmitBar(_ frame: SmoothBarFrame, manualSpeed: Int? = nil) {
        guard !writing, scanner.transportReady, barTarget else { return }
        let bodies = frame.payloads(from: manualSpeed == nil ? barLast : nil)
        guard !bodies.isEmpty else { return }
        guard bodies.allSatisfy({ $0.count + 8 <= scanner.maximumPacketLength }) else {
            status = "LED 遮罩超過此 BLE 連線的單包限制；請保持原設定並匯出診斷"
            if running { stop(status) }
            return
        }
        let g = generation
        let opcode: UInt8 = barCompatibility ? 0x0B : 0x0A
        writing = true
        lastSent = Date()
        func fail(_ message: String) {
            guard self.generation == g else { return }
            self.writing = false; self.barLast = nil
            if !self.scanner.connected { return }
            self.invalidateBarTest()
            if self.running { self.stop(message) } else { self.status = message }
        }
        func next(_ index: Int) {
            guard self.generation == g else { return }
            guard manualSpeed != nil || (self.running && self.barMode) else {
                self.writing = false; self.barLast = nil; return
            }
            if index == bodies.count {
                self.writing = false
                self.barLast = frame
                if let v = manualSpeed {
                    if let old = self.barPreviousTest, old == 100 && v <= 40 { self.barShrinkTested = true }
                    self.barPreviousTest = v; self.barTestSpeeds.insert(v)
                    self.status = "已送出 \(v) km/h · \(frame.lit)/\(frame.pixels.count) 像素，請目視確認"
                } else {
                    self.status = "車速進度燈 · \(frame.lit)/\(frame.pixels.count) 像素已送出"
                }
                return
            }
            self.sequence &+= 1
            let packet = SpeedBarFrame.wrap(bodies[index],sequence:self.sequence,command:opcode)
            let accepted = self.scanner.sendScene(packet) { ok in
                guard self.generation == g else { return }
                if !ok { fail("進度燈寫入失敗，請重新測試"); return }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.06) { next(index+1) }
            }
            if !accepted { fail("進度燈無法送出；請確認 BLE 連線") }
        }
        next(0)
    }
    func resetProfiles() { profiles = DriveProfile.defaults; persist(); lastTarget = nil }
    func changeCompatibility() { if running { stop("停止後重新測試傳輸類型") }; autoStartPending = false; tested = nil; verified.removeAll(); lastPayload = nil; persist() }
    func phaseChanged(_ phase: ScenePhase) {
        if phase == .background {
            backgroundStatus = running && source == .gps ? "已進入背景；定位與 BLE 持續嘗試運作" : "背景：未啟用 GPS 實體控制"
            scanner.saveNow(); saveControl()
        } else if phase == .active {
            backgroundStatus = "已回前景；若 GPS 訊號過期會保留最後燈效"
            tick()
        }
    }
    private func target() -> LightScene {
        let p = profiles.first { $0.state == state } ?? DriveProfile.defaults[0]
        let effect = running && !verified.contains(p.effect) ? .wave : p.effect
        return .init(effect:effect,speed:Int(max(1,min(100,p.speed)).rounded()),brightness:Int(max(1,min(100,brightness)).rounded()),direction:direction,colors:p.colors)
    }
    private func refresh(_ now: Date, immediate: Bool = false) {
        let to = target()
        if lastTarget != to || immediate {
            let from = running ? (lastApplied ?? preview) : preview
            lastTarget = to
            if immediate || fadeSeconds == 0 || from == to { transition = nil; preview = to }
            else { transition = (from,to,now,fadeSeconds) }
        }
        if let tr = transition {
            let t = min(1,max(0,now.timeIntervalSince(tr.at)/tr.duration))
            preview = tr.from.interpolated(to: tr.to, progress:t)
            if t >= 1 { transition = nil }
        }
    }
    private var fresh: Bool {
        guard speed != nil else { return false }
        return source != .gps || (lastFix.map { abs($0.timeIntervalSinceNow) <= 10 } ?? false)
    }
    private func sample(_ value: Double, at now: Date) {
        speed = value
        let old = detector.state
        detector.update(value, at: now)
        state = detector.state ?? .idle; acceleration = detector.acceleration
        if old != detector.state { refresh(Date()) }
    }
    private func invalid(_ message: String) {
        speed = nil; filtered = nil; detector.reset(); lastTarget = nil; transition = nil
        if let lastApplied { preview = lastApplied }
        gpsStatus = message
    }
    private func choose(_ next: Source) {
        autoStartPending = false
        if running { stop("車速來源已變更，請重新啟用智慧駕駛") }
        location.stopUpdatingLocation()
        location.allowsBackgroundLocationUpdates = false
        source = next; demoStart = nil; lastFix = nil; filtered = nil; detector.reset(); lastTarget = nil
        lastSample = .distantPast
        if next == .gps { invalid("等待 GPS 車速…"); applyAuth() }
        else {
            gpsStatus = next == .demo ? "53 秒完整駕駛模擬" : "手動模擬；可拖動速度滑桿"
            if next == .demo { demoStart = Date(); simulated = 0 }
            sample(simulated, at: Date())
        }
    }
    func manual() { setAutoStartGPS(false); choose(.manual) }
    func demo() { setAutoStartGPS(false); choose(source == .demo ? .manual : .demo) }
    func gps() { choose(.gps) }
    func requestBackgroundPermission() { location.requestAlwaysAuthorization() }
    private func applyAuth() {
        guard source == .gps else { return }
        switch location.authorizationStatus {
        case .notDetermined: location.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            location.allowsBackgroundLocationUpdates = running
            location.startUpdatingLocation()
            gpsStatus = "等待有效 GPS 車速"
        case .restricted, .denied: invalid("定位未授權；請到 iPhone 設定允許定位")
        @unknown default: invalid("等待定位權限")
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { applyAuth() }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard source == .gps, let l = locations.last else { return }
        guard abs(l.timestamp.timeIntervalSinceNow) <= 10, l.speed.isFinite, l.speed >= 0,
              l.horizontalAccuracy >= 0, l.horizontalAccuracy <= 75,
              l.speedAccuracy >= 0, l.speedAccuracy < 5 else { invalid("GPS 速度無效，保持最後實體燈效"); return }
        if let lastFix, l.timestamp <= lastFix { return }
        if let lastFix, l.timestamp.timeIntervalSince(lastFix) > 10 { filtered = nil; detector.reset() }
        lastFix = l.timestamp
        let raw = l.speed*3.6
        let v = filtered.map { 0.4*$0+0.6*raw } ?? raw
        filtered = raw < 1 && v < 2 ? 0 : v
        gpsStatus = "GPS 即時 · 精度約 \(Int(l.horizontalAccuracy)) m"
        sample(filtered ?? raw, at:l.timestamp)
        if running { let now = Date(); advanceBar(now); refresh(now); sendAuto() }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard source == .gps else { return }
        invalid("定位暫停：\(error.localizedDescription)")
    }
    private func demoSpeed(_ x: Double) -> Double {
        if barMode {
            if x < 4 { return 0 }
            if x < 24 { return (x-4)*5 }
            if x < 30 { return 100 }
            if x < 50 { return max(0,100-(x-30)*5) }
            return 0
        }
        if x < 4 { return 0 }
        if x < 10 { return (x-4)*3 }
        if x < 20 { return 18+(x-10)*3 }
        if x < 34 { return 48 }
        if x < 46 { return max(0,48-(x-34)*4) }
        return 0
    }
    private func tick() {
        let now = Date()
        if let deadline = barQueryDeadline, now > deadline {
            barQueryDeadline = nil
            barInfo = "控制器未回覆；可依原 App 的 LED 設定手動確認"
        }
        if source == .gps && speed != nil && !fresh { invalid("GPS 車速逾時，等待新資料") }
        if source != .gps && now.timeIntervalSince(lastSample) >= (barMode ? 0.09 : 1) {
            lastSample = now
            if source == .demo, let start = demoStart {
                let s = now.timeIntervalSince(start); simulated = demoSpeed(s)
                if s >= 53 { demoStart = nil; gpsStatus = "模擬完成 · 保持靜止" }
            }
            sample(simulated, at:now)
        }
        advanceBar(now)
        if speed != nil { refresh(now) }
        tryAutoStart()
        if running { sendAuto() }
        if scanner.transportReady && reconnectCount > 0 { reconnectCount = 0; status = "BLE 已重新連線；依有效車速恢復控制" }
    }
    func test() {
        guard !barMode, !running, !writing, scanner.writeReady else { return }
        tested = nil
        let chosen = testEffect
        let c = profiles.first(where: { $0.state == .idle })?.colors ?? DriveProfile.defaults[0].colors
        let s = LightScene(effect:chosen,speed:25,brightness:Int(min(30,max(1,brightness))),direction:direction,colors:c)
        transmit(s, manual:true)
    }
    func confirmTest() {
        guard !running, !writing, scanner.writeReady, tested == testEffect else { return }
        verified.insert(testEffect); tested = nil; saveControl()
        status = "已確認 \(testEffect.title)；未確認特效以波浪替代"
    }
    func start() {
        guard !running, !writing, scanner.transportReady,
              barMode ? (barVerified && barCountConfirmed && barTarget) : verified.contains(.wave) else { return }
        autoStartPending = false
        barLast = nil; lastPayload = nil
        running = true; lastTarget = nil; reconnectCount = 0
        status = "智慧駕駛已啟用；GPS 過期時保留最後燈效"
        if source == .gps { applyAuth() }
        refresh(Date()); sendAuto()
    }
    func stop(_ message: String = "已停止智慧駕駛，維持最後燈效") {
        autoStartPending = false
        running = false; reconnectWork?.cancel(); reconnectWork = nil; reconnectCount = 0
        location.allowsBackgroundLocationUpdates = false
        barLast = nil; lastTarget = nil; status = message
    }
    private func disconnected(_ id: UUID, manual: Bool) {
        guard device == id else { return }
        generation += 1; writing = false; lastPayload = nil; sequence = 0; tested = nil
        barLast = nil; barQueryDeadline = nil
        if manual {
            stop("已手動斷線；已確認設定仍保留"); lastApplied = nil; return
        }
        guard running, reconnect else { stop("裝置離線；確認設定仍保留"); return }
        scheduleReconnect(id)
    }
    private func scheduleReconnect(_ id: UUID) {
        guard running, reconnect, device == id else { return }
        guard reconnectCount < 3 else { stop("重新連線 3 次仍失敗"); return }
        if reconnectWork != nil { return }
        let delay = [2.0,4,8][reconnectCount]; reconnectCount += 1
        status = "斷線，\(Int(delay)) 秒後嘗試連線 (\(reconnectCount)/3)"
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }; self.reconnectWork = nil
            guard self.running, self.device == id else { return }
            if self.scanner.activeID == nil {
                self.scanner.connect(id)
                if self.scanner.activeID == nil { self.scheduleReconnect(id) }
            }
        }
        reconnectWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }
    private func sendAuto() {
        guard running, fresh, scanner.transportReady, !writing else { return }
        if barMode {
            guard barVerified, barCountConfirmed, barTarget,
                  Date().timeIntervalSince(lastSent) >= 0.10 else { return }
            let frame = barFrame
            if frame != barLast { transmitBar(frame) }
            return
        }
        guard verified.contains(preview.effect) else { return }
        let now = Date()
        let scene = preview
        if lastPayload == scene.payload || now.timeIntervalSince(lastSent) < 1.5 { return }
        if transition != nil, let a = lastApplied, a.effect == scene.effect, a.direction == scene.direction,
           abs(a.brightness-scene.brightness)<2, abs(a.speed-scene.speed)<4,
           zip(a.colors,scene.colors).allSatisfy({ $0.0.delta($0.1)<9.0/255 }) { return }
        transmit(scene,manual:false)
    }
    private func transmit(_ scene: LightScene, manual: Bool) {
        guard !writing else { return }
        sequence &+= 1
        let data = scene.packet(sequence:sequence,command:compatibility ? 0x0A : 0x0B)
        let g = generation
        writing = true
        let accepted = scanner.sendScene(data) { [weak self] ok in
            guard let self, self.generation == g else { return }
            self.writing = false
            if !ok {
                if self.scanner.connected { self.verified.removeAll(); self.tested = nil; self.saveControl(); self.stop("BLE 寫入失敗，請確認連線並重新測試") }
                return
            }
            self.lastApplied = scene; self.lastPayload = scene.payload
            if manual {
                self.tested = scene.effect
                self.status = "BLE 寫入完成；目視確認 \(scene.effect.title) 後按確認"
            } else if self.running { self.status = "\(self.state.title) · \(scene.effect.title) · 已送出" }
        }
        if accepted { lastSent = Date() }
        else { writing = false; if manual { status = "目前無法寫入，請等待服務探索完成或重新連線" } }
    }
}

struct SmartDriveView: View {
    @ObservedObject var model: SmartDrive
    @ObservedObject var scanner: Scanner
    @State private var showReset = false
    @State private var segmentInput = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("快速連線") {
                    LabeledContent("記憶裝置",value:scanner.preferredName ?? (scanner.preferredID == nil ? "未設定" : "已記憶"))
                    Text(scanner.status).font(.callout).foregroundStyle(scanner.transportReady ? Color.green : Color.secondary)
                    if scanner.activeID == nil && scanner.preferredID != nil {
                        Button("重新連線記憶裝置") { scanner.connectPreferred() }
                    }
                    Toggle("開啟 App 自動連線",isOn:Binding(get:{scanner.autoConnectEnabled},set:{scanner.setAutoConnect($0)}))
                    Toggle("連線後自動啟用 GPS 燈效",isOn:Binding(get:{model.autoStartGPS},set:{model.setAutoStartGPS($0)}))
                        .disabled(!model.autoStartGPS && (!scanner.transportReady || !model.selectedModeVerified))
                    Text("同一裝置完成實體確認後，可選擇自動啟用 GPS；預設不自動啟用。按停止會關閉此設定。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("燈光模式") {
                    Picker("模式", selection: Binding(get: { model.barMode }, set: { model.setMode($0) })) {
                        Text("車速進度燈").tag(true)
                        Text("原本智慧燈效").tag(false)
                    }.pickerStyle(.segmented).disabled(model.running || model.writing)
                }
                Section {
                    VStack(spacing: 12) {
                        Text(model.barMode ? "車速進度燈" : model.state.title).font(.title2.bold()).foregroundStyle(.cyan)
                        Text(model.speed.map { String(format:"%.0f",$0) } ?? "—")
                            .font(.system(size:60,weight:.semibold,design:.rounded)).monospacedDigit()
                        Text("km/h · \(String(format:"%+.2f",model.acceleration)) m/s²").font(.caption).foregroundStyle(.secondary)
                        if model.barMode {
                            SpeedBarPreview(frame:model.barFrame, speed:model.barAnimatedSpeed)
                            Text("\(model.barFrame.lit) / \(model.barFrame.pixels.count) 像素 · 100 km/h 滿格")
                                .font(.caption)
                        } else {
                            HStack(spacing:3) {
                                ForEach(0..<24,id:\.self) { i in
                                    RoundedRectangle(cornerRadius:3)
                                        .fill(model.preview.colors[(i/4)%model.preview.colors.count].color)
                                        .opacity(0.35+0.65*Double((i%8)+1)/8).frame(height:22)
                                }
                            }
                            Text("\(model.preview.effect.title) · 速度 \(model.preview.speed)% · 亮度 \(model.preview.brightness)%")
                                .font(.caption)
                        }
                        Text(model.running ? "智慧駕駛啟用" : "預覽模式").foregroundStyle(model.running ? Color.green : Color.secondary)
                    }.frame(maxWidth:.infinity).padding(.vertical,8)
                }
                Section("藍牙實體控制") {
                    Text(scanner.writeStatus).font(.footnote).textSelection(.enabled)
                    if !scanner.writeReady { Text("請先至「藍牙裝置」頁面選取控制器並完成探索。").font(.caption).foregroundStyle(.secondary) }
                    if model.barMode {
                        if scanner.writeReady && !model.barTarget {
                            Text("進度燈目前只測試 IOTBT 系列控制器。").font(.caption).foregroundStyle(.orange)
                        }
                        Button("讀取 LED 像素數（不修改設定）") { model.readBarCount() }
                            .disabled(!scanner.transportReady || !model.barTarget || model.running || model.writing)
                        Text(model.barInfo).font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Text("完整遮罩像素數")
                            Spacer()
                            TextField("100",value: Binding(get:{model.barCount},set:{model.changeBarCount($0)}),format:.number.grouping(.never))
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                                .frame(maxWidth:100)
                        }.disabled(model.running || model.writing)
                        Button(model.barCountConfirmed ? "像素數已確認" : "確認手動輸入的像素數") { model.confirmBarCount() }
                            .disabled(model.barCountConfirmed || !model.barTarget || model.running || model.writing)
                        Text("共用位址：輸入最長燈條可控制像素數，避免尾端未被覆寫。若硬體未配置該範圍，需先在 Zengge 確認。")
                            .font(.caption).foregroundStyle(.secondary)
                        if model.barLengths.isEmpty {
                            HStack {
                                Text("短燈條色彩跨度")
                                Spacer()
                                TextField("60",value:Binding(get:{model.barColorSpan},set:{model.setBarColorSpan($0)}),format:.number.grouping(.never))
                                    .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth:80)
                            }.disabled(model.running || model.writing)
                            Slider(value:Binding(get:{Double(model.barColorSpan)},set:{model.setBarColorSpan(Int($0.rounded()))}),
                                   in:1...Double(max(2,model.barCount)),step:1)
                                .disabled(model.running || model.writing || model.barCount == 1)
                            Text("依最短燈條實際像素數調整，讓藍、青、綠、黃、紅在較短距離內完整呈現。超出色彩跨度的像素維持紅色。共用位址時短條會先滿格。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        DisclosureGroup("進階：獨立連續位址燈條") {
                            Text("只有每條燈條確定可分開定址時使用。各段像素數總和必須等於完整遮罩像素數。")
                                .font(.caption).foregroundStyle(.secondary)
                            TextField("例如 30,50,100",text:$segmentInput).textInputAutocapitalization(.never)
                            Button("套用獨立長度") {
                                let values = segmentInput.replacingOccurrences(of:"，",with:",")
                                    .split(separator:",",omittingEmptySubsequences:false)
                                    .map { Int($0.trimmingCharacters(in:.whitespacesAndNewlines)) }
                                if !values.isEmpty && values.allSatisfy({$0 != nil}) {
                                    model.setBarLengths(values.compactMap{$0})
                                } else { model.setBarLengths([0]) }
                            }
                            if !model.barLengths.isEmpty {
                                Text("目前："+model.barLengths.map{String($0)}.joined(separator:"、"))
                                Button("改回共用位址") { model.setBarLengths([]) }
                            }
                        }.disabled(model.running || model.writing)
                        Toggle("反向點亮",isOn:Binding(get:{model.barReverse},set:{model.setBarReverse($0)})).disabled(model.running || model.writing)
                        Toggle("相容指令 0x0B（預設 0x0A）",isOn:Binding(get:{model.barCompatibility},set:{model.setBarCompatibility($0)})).disabled(model.running || model.writing)
                        VStack(alignment:.leading,spacing:8) {
                            Text("停車實測 · 20 → 60 → 100 → 20 → 0").font(.subheadline.bold())
                            HStack {
                                ForEach([0,20,40],id:\.self) { v in
                                    Button("\(v)") { model.testBar(v) }.buttonStyle(.bordered)
                                }
                            }
                            HStack {
                                ForEach([60,80,100],id:\.self) { v in
                                    Button("\(v)") { model.testBar(v) }.buttonStyle(.bordered)
                                }
                            }
                            Text("單位 km/h。等每次傳送完成，確認最短燈條有完整漸層、100 時最長燈條沒有白尾、0 時全部熄滅。").font(.caption).foregroundStyle(.secondary)
                        }.disabled(!scanner.transportReady || !model.barTarget || !model.barCountConfirmed || model.running || model.writing)
                        Text("已送出測試："+model.barTestSpeeds.sorted().map{String($0)}.joined(separator:"、"))
                            .font(.caption)
                        Button(model.barVerified ? "已確認進度燈" : "確認實體進度燈正常") { model.confirmBarTest() }
                            .disabled(model.barVerified || !model.canConfirmBar || !scanner.transportReady)
                        Text("進度燈會暫時取代原本燈光模式；不修改燈珠數、IC 或韌體。可切回原本智慧燈效或 Zengge 原場景。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                    Picker("測試特效",selection:$model.testEffect) {
                        ForEach(DriveEffect.allCases,id:\.self) { Text($0.title).tag($0) }
                    }.disabled(model.running || model.writing)
                    Button("傳送測試燈效") { model.test() }.disabled(!scanner.writeReady || model.running || model.writing)
                    Button("確認此特效正常") { model.confirmTest() }
                        .disabled(model.running || model.writing || model.tested != model.testEffect || !scanner.writeReady)
                    Text("已確認：" + (model.verified.isEmpty ? "尚無" : DriveEffect.allCases.filter{model.verified.contains($0)}.map(\.title).joined(separator:"、")))
                        .font(.caption)
                    }
                    Button(model.running ? "停止智慧駕駛" : (model.barMode ? "啟用車速進度燈" : "啟用智慧駕駛")) {
                        if model.running { model.stopByUser() } else { model.start() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.running && (!scanner.transportReady || model.writing ||
                        (model.barMode ? (!model.barVerified || !model.barCountConfirmed || !model.barTarget) : !model.verified.contains(.wave))))
                    Text(model.status).font(.footnote)
                    Toggle("斷線自動重連",isOn:$model.reconnect)
                    if !model.barMode {
                        Toggle("相容傳輸類型 0x0A",isOn:Binding(get:{model.compatibility},set:{model.setCompatibility($0)})).disabled(model.running || model.writing)
                        Text("只寫入 FFFF / FF01。波浪需先確認；流光與呼吸未確認前會以波浪替代。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("車速與背景執行") {
                    HStack {
                        Button("GPS") { model.gps() }.buttonStyle(.bordered)
                        Button("手動") { model.manual() }.buttonStyle(.bordered)
                        Button(model.source == .demo ? "結束模擬" : "完整模擬") { model.demo() }.buttonStyle(.bordered)
                    }
                    if model.source == .manual {
                        Slider(value:$model.simulated,in:0...120,step:1)
                        Text("模擬速度 \(Int(model.simulated)) km/h")
                    }
                    Text(model.gpsStatus).font(.caption)
                    Button("申請背景定位權限") { model.requestBackgroundPermission() }
                    Text(model.backgroundStatus).font(.caption)
                    Text("GPS 只在使用者選擇或明確啟用自動 GPS 後讀取速度，不儲存位置。背景運作仍受 iOS 權限、系統及強制結束 App 影響。請停車設定。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.barMode {
                    Section("進度燈設定") {
                        Text("亮度 \(Int(model.barBrightness))%")
                        Slider(value:Binding(get:{model.barBrightness},set:{model.setBarBrightness($0)}),in:1...40,step:1)
                        Text("17 階藍→青→綠→黃→紅漸層，前緣柔光，約 0.1 秒更新動畫。不閃爍，100 km/h 滿格；實體速率取決於 BLE。GPS 無效時保留最後燈效。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                Section("全域設定") {
                    VStack(alignment:.leading) {
                        Text("亮度 \(Int(model.brightness))%")
                        Slider(value:$model.brightness,in:1...100,step:1)
                    }
                    Picker("流動方向",selection:$model.direction) {
                        Text("向右").tag(1); Text("向左").tag(2); Text("往返").tag(5)
                    }
                    Picker("過渡時間",selection:$model.fadeSeconds) {
                        Text("直接").tag(0.0);Text("3 秒").tag(3.0);Text("5 秒").tag(5.0);Text("7 秒").tag(7.0)
                    }
                    Text("漸變限制傳送頻率；控制器仍可能於重收完整場景時重新播放動畫。").font(.caption).foregroundStyle(.secondary)
                }
                ForEach($model.profiles) { $profile in
                    Section(profile.state.title) {
                        Picker("燈效",selection:$profile.effect) {
                            ForEach(DriveEffect.allCases,id:\.self) { Text($0.title).tag($0) }
                        }
                        VStack(alignment:.leading) {
                            Text("動畫速度 \(Int(profile.speed))%")
                            Slider(value:$profile.speed,in:1...100,step:1)
                        }
                        ForEach(0..<3,id:\.self) { i in
                            ColorPicker("配色 \(i+1)",selection:Binding(get:{profile.colors[i].color},set:{profile.colors[i] = RGB($0)}),supportsOpacity:false)
                        }
                    }
                }
                }
                Section {
                    if !model.barMode { Button("恢復智慧駕駛預設",role:.destructive) { showReset = true } }
                    Text("Speed Ambient 0.7.0 · 原生 iOS").font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Smart Drive")
                .confirmationDialog("恢復五種駕駛狀態的預設？",isPresented:$showReset,titleVisibility:.visible) {
                    Button("恢復",role:.destructive) { model.resetProfiles() }
                    Button("取消",role:.cancel) {}
                }
                .onChange(of:model.profiles) { _ in model.persist() }
                .onChange(of:model.brightness) { _ in model.persist() }
                .onChange(of:model.direction) { _ in model.persist() }
                .onChange(of:model.fadeSeconds) { _ in model.persist() }
                .onChange(of:model.reconnect) { _ in model.persist() }
        }
    }
}

struct SpeedBarPreview: View {
    let frame: SmoothBarFrame
    let speed: Double
    var body: some View {
        let peak = frame.brightness
        VStack(spacing:6) {
            ForEach(Array(frame.lengths.enumerated()),id:\.offset) { entry in
                let offset = frame.lengths.prefix(entry.offset).reduce(0,+)
                let count = entry.element
                let cells = min(50,count)
                if frame.lengths.count > 1 {
                    Text("燈條 \(entry.offset+1) · \(count) 像素").font(.caption2)
                }
                GeometryReader { geometry in
                    HStack(spacing:1) {
                        ForEach(0..<cells,id:\.self) { i in
                            let pixel = frame.pixels[offset+min(count-1,i*count/cells)]
                            RoundedRectangle(cornerRadius:1)
                                .fill(pixel.value == 0 ? Color.gray.opacity(0.15) :
                                      Color(hue:Double(pixel.hue)/360,saturation:1,
                                            brightness:min(1,Double(pixel.value)/Double(peak))))
                                .frame(width:max(0.1,(geometry.size.width-Double(cells-1))/Double(cells)))
                        }
                    }
                }.frame(height:20)
            }
            Text("動畫車速 \(Int(speed.rounded())) km/h").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }.accessibilityLabel("燈條模擬 \(Int(min(100,max(0,speed))))% 點亮")
    }
}
