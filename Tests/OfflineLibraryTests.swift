import Foundation
func verify(_ yes:@autoclosure ()->Bool,_ label:String) {guard yes() else{fatalError("FAIL: "+label)};print("PASS: "+label)}
@main struct OfflineLibraryTests {
    static func main() throws {
        func n(_ f:UInt64,_ v:UInt64)->[UInt8]{IKAWAWire.varint(f<<3)+IKAWAWire.varint(v)}
        func b(_ f:UInt64,_ bytes:[UInt8])->[UInt8]{IKAWAWire.varint(f<<3|2)+IKAWAWire.varint(UInt64(bytes.count))+bytes}
        func point(_ a:UInt64,_ x:UInt64,_ y:UInt64)->[UInt8]{b(a,n(1,x)+n(2,y))}
        func link(_ payload:[UInt8])->String{"https://share.ikawa.support/profile_home/?"+Data(payload).base64EncodedString()}
        let bytes=n(1,1)+b(2,Array(repeating:0xff,count:16))+b(3,Array(" Synthetic Bóia ".utf8))+point(4,0,500)+point(4,2000,2400)+point(5,0,200)+point(5,2000,180)+point(7,2600,190)+b(12,[0xfe,0xff])
        let uri=link(bytes)
        let p=try ImportedProfile.decodeLink(uri,at:Date(timeIntervalSince1970:1))
        verify(p.originalBytes==Data(bytes)&&p.originalURL==uri&&p.userBatch==nil,"original bytes/URI retained, batch unknown")
        verify(p.temperatures==[OfflinePoint(seconds:0,value:50),OfflinePoint(seconds:200,value:240)],"tenths time and °C decode")
        verify(p.fan.last?.value==180&&p.cooling.last?.seconds==260&&p.cooling.last?.value==190,"fan and cooldown remain raw")
        let escaped=uri.replacingOccurrences(of:"+",with:"%2B")
        let e=try ImportedProfile.decodeLink(escaped)
        verify(e.originalBytes==p.originalBytes&&e.originalURL==escaped,"literal + and percent encoded + lossless")
        for bad in [uri.replacingOccurrences(of:"https:",with:"http:"),uri.replacingOccurrences(of:"share.ikawa.support",with:"example.com"),uri+"#fragment",uri+"&x=1",link(bytes+n(1,2)),link(bytes+point(5,2100,256)),link(bytes+point(4,1,1))] {
            do{_=try ImportedProfile.decodeLink(bad);fatalError("bad accepted")}catch{print("PASS: rejected invalid source or malformed profile")}
        }
        var archive=CompanionArchive.empty;try archive.append(p)
        do {try archive.append(p);fatalError("duplicate accepted")} catch OfflineLibraryError.duplicate {print("PASS: exact duplicate rejected")}
        archive.profiles[0].userBatch=100
        let record=TastingRecord(id:UUID(),date:Date(timeIntervalSince1970:2),coffee:"Synthetic",profileID:p.id,profileName:p.name,notes:"Manual notes only",rating:4)
        archive.tasting.append(record)
        let encoded=try archive.encoded();let reloaded=try CompanionArchive.decoded(encoded)
        verify(reloaded==archive,"archive lossless and owner batch persists")
        var combined=archive;try combined.merge(reloaded)
        verify(combined==archive,"merging backup is idempotent")
        var badArchive=archive;badArchive.profiles[0].userBatch=75
        do { _=try badArchive.encoded();fatalError("bad label accepted") } catch {print("PASS: invalid batch rejected")}
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        let file=OfflineArchiveFile(url:dir.appendingPathComponent("library.json"))
        let empty=try file.load();verify(empty == .empty,"missing archive starts empty")
        try file.save(archive);let persisted=try file.load();verify(persisted==archive,"atomic local archive persistence")
        do {try file.save(badArchive);fatalError("bad archive saved")}catch{print("PASS: invalid save refused")}
        let still=try file.load();verify(still==archive,"invalid save preserves previous archive")
        if CommandLine.arguments.count==3 {
            let urls=try String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8).split(whereSeparator:\.isNewline)
            let expected=try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2]))) as! [[String:Any]]
            for (url,item) in zip(urls,expected) {
                let real=try ImportedProfile.decodeLink(String(url))
                verify(real.id==item["payloadSHA256"] as? String&&real.name==item["name"] as? String&&real.userBatch==nil,"official fixture hash, name and unknown capacity")
                let temp=item["temperatureRaw"] as! [[Double]],fan=item["airflowRaw"] as! [[Double]],cool=item["cooldownRaw"] as! [[Double]]
                verify(real.temperatures==temp.map{OfflinePoint(seconds:$0[0]/10,value:$0[1]/10)}&&real.fan==fan.map{OfflinePoint(seconds:$0[0]/10,value:$0[1])}&&real.cooling==cool.map{OfflinePoint(seconds:$0[0]/10,value:$0[1])},"official fixture matches independently decoded points")
            }
        }
        // Future transfer preflight evidence only: identical original bytes,
        // explicit matching batch and schema, exact lower sensor and cooldown.
        let transferBytes=n(1,1)+b(2,Array(repeating:0xAB,count:16))+b(3,Array("Synthetic exact".utf8))+point(4,0,500)+point(4,2000,2400)+point(5,0,200)+point(5,2000,180)+n(6,1)+point(7,2600,190)
        var original=try ImportedProfile.decodeLink(link(transferBytes))
        original.userBatch=100
        let same=try LiveRoastProfile.decode(IKAWAWire.parse(b(1,transferBytes)))
        let match=try OriginalProfileReadbackAudit.inspect(original:original,readback:same,verifiedMachineBatch:100,reportedSchema:1)
        verify(!match.requiresReview && match.exactBytesMatch,"offline exact readback bytes reviewed; not a heating safety pass")
        let unknownBatch=try OriginalProfileReadbackAudit.inspect(original:original,readback:same,verifiedMachineBatch:nil,reportedSchema:1)
        verify(unknownBatch.requiresReview && !unknownBatch.explicitBatchMatches,"unknown capacity blocks exact readback review")
        let wrongBatch=try OriginalProfileReadbackAudit.inspect(original:original,readback:same,verifiedMachineBatch:50,reportedSchema:1)
        verify(wrongBatch.requiresReview && !wrongBatch.explicitBatchMatches,"50/100 mismatch not interchangeable")
        let schemaMismatch=try OriginalProfileReadbackAudit.inspect(original:original,readback:same,verifiedMachineBatch:100,reportedSchema:2)
        verify(schemaMismatch.requiresReview && !schemaMismatch.schemaMatches,"schema mismatch blocks review")
        let modified=try LiveRoastProfile.decode(IKAWAWire.parse(b(1,transferBytes+n(99,1))))
        let different=try OriginalProfileReadbackAudit.inspect(original:original,readback:modified,verifiedMachineBatch:100,reportedSchema:1)
        verify(different.requiresReview && !different.exactBytesMatch,"unknown-byte change is not silently accepted")
        var noSensor=try ImportedProfile.decodeLink(uri);noSensor.userBatch=100
        let noSensorReadback=try LiveRoastProfile.decode(IKAWAWire.parse(b(1,bytes)))
        let incomplete=try OriginalProfileReadbackAudit.inspect(original:noSensor,readback:noSensorReadback,verifiedMachineBatch:100,reportedSchema:1)
        verify(incomplete.requiresReview && !incomplete.hasExactLowerSensorAndCooldown,"missing original sensor not inferred")
        print("PASS all offline import/archive tests; no network or hardware.")
    }
}
