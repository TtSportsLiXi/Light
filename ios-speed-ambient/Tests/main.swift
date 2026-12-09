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
