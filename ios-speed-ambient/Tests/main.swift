import Foundation

func frame(_ speed: Double, count: Int = 100, reversed: Bool = false, brightness: Int = 20) -> SpeedBarFrame {
    SpeedBarFrame(count:count,speed:speed,maximum:100,brightness:brightness,reversed:reversed)
}
func groups(_ f: SpeedBarFrame) -> [Int] {
    SpeedBarFrame.Pixel.allCases.map { c in f.pixels.filter { $0 == c }.count }
}
precondition(groups(frame(0)) == [100,0,0,0,0])
precondition(groups(frame(20)) == [80,20,0,0,0])
precondition(groups(frame(40)) == [60,40,0,0,0])
precondition(groups(frame(60)) == [40,40,20,0,0])
precondition(groups(frame(80)) == [20,40,20,20,0])
precondition(groups(frame(100)) == [0,40,20,20,20])
precondition(frame(120) == frame(100))
precondition(frame(-1) == frame(0))
precondition(frame(20,reversed:true).pixels == Array(frame(20).pixels.reversed()))
precondition(frame(50,count:9).lit == 4)
precondition(frame(60,count:200).lit == 120)
precondition(frame(.nan).lit == 0)
let off = frame(20,count:10).payloads(from:frame(100,count:10))
precondition(off.count == 1)
precondition(Array(off[0]) == [0xE1,0x0D,0,1,80,100,0,0,100,0,100,0x3F,0xC0])
let blue = frame(20,count:10).payloads(from:frame(0,count:10))
precondition(blue.count == 1)
precondition(Array(blue[0]) == [0xE1,0x0D,0,1,80,100,0,0x78,0x64,20,100,0xC0,0x00])
let packet = SpeedBarFrame.wrap(blue[0],sequence:1,command:0x0A)
precondition(Array(packet.prefix(8)) == [0,1,0x80,0,0,13,14,0x0A])
precondition(frame(100).payloads(from:frame(100)).isEmpty)
precondition(frame(100,brightness:25).payloads(from:frame(100)).count == 4)
precondition(frame(20).payloads(from:nil).count == 2)
precondition(SpeedBarFrame.wrap(frame(100,count:1944).payloads(from:nil)[0],sequence:1,command:0x0A).count == 262)
let raw = Data([0xea,0x81,1,0,0xaa,9,0x23,0x66,1,100,0xf0,0,100,100,0,0,1,0,0xc8,0xff,0xff,0xff,0xff,1,0,0,1])
let query = SpeedBarFrame.wrap(raw,sequence:3,command:0x0A)
precondition(SpeedBarDeviceInfo.parse(query)?.count == 200)
precondition(SpeedBarDeviceInfo.parse(raw)?.product == 170)
precondition(SpeedBarDeviceInfo.parse(raw)?.segments == 1)
precondition(SpeedBarDeviceInfo.parse(Data([0xea,0x81,1,0,0xc5,9,0x23]))?.count == nil)
print("PASS: 0–100 km/h mapping, shrinking, mask order, opcode/header, LED count and input bounds")

let a = UUID(), b = UUID()
precondition(RememberedConnection.migratedID([]) == nil)
precondition(RememberedConnection.migratedID([a,a]) == a)
precondition(RememberedConnection.migratedID([a,b]) == nil)
precondition(RememberedControl.key(for:a) != RememberedControl.key(for:b))
var saved = RememberedControl(count:200,countConfirmed:true,reversed:true,paintCompatibility:true,barBrightness:25,paintVerified:true,verifiedEffects:[1,3],autoStartGPS:true)
saved.validate()
let savedData = try JSONEncoder().encode(saved)
let restored = try JSONDecoder().decode(RememberedControl.self,from:savedData)
precondition(saved == restored && restored.selectedModeVerified && restored.autoStartGPS)
var invalid = RememberedControl(count:0,countConfirmed:true,paintVerified:true)
invalid.validate()
precondition(invalid.count == 100 && !invalid.countConfirmed && !invalid.selectedModeVerified)
var unverified = RememberedControl(barMode:false,verifiedEffects:[3,999],autoStartGPS:true)
unverified.validate()
precondition(!unverified.selectedModeVerified && unverified.verifiedEffects == [3])
print("PASS: local control settings round-trip, UUID isolation, unique migration, validation and activation guards")

