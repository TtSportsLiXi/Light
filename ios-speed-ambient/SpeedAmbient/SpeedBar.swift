import Foundation

// Independently implemented from the documented IOTBT E1 0D wire format:
// https://github.com/8none1/lednetwf_ble/blob/main/protocol_docs/19_iotbt_families_and_routing.md
// The protocol is verified on product 170; other controllers require physical confirmation.
struct SpeedBarFrame: Equatable {
    enum Pixel: Int, CaseIterable {
        case off, blue, green, yellow, red
        var hue: Int {
            switch self {
            case .off, .red: return 0
            case .blue: return 240
            case .green: return 120
            case .yellow: return 60
            }
        }
    }
    let pixels: [Pixel]
    let brightness: Int
    var lit: Int { pixels.filter { $0 != .off }.count }

    init(count: Int, speed: Double, maximum: Int, brightness: Int, reversed: Bool) {
        let n = max(1, min(1944, count))
        let fraction = speed.isFinite ? min(1, max(0, speed / Double(max(1, maximum)))) : 0
        let filled = Int((fraction * Double(n) + 1e-9).rounded(.down))
        let blueEnd = Int((Double(n) * 0.4).rounded(.down))
        let greenEnd = Int((Double(n) * 0.6).rounded(.down))
        let yellowEnd = Int((Double(n) * 0.8).rounded(.down))
        let forward: [Pixel] = (0..<n).map { i in
            if i >= filled { return .off }
            if i < blueEnd { return .blue }
            if i < greenEnd { return .green }
            if i < yellowEnd { return .yellow }
            return .red
        }
        self.pixels = reversed ? Array(forward.reversed()) : forward
        self.brightness = max(1, min(100, brightness))
    }

    // The mask for a changed non-black colour must include *all* of its pixels.
    // Black clears only pixels that are no longer lit. First frame repaints all.
    func payloads(from previous: SpeedBarFrame?) -> [Data] {
        let old = previous.flatMap { $0.pixels.count == pixels.count && $0.brightness == brightness ? $0 : nil }
        var result: [Data] = []
        for color in Pixel.allCases {
            let changed = pixels.indices.filter { i in
                pixels[i] == color && (old == nil || old?.pixels[i] != color)
            }
            if changed.isEmpty { continue }
            let selected = color == .off ? changed : pixels.indices.filter { pixels[$0] == color }
            var mask = [UInt8](repeating: 0, count: (pixels.count + 7) / 8)
            for i in selected { mask[i / 8] |= UInt8(0x80 >> (i % 8)) }
            let hs = (color.hue << 7) | 100
            let v = color == .off ? 0 : brightness
            let body: [UInt8] = [0xE1, 0x0D, 0, 1, 80, 100, 0,
                                 UInt8(hs >> 8), UInt8(hs & 255), UInt8(v), 100]
            result.append(Data(body + mask))
        }
        return result
    }

    static func wrap(_ body: Data, sequence: UInt8, command: UInt8) -> Data {
        precondition(body.count <= 254)
        return Data([0, sequence, 0x80, 0, UInt8(body.count >> 8),
                     UInt8(body.count & 255), UInt8(body.count + 1), command]) + body
    }
}

// Smooth spatial palette, a short fractional-luminance leading edge, and
// independent normalized ranges when a controller exposes contiguous addresses.
// This does not alter any hardware configuration or claim independent outputs.
struct SmoothBarFrame: Equatable {
    struct Pixel: Hashable {
        let hue: Int
        let value: Int
        static let off = Pixel(hue: 0, value: 0)
    }
    let pixels: [Pixel]
    let lengths: [Int]
    let brightness: Int
    var lit: Int { pixels.filter { $0.value > 0 }.count }

    static func validLengths(_ lengths: [Int], count: Int) -> Bool {
        !lengths.isEmpty && lengths.count <= 32 &&
        lengths.allSatisfy { (1...1944).contains($0) } &&
        lengths.reduce(0,+) == count
    }

    init(count: Int, speed: Double, maximum: Int = 100, brightness: Int,
         reversed: Bool, colorSpan: Int, independentLengths: [Int] = []) {
        let n = max(1,min(1944,count))
        let fraction = speed.isFinite ? min(1,max(0,speed/Double(max(1,maximum)))) : 0
        let value = max(1,min(40,brightness))
        self.brightness = value
        let independent = Self.validLengths(independentLengths,count:n)
        lengths = independent ? independentLengths : [n]
        var result: [Pixel] = []
        result.reserveCapacity(n)
        for length in lengths {
            // Shared outputs use the shortest strip as the colour reference;
            // independently addressed strips each receive their own entire ramp.
            let span = independent ? length : min(length,max(1,colorSpan))
            let filled = fraction * Double(length)
            let feather = max(1,min(3,Double(length)*0.025))
            let forward: [Pixel] = (0..<length).map { i in
                // Zero and full have exact endpoints, including the last pixel.
                let amplitude = fraction == 1 ? 1 :
                    min(1,max(0,(filled-Double(i))/feather))
                // Four brightness steps limit BLE writes at the moving edge.
                let level = Int((amplitude*4).rounded())
                guard level > 0 else { return .off }
                let position = min(1,Double(i)/Double(max(1,span-1)))
                // 17 hue levels from blue, through cyan and green, to red.
                let hue = 240 - 15*Int((position*16).rounded())
                return Pixel(hue:hue,value:max(1,Int((Double(value)*Double(level)/4).rounded())))
            }
            result.append(contentsOf: reversed ? Array(forward.reversed()) : forward)
        }
        pixels = result
    }

