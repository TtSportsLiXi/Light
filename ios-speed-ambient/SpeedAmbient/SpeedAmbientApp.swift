import SwiftUI
import CoreBluetooth
import CoreLocation

@main
struct SpeedAmbientApp: App {
    @StateObject private var scanner = Scanner()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            TabView {
                DeviceList(scanner: scanner)
                    .tabItem { Label("藍牙裝置", systemImage: "antenna.radiowaves.left.and.right") }
                SpeedPreview()
                    .tabItem { Label("車速預覽", systemImage: "speedometer") }
            }
            .preferredColorScheme(.dark)
            .tint(Color(red: 0.34, green: 0.78, blue: 1))
            .onChange(of: scenePhase) { phase in
                if phase != .active { scanner.saveNow() }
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
                    Text("開啟後自動掃描，紀錄保存在手機。僅連接你選擇的裝置，不會送出控制指令。")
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

final class SpeedReader: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var speed: Double?
    @Published var message = "未啟用 GPS"
    @Published var running = false
    private let manager = CLLocationManager()
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .automotiveNavigation
    }
    func start() {
        running = true
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        applyAuthorization()
    }
    func stop() {
        running = false
        manager.stopUpdatingLocation()
        speed = nil
        message = "未啟用 GPS"
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { if running { applyAuthorization() } }
    private func applyAuthorization() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            message = "等待有效車速"
            manager.startUpdatingLocation()
        case .denied, .restricted: running = false; message = "定位權限未開啟"
        default: message = "等待定位授權"
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running, let l = locations.last, l.speed >= 0, l.horizontalAccuracy >= 0,
              l.speedAccuracy >= 0, l.speedAccuracy < 5, abs(l.timestamp.timeIntervalSinceNow) < 5 else {
            speed = nil
            message = "GPS 車速無效，等待更新"
            return
        }
        speed = l.speed * 3.6
        message = "GPS 車速預覽"
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        speed = nil
        message = error.localizedDescription
    }
}

struct SpeedPreview: View {
    @StateObject private var reader = SpeedReader()
    @State private var simulated: Double = 30
    var speed: Double { reader.running ? (reader.speed ?? 0) : simulated }
    var color: Color {
        let anchors: [(Double, Double, Double, Double)] = [(0, 0.35, 0.76, 1), (30, 0.25, 0.65, 0.95), (60, 0.55, 0.4, 0.95), (90, 0.85, 0.45, 0.75)]
        let value = min(max(speed, 0), 90)
        let index = min(Int(value / 30), 2)
        let a = anchors[index], b = anchors[index + 1]
        let t = (value - a.0) / (b.0 - a.0)
        return Color(red: a.1 + (b.1-a.1)*t, green: a.2 + (b.2-a.2)*t, blue: a.3 + (b.3-a.3)*t)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    Text("模擬燈光 · 尚未輸出至控制器").font(.caption).foregroundStyle(.secondary)
                    ZStack {
                        Circle().stroke(Color.gray.opacity(0.18), lineWidth: 12)
                        Circle().trim(from: 0, to: min(speed / 90, 1)).stroke(color, style: StrokeStyle(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(-90))
                        VStack {
                            Text(reader.running && reader.speed == nil ? "—" : String(format: "%.0f", speed)).font(.system(size: 64, weight: .semibold, design: .rounded)).monospacedDigit()
                            Text("km/h").foregroundStyle(.secondary)
                        }
                    }.frame(width: 220, height: 220).padding()
                    RoundedRectangle(cornerRadius: 16).fill(color).frame(height: 44).shadow(color: color.opacity(0.25), radius: 12)
                    Slider(value: $simulated, in: 0...90, step: 1).disabled(reader.running)
                    HStack { Text("0"); Spacer(); Text("30"); Spacer(); Text("60"); Spacer(); Text("90 km/h") }.font(.caption).foregroundStyle(.secondary)
                    Button(reader.running ? "停止 GPS" : "使用 GPS 預覽") { reader.running ? reader.stop() : reader.start() }
                        .buttonStyle(.borderedProminent)
                    Text(reader.message).font(.caption).foregroundStyle(.secondary)
                    Text("初版僅顯示速度對應色，不會傳送任何燈光指令。請停車時操作。GPS 座標不會被儲存。")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding(24)
            }
            .navigationTitle("車速漸變")
            .onDisappear { reader.stop() }
        }
    }
}