// New renderer: replay real E1 0D masks into an emulated LED buffer, starting
// with an unrelated colour, to prove every address is overwritten/cleared.
func smooth(_ speed: Double, count: Int = 100, span: Int = 60,
            lengths: [Int] = [], reverse: Bool = false, brightness: Int = 20) -> SmoothBarFrame {
    SmoothBarFrame(count:count,speed:speed,brightness:brightness,reversed:reverse,
                   colorSpan:span,independentLengths:lengths)
}
func replay(_ payloads: [Data], into pixels: inout [SmoothBarFrame.Pixel]) {
    for data in payloads {
        let bytes = Array(data)
        precondition(bytes.count == 11+(pixels.count+7)/8)
        precondition(bytes[0] == 0xE1 && bytes[1] == 0x0D)
        let hs = Int(bytes[7])*256+Int(bytes[8])
        let color = SmoothBarFrame.Pixel(hue:hs>>7,value:Int(bytes[9]))
        for i in pixels.indices where (bytes[11+i/8] & UInt8(0x80>>(i%8))) != 0 {
            pixels[i] = color
        }
        if pixels.count % 8 != 0 {
            let unused = 8-pixels.count%8
            precondition(Int(bytes.last!) & ((1<<unused)-1) == 0)
        }
    }
}
let full = smooth(100,count:137,span:37)
precondition(full.lit == 137 && full.pixels.last?.hue == 0)
precondition(Set(full.pixels.prefix(37).map(\.hue)).count == 17)
precondition(full.pixels[0].hue == 240 && full.pixels[36].hue == 0)
precondition(smooth(0,count:137,span:37).lit == 0)
precondition(smooth(100,count:137,span:37,reverse:true).pixels == Array(full.pixels.reversed()))
let partial = smooth(50,count:137,span:37)
precondition(partial.pixels.contains { $0.value > 0 && $0.value < 20 })
let multi = smooth(100,count:150,span:60,lengths:[20,40,90])
precondition(multi.lengths == [20,40,90])
for offset in [0,20,60] { precondition(multi.pixels[offset].hue == 240) }
for endpoint in [19,59,149] { precondition(multi.pixels[endpoint].hue == 0) }
let multiHalf = smooth(50,count:150,span:60,lengths:[20,40,90])
precondition((9...10).contains(multiHalf.pixels[0..<20].filter{$0.value>0}.count))
precondition((19...20).contains(multiHalf.pixels[20..<60].filter{$0.value>0}.count))
precondition((44...45).contains(multiHalf.pixels[60..<150].filter{$0.value>0}.count))
precondition(!SmoothBarFrame.validLengths([20,40,89],count:150))
precondition(!SmoothBarFrame.validLengths([Int.max,1],count:150))
precondition(smooth(100,count:150,lengths:[20,40,89]).lengths == [150])
for layout in [[137],[20,40,77]] {
    var buffer = [SmoothBarFrame.Pixel](repeating:.init(hue:270,value:100),count:137)
    var prev: SmoothBarFrame? = nil
    for speed in Array(stride(from:0.0,through:100.0,by:0.5)) + Array(stride(from:100.0,through:0.0,by:-0.5)) {
        let f = smooth(speed,count:137,span:37,lengths:layout.count == 1 ? [] : layout)
        let packets = f.payloads(from:prev)
        replay(packets,into:&buffer)
        precondition(buffer == f.pixels)
        precondition(f.payloads(from:f).isEmpty)
        prev = f
    }
    precondition(buffer.allSatisfy { $0 == .off })
}
let longest = smooth(100,count:1944,span:400)
precondition(longest.payloads(from:nil).allSatisfy { SpeedBarFrame.wrap($0,sequence:1,command:0x0A).count <= 262 })
var animated = 0.0
for _ in 0..<100 {
    let next = BarMotion.step(current:animated,target:100,elapsed:0.1)
    precondition(next >= animated && next <= 100)
    animated = next
}
precondition(animated == 100)
for _ in 0..<100 { animated = BarMotion.step(current:animated,target:0,elapsed:0.1) }
precondition(animated == 0)
precondition(BarMotion.step(current:0,target:100,elapsed:60)<100)
let oldJSON = """
{"barMode":true,"count":100,"countConfirmed":true,"reversed":false,"paintCompatibility":false,"barBrightness":20,"paintVerified":true,"waveCompatibility":false,"verifiedEffects":[],"autoStartGPS":true}
"""
let oldSettings = try JSONDecoder().decode(RememberedControl.self,from:Data(oldJSON.utf8))
precondition(oldSettings.countConfirmed && oldSettings.smoothVersion == nil && oldSettings.colorSpan == nil)
var newSettings = oldSettings
newSettings.colorSpan = 45
newSettings.independentLengths = [30,70]
newSettings.smoothVersion = 7
newSettings.validate()
let newRestored = try JSONDecoder().decode(RememberedControl.self,from:JSONEncoder().encode(newSettings))
precondition(newRestored == newSettings)
print("PASS: smooth gradient, fractional tip, full mask replay, unequal lengths, zero/full, reversal, bounded motion and settings migration")
