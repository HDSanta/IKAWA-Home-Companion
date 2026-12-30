import Foundation
func check(_ condition: @autoclosure ()->Bool,_ label:String) {
    if !condition() { fatalError("FAIL: "+label) }
}
@main struct ProtocolTests {
  static func main() throws {
    var count=0
    check(Set(ReadCommand.allCases.map(\.rawValue)) == Set([0,2,10,11,15,23]),"exact allowlist")
    count += 1
    for (cmd,seq,expected) in expectedVectors {
      let request=IKAWAWire.request(ReadCommand(rawValue:cmd)!,seq:seq)
      check(Array(request)==expected,"reference frame")
      check(request.count<=20,"one BLE write")
      for split in 0...request.count {
        var stream=FrameStream()
        let results=stream.feed(request.prefix(split))+stream.feed(request.dropFirst(split))
        check(results.count==1,"fragment count")
        let payload=try results[0].get()
        check(payload==[8,cmd,16,UInt8(seq)],"exact fragment decode")
        count += 1
      }
      count += 2
    }
    func number(_ f:UInt64,_ value:UInt64)->[UInt8] {IKAWAWire.varint(f<<3)+IKAWAWire.varint(value)}
    func blob(_ f:UInt64,_ b:[UInt8])->[UInt8] {IKAWAWire.varint((f<<3)|2)+IKAWAWire.varint(UInt64(b.count))+b}
    let inner=number(1,1)+blob(3,Array("Cold profile".utf8))+blob(4,number(1,0)+number(2,550))+blob(4,number(1,3600)+number(2,2430))+blob(5,number(1,0)+number(2,200))
    let response=number(1,22)+number(2,1)+blob(16,blob(1,inner))
    let frame=IKAWAWire.frame(response)
    for split in 0...frame.count {
        var stream=FrameStream()
        let results=stream.feed(frame.prefix(split))+stream.feed(frame.dropFirst(split))
        check(results.count==1,"profile fragmented response")
        let payload=try results[0].get()
        let parsed=try IKAWAWire.response(payload,for:.profile,sequence:22)!
        let profile=try LiveRoastProfile.decode(parsed)
        check(profile.name=="Cold profile" && profile.temperatures.last?.0==360.0 && profile.temperatures.last?.1==243.0,"profile decode")
        let other=try IKAWAWire.response(payload,for:.profile,sequence:23)
        check(other==nil,"sequence mismatch ignored")
        count += 3
    }
    for seed:UInt16 in [0xffff,0xaaaa] {
      let payload:[UInt8]=[0x7d,0x7e,5]
      let good=IKAWAWire.frame(payload,seed:seed)
      var parser=FrameStream()
      let parsed=parser.feed(good)
      check(try! parsed[0].get()==payload,"escaped CRC seed")
      count+=1
    }
    var damaged=Array(frame);damaged[2]^=1
    var parser=FrameStream()
    let bad=parser.feed(Data(damaged))
    check(bad.count==1,"damaged frame consumed")
    if case .failure = bad[0] {} else {fatalError("CRC accepted damaged frame")}
    count += 1
    let rejected=number(1,22)+number(2,2)+blob(16,blob(1,inner))
    do { _=try IKAWAWire.response(rejected,for:.profile,sequence:22);fatalError("non-OK response accepted") } catch {}
    count += 1
    let noProfile=number(1,22)+number(2,1)
    do { _=try IKAWAWire.response(noProfile,for:.profile,sequence:22);fatalError("missing response accepted") } catch {}
    count += 1
    print("PASS: \(count) protocol fixtures; no hardware touched.")
  }
}
