import Foundation

@main struct RoastMonitorTests {
    static func main() throws {
        let base=Date(timeIntervalSince1970:1_800_000_000)
        var count=0
        func check(_ passed:Bool,_ label:String) {
            guard passed else {fatalError("FAIL: "+label)}
            count+=1
        }
        func sample(_ t:Int,_ state:Int,_ receipt:Double,inlet:Int?=1955,rpm:Int?=9800) throws -> RoastStatusSample {
            var p=IKAWAWire.Packet()
            p.numbers=[1:[UInt64(t)],3:[180],4:[UInt64(state)],5:[200],9:[2000]]
            if let inlet {p.numbers[12]=[UInt64(bitPattern:Int64(inlet))]}
            if let rpm {p.numbers[13]=[UInt64(rpm)]}
            return try RoastStatusSample.decode(p,receivedAt:base.addingTimeInterval(receipt))
        }
        let status=try sample(123,3,2)
        check(status.elapsedSeconds==12.3 && status.inletC==195.5 && status.setpointC==200 && status.fanRPMMeasured==9800 && status.fanRPMTarget==nil,"scaling + measured optional fan")
        let absent=try sample(0,0,1,inlet:nil,rpm:nil)
        check(absent.inletC==nil && absent.fanRPMMeasured==nil && absent.elapsedSeconds==0,"absent not falsely zero")
        let zero=try sample(0,0,1,inlet:0,rpm:0)
        check(zero.inletC==0 && zero.fanRPMMeasured==0,"actual zero preserved")
        let signed=try sample(0,0,1,inlet:-25,rpm:nil)
        check(signed.inletC == -2.5,"signed int32 sensor value")
        for field in [1,3,4,5] {
            var p=IKAWAWire.Packet();p.numbers=[1:[123],3:[180],4:[3],5:[200]];p.numbers[field]=nil
            do {_=try RoastStatusSample.decode(p,receivedAt:base);fatalError("Missing required field accepted")}catch{count+=1}
        }
        for (field,values) in [(1,[UInt64.max]),(12,[99,100]),(13,[UInt64.max]),(12,[UInt64(10001)])] {
            var p=IKAWAWire.Packet();p.numbers=[1:[123],3:[180],4:[3],5:[200]];p.numbers[field]=values
            do {_=try RoastStatusSample.decode(p,receivedAt:base);fatalError("Malformed field accepted")}catch{count+=1}
        }
        // Sequence/CRC validation retained upstream; exercise actual status wire decoder.
        func number(_ f:UInt64,_ val:UInt64)->[UInt8]{IKAWAWire.varint(f<<3)+IKAWAWire.varint(val)}
        func blob(_ f:UInt64,_ val:[UInt8])->[UInt8]{IKAWAWire.varint((f<<3)|2)+IKAWAWire.varint(UInt64(val.count))+val}
        let payload=number(1,123)+number(3,180)+number(4,3)+number(5,200)+number(12,1955)+number(13,9800)
        let wire=IKAWAWire.frame(number(1,17)+number(2,1)+blob(13,payload))
        for split in 0...wire.count {
            var stream=FrameStream()
            let packets=stream.feed(wire.prefix(split))+stream.feed(wire.dropFirst(split))
            guard packets.count==1 else{fatalError("Fragmentation")}
            let p=try packets[0].get()
            let body=try IKAWAWire.response(p,for:.status,sequence:17)!
            let read=try RoastStatusSample.decode(body,receivedAt:base)
            check(read.inletC==195.5 && read.elapsedSeconds==12.3 && read.receivedAt==base,"fragmented status packet")
            let wrong=try IKAWAWire.response(p,for:.status,sequence:18)
            check(wrong==nil,"unexpected sequence")
        }
        var session=RoastMonitorSession(profileName:"=Synthetic",startedAt:base)
        session.ingest(absent)
        check(session.points(.inlet).isEmpty && session.samples.count==1,"idle not plotted")
        session.ingest(status)
        session.ingest(try sample(123,3,3)) // duplicate device clock, receipt retained
        session.ingest(try sample(143,3,4,inlet:nil,rpm:nil))
        session.ingest(try sample(163,3,5,inlet:2000,rpm:9850))
        session.ingest(try sample(263,3,15,inlet:2010,rpm:9900))
        let curve=session.points(.inlet)
        check(curve.count==3 && Set(curve.map(\.segment)).count==3,"duplicate/missing/time gap broken rather than fabricated")
        check(session.samples.count==6 && session.joinedRoast,"receipt rows preserved, mid-roast explicit")
        check(session.csv.contains("'=Synthetic") && session.csv.contains("195.5") && session.csv.contains("9800") && session.csv.contains("2027-"),"CSV text safety and verified fields")
        session.ingest(try sample(2,5,16))
        check(session.roastEnded && session.active,"cooldown continues status without plotting")
        session.ingest(try sample(0,0,17))
        check(!session.active && !session.interrupted && session.endReason=="Roaster returned to Idle","normal end")
        let prior=session.samples.count
        session.ingest(try sample(1,3,18))
        check(session.samples.count==prior,"stale callbacks after end ignored")
        var reset=RoastMonitorSession(profileName:"Synthetic",startedAt:base)
        reset.ingest(status);reset.ingest(try sample(1,3,3))
        check(reset.interrupted && reset.samples.count==1,"clock reset ends session")
        var second=RoastMonitorSession(profileName:"Synthetic",startedAt:base)
        second.ingest(status);second.ingest(try sample(0,5,3));second.ingest(try sample(0,3,4))
        check(second.interrupted && second.samples.count==2,"second roast cannot blend")
        var error=RoastMonitorSession(profileName:"Synthetic",startedAt:base)
        error.ingest(try sample(2,7,1))
        check(error.interrupted && error.endReason?.contains("Error")==true,"machine error stops")
        var cap=RoastMonitorSession(profileName:"Synthetic",startedAt:base)
        for i in 0..<RoastMonitorSession.maximumSamples+1 {cap.ingest(try sample(i,1,Double(i)))}
        check(cap.interrupted && cap.samples.count==RoastMonitorSession.maximumSamples,"bounded history")
        var observed=RoastMonitorSession(profileName:"Synthetic preheat",startedAt:base)
        observed.ingest(try sample(0,1,1))
        observed.ingest(try sample(5,3,3))
        check(!observed.joinedRoast && observed.samples.count==2,"observed preheat then first 0.5s not mid-roast")
        observed.ingest(try sample(205,3,23))
        check(observed.active && observed.samples.count==3 && Set(observed.points(.inlet).map(\.segment)).count==2,"resume gap preserves samples and breaks chart")
        observed.ingest(try sample(305,3,63))
        check(observed.interrupted && observed.samples.count==3,"uncertain elapsed continuity stops before merging")
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:dir)}
        let log=dir.appendingPathComponent("checkpoint.json")
        try JSONEncoder().encode(session).write(to:log)
        let recovered=IKAWABluetooth(checkpointURL:log)
        check(recovered.monitorSession==session && !recovered.monitoring,"completed session recovered unchanged; no automatic polling")
        var active=RoastMonitorSession(profileName:"Synthetic ongoing",startedAt:base)
        active.ingest(status)
        try JSONEncoder().encode(active).write(to:log)
        let stopped=IKAWABluetooth(checkpointURL:log)
        check(stopped.monitorSession?.samples==active.samples && stopped.monitorSession?.interrupted==true && stopped.monitorSession?.stoppedAt==status.receivedAt && !stopped.monitoring,"active checkpoint recovered as interrupted, not falsely live")
        var pro=RoastMonitorSession(profileName:"Synthetic Pro",startedAt:base)
        for n in 0...12 {pro.ingest(try sample(n*20,3,Double(n*2),inlet:1000+n*10))}
        check(pro.points(.setpoint).count==13,"reported target chart preserved")
        check(abs((pro.inletRoR().last?.value ?? 0)-30)<0.001,"20-second inlet rate expected 30 C/min")
        check(pro.mark(.colorChange,at:base.addingTimeInterval(24.1)),"manual color marker")
        check(pro.mark(.firstCrack,at:base.addingTimeInterval(24.2)),"manual first crack marker")
        check(!pro.mark(.firstCrack,at:base.addingTimeInterval(24.3)),"duplicate first crack rejected")
        pro.ingest(try sample(360,3,36,inlet:1200))
        check(pro.inletRoR().last?.elapsed ?? 0 < 36,"RoR never bridges polling gap")
        check(abs((pro.development?.ratio ?? 0)-100.0/3)<0.001,"development ratio from observed elapsed")
        check(!pro.mark(.secondCrack,at:base.addingTimeInterval(43)),"stale marker rejected")
        check(pro.mark(.secondCrack,at:base.addingTimeInterval(36.1)),"manual second crack captured")
        check(pro.csv.contains("manual_event,event_marked_utc") && pro.csv.contains("Color change; First crack"),"CSV includes markers")
        let encoded=try JSONEncoder().encode(pro)
        let decoded=try JSONDecoder().decode(RoastMonitorSession.self,from:encoded)
        check(decoded.events==pro.events,"markers persist across restoration")
        let checks=try IKAWABluetooth.offlineMonitoringChecks()
        for (name,ok) in checks.sorted(by:{$0.key<$1.key}) {check(ok,name);print("PASS: "+name)}
        check(Set(ReadCommand.allCases.map(\.rawValue))==Set([0,2,10,11,15,23]),"read-only allowlist unchanged")
        print("PASS: \(count) read-only roast monitor checks; synthetic data, no hardware, no new commands.")
    }
}