    func payloads(from previous: SmoothBarFrame?) -> [Data] {
        let old = previous.flatMap { $0.pixels.count == pixels.count ? $0 : nil }
        let size = (pixels.count+7)/8
        var masks: [Pixel:[UInt8]] = [:]
        var changed = Set<Pixel>()
        for i in pixels.indices {
            let color = pixels[i]
            let differs = old?.pixels[i] != color
            if differs { changed.insert(color) }
            // Follow the validated E1 0D convention: all current pixels of
            // changed non-black colours, only newly unlit pixels for black.
            if color == .off && !differs { continue }
            if masks[color] == nil { masks[color] = [UInt8](repeating:0,count:size) }
            masks[color]![i/8] |= UInt8(0x80 >> (i%8))
        }
        let order = changed.sorted {
            if $0.value == 0 || $1.value == 0 { return $0.value < $1.value }
            if $0.hue != $1.hue { return $0.hue > $1.hue }
            return $0.value < $1.value
        }
        return order.compactMap { color in
            guard let mask = masks[color] else { return nil }
            let hs = (color.hue << 7) | 100
            let body: [UInt8] = [0xE1,0x0D,0,1,80,100,0,
                                 UInt8(hs>>8),UInt8(hs&255),UInt8(color.value),100]
            return Data(body+mask)
        }
    }
}

struct BarMotion {
    // Independent of the GPS sampling interval. Bounded interpolation avoids
    // an abrupt catch-up frame after iOS has suspended a timer.
    static func step(current: Double, target: Double, elapsed: Double) -> Double {
        let goal = target.isFinite ? min(100,max(0,target)) : 0
        let start = current.isFinite ? min(100,max(0,current)) : 0
        let dt = elapsed.isFinite ? min(0.25,max(0,elapsed)) : 0
        let next = start + (goal-start)*(1-exp(-dt/0.28))
        return abs(goal-next) < 0.12 ? goal : next
    }
}

struct SpeedBarDeviceInfo {
    let product: Int
    let count: Int?
    let segments: Int?
    // State response layout for the IOTBT segment protocol; not all IOTBT products use it.
    static let segmentProducts: Set<Int> = [121,170,173,83,86,101,103,104,105,106,107,110,119,133,171,175,181,183,184,188,193,182,242,243,520,530,533,539,556,558,559,560,563,578,602,604,609]

    static func parse(_ data: Data) -> SpeedBarDeviceInfo? {
        var b = Array(data)
        if b.count >= 8 && b[0] & 0xFC == 0 && b[2] == 0x80 && b[3] == 0 {
            let header = b[0] & 3 == 1 ? 9 : 8
            let length = Int(b[4]) * 256 + Int(b[5])
            guard b.count >= header + length else { return nil }
            b = Array(b[header..<(header + length)])
        }
        guard b.count >= 7, b[0] == 0xEA, b[1] == 0x81 else { return nil }
        let product = Int(b[3]) * 256 + Int(b[4])
        guard segmentProducts.contains(product), b.count >= 19 else {
            return .init(product: product, count: nil, segments: nil)
        }
        let count = Int(b[17]) * 256 + Int(b[18])
        let segments = b.count > 23 ? max(1, Int(b[23])) : 1
        return .init(product: product, count: (1...1944).contains(count) ? count : nil, segments: segments)
    }
}

// Local per-controller settings; never copy a physical confirmation to another UUID.
struct RememberedControl: Codable, Equatable {
    var barMode = true
    var count = 100
    var countConfirmed = false
    var reversed = false
    var paintCompatibility = false
    var barBrightness = 20.0
    var paintVerified = false
    var waveCompatibility = false
    var verifiedEffects: Set<Int> = []
    var autoStartGPS = false
    var colorSpan: Int? = nil
    var independentLengths: [Int]? = nil
    var smoothVersion: Int? = nil

    mutating func validate() {
        if !(1...1944).contains(count) {
            count = 100; countConfirmed = false; paintVerified = false
        }
        if !countConfirmed { paintVerified = false }
        if let span = colorSpan { colorSpan = min(count,max(1,span)) }
        if let lengths = independentLengths, !SmoothBarFrame.validLengths(lengths,count:count) {
            independentLengths = nil; paintVerified = false
        }
        barBrightness = barBrightness.isFinite ? min(40,max(1,barBrightness)) : 20
        verifiedEffects = verifiedEffects.intersection([1,3,9])
    }
    var selectedModeVerified: Bool {
        barMode ? (countConfirmed && paintVerified) : verifiedEffects.contains(1)
    }
    static func key(for id: UUID) -> String { "SpeedAmbientController06." + id.uuidString }
}

enum RememberedConnection {
    static func migratedID(_ candidates: [UUID]) -> UUID? {
        let ids = Set(candidates)
        return ids.count == 1 ? ids.first : nil
    }
}
