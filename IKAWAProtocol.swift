import Foundation

// Independently implemented from the public libikawa protocol analysis (Apache-2.0)
// and the freekawa 0.1.0 wire schema and frame codec (MIT). No command that changes
// a roast profile, configuration, firmware or machine state is representable here.
enum ReadCommand: UInt8, CaseIterable {
    case bootloader = 0, machineType = 2, error = 10, status = 11, profile = 15, support = 23
    var label: String {
        switch self {
        case .bootloader: "Bootloader info"
        case .machineType: "Machine type"
        case .error: "Error status"
        case .status: "Machine status"
        case .profile: "Read profile"
        case .support: "Profile schema"
        }
    }
    var responseField: Int {
        switch self {
        case .bootloader: 3
        case .machineType: 4
        case .error: 12
        case .status: 13
        case .profile: 16
        case .support: 21
        }
    }
}
enum WireError: Error, Equatable { case malformed, crcMismatch, overflow, unsupported, missingField, rejected }
struct IKAWAWire {
    static func varint(_ n: UInt64) -> [UInt8] {
        var v=n; var bytes:[UInt8]=[]
        while v >= 128 { bytes.append(UInt8(v & 127) | 128); v >>= 7 }
        bytes.append(UInt8(v)); return bytes
    }
    static func crc(_ bytes: [UInt8], seed: UInt16 = 0xffff) -> [UInt8] {
        var r=UInt32(seed)
        for byte in bytes {
            let x=UInt32(byte) ^ (r & 255)
            let y=x ^ ((x << 4) & 255)
            r=(((r >> 8) & 255) | ((y << 8) & 65535)) ^ (y >> 4) ^ ((y << 3) & 65535)
        }
        return [UInt8((r >> 8) & 255), UInt8(r & 255)]
    }
    static func frame(_ payload: [UInt8], seed: UInt16 = 0xffff) -> Data {
        var out:[UInt8]=[0x7e]
        for b in payload + crc(payload, seed:seed) {
            if b == 0x7e {out += [0x7d,0x5e]}
            else if b == 0x7d {out += [0x7d,0x5d]}
            else {out.append(b)}
        }
        out.append(0x7e)
        return Data(out)
    }
    static func request(_ command: ReadCommand, seq: UInt32) -> Data {
        frame([0x08,command.rawValue,0x10] + varint(UInt64(seq)))
    }
    static func unwrap(_ escaped:[UInt8]) throws -> [UInt8] {
        var out:[UInt8]=[]; var i=0
        while i < escaped.count {
            let b=escaped[i]; i += 1
            if b != 0x7d {out.append(b); continue}
            guard i < escaped.count else { throw WireError.malformed }
            switch escaped[i] {
            case 0x5d: out.append(0x7d)
            case 0x5e: out.append(0x7e)
            default: throw WireError.malformed
            }
            i += 1
        }
        guard out.count >= 3 else { throw WireError.malformed }
        let payload=Array(out.dropLast(2)), actual=Array(out.suffix(2))
        guard crc(payload)==actual || crc(payload,seed:0xaaaa)==actual else {throw WireError.crcMismatch}
        return payload
    }
    struct Packet {
        var numbers:[Int:[UInt64]]=[:]
        var blobs:[Int:[[UInt8]]]=[:]
        func number(_ field:Int)->Int? { numbers[field]?.last.flatMap { Int(exactly:$0) } }
        func nested(_ field:Int) throws -> Packet {
            guard let b=blobs[field]?.last else {throw WireError.missingField}
            return try IKAWAWire.parse(b)
        }
        func repeated(_ field:Int) throws -> [Packet] {
            try (blobs[field] ?? []).map {try IKAWAWire.parse($0)}
        }
        func string(_ field:Int)->String? {
            blobs[field]?.last.flatMap {String(bytes:$0,encoding:.utf8)}
        }
    }
    static func parse(_ bytes:[UInt8]) throws -> Packet {
        guard bytes.count <= 32_768 else {throw WireError.overflow}
        var i=0; var p=Packet()
        func readVarint() throws -> UInt64 {
            var value:UInt64=0
            for shift in stride(from:0,through:63,by:7) {
                guard i<bytes.count else {throw WireError.malformed}
                let b=bytes[i];i += 1
                if shift==63 && b>1 {throw WireError.overflow}
                value |= UInt64(b & 127) << shift
                if b & 128==0 {return value}
            }
            throw WireError.overflow
        }
        while i<bytes.count {
            let key=try readVarint()
            guard let field=Int(exactly:key>>3), field>0, field<=536870911 else {throw WireError.malformed}
            switch key & 7 {
            case 0: p.numbers[field,default:[]].append(try readVarint())
            case 2:
                guard let n=Int(exactly:try readVarint()),n<=bytes.count-i else {throw WireError.malformed}
                p.blobs[field,default:[]].append(Array(bytes[i..<i+n])); i += n
            case 1: guard bytes.count-i>=8 else {throw WireError.malformed}; i += 8
            case 5: guard bytes.count-i>=4 else {throw WireError.malformed}; i += 4
            default: throw WireError.unsupported
            }
        }
        return p
    }
    static func response(_ payload:[UInt8], for command:ReadCommand, sequence:UInt32) throws -> Packet? {
        let result=try parse(payload)
        guard result.number(1)==Int(sequence) else {return nil}
        guard result.number(2)==1 else {throw WireError.rejected}
        return try result.nested(command.responseField)
    }
}
struct FrameStream {
    private var buffer:[UInt8]=[]
    private var started=false
    mutating func reset(){buffer.removeAll(keepingCapacity:true);started=false}
    mutating func feed(_ data:Data)->[Result<[UInt8],Error>] {
        var result:[Result<[UInt8],Error>]=[]
        for b in data {
            if b==0x7e {
                if started && !buffer.isEmpty {
                    let candidate=buffer
                    result.append(Result{try IKAWAWire.unwrap(candidate)})
                }
                buffer.removeAll(keepingCapacity:true);started=true
            } else if started {
                if buffer.count>=32_768 {result.append(.failure(WireError.overflow));reset()}
                else {buffer.append(b)}
            }
        }
        return result
    }
}
struct LiveRoastProfile {
    let name:String
    let temperatures:[(Double,Double)]
    let fan:[(Double,Double)]
    let schema:Int?
    /// Exact profile payload from a validated Read Profile response; retained
    /// for readback/backup comparison only, never encoded into a write command.
    let originalBytes:Data
    static func decode(_ payload:IKAWAWire.Packet) throws -> Self {
        guard let raw=payload.blobs[1],raw.count==1 else{throw WireError.missingField}
        let p=try payload.nested(1)
        guard let name=p.string(3),!name.isEmpty,name.count<=200 else {throw WireError.missingField}
        func points(_ field:Int, divisor:Double) throws -> [(Double,Double)] {
            let rows=try p.repeated(field)
            guard !rows.isEmpty,rows.count<=256 else {throw WireError.malformed}
            return try rows.map {row in
                guard let t=row.number(1),let v=row.number(2),t>=0,v>=0 else {throw WireError.missingField}
                return (Double(t)/10, Double(v)/divisor)
            }
        }
        return Self(name:name,temperatures:try points(4,divisor:10),fan:try points(5,divisor:1),schema:p.number(1),originalBytes:Data(raw[0]))
    }
}

// The Home status schema and FreeKAWA 0.1.0 telemetry normalizer agree on
// tenths of seconds and degrees Celsius. Unlike the upstream normalizer, an
// absent optional field is never turned into zero. Field 12 is the lower
// (inlet on Home) sensor, not a direct bean-temperature measurement.
struct RoastStatusSample: Codable, Equatable, Identifiable {
    let id: UUID
    let receivedAt: Date
    let elapsedTenths: Int
    let stateCode: Int
    let fanRaw: Int
    let heaterRaw: Int
    let lowerTempTenths: Int?
    let fanRPMMeasured: Int?
    let fanRPMTarget: Int?
    let setpointTenths: Int?

    var elapsedSeconds: Double { Double(elapsedTenths)/10 }
    var inletC: Double? { lowerTempTenths.map { Double($0)/10 } }
    var setpointC: Double? { setpointTenths.map { Double($0)/10 } }
    var stateLabel: String {
        [0:"Idle",1:"Preheat",2:"Ready",3:"Roasting",4:"Busy",5:"Cooldown",6:"Doser open",7:"Error",8:"Ready to blowover",9:"Test mode"][stateCode] ?? "Unknown (\(stateCode))"
    }
    static func decode(_ packet: IKAWAWire.Packet, receivedAt: Date) throws -> Self {
        func signed(_ field: Int, required: Bool = false) throws -> Int? {
            guard let values = packet.numbers[field] else {
                if required { throw WireError.missingField }
                // Reject an unexpected wire type instead of treating it as absent.
                if packet.blobs[field] != nil { throw WireError.malformed }
                return nil
            }
            guard values.count == 1, packet.blobs[field] == nil,
                  let raw = values.first, let value = Int32(exactly: Int64(bitPattern: raw))
            else { throw WireError.malformed }
            return Int(value)
        }
        guard let time = try signed(1, required:true), time >= 0,
              let fan = try signed(3, required:true), fan >= 0,
              let state = try signed(4, required:true), state >= 0,
              let heater = try signed(5, required:true), heater >= 0 else { throw WireError.malformed }
        let inlet = try signed(12), setpoint = try signed(9)
        let rpm = try signed(13), rpmTarget = try signed(14)
        // Broad encoding sanity only, not operational limits or a safety judgement.
        for temp in [inlet,setpoint].compactMap({$0}) where !(-1000...10000).contains(temp) { throw WireError.malformed }
        for speed in [rpm,rpmTarget].compactMap({$0}) where speed < 0 { throw WireError.malformed }
        return Self(id:UUID(),receivedAt:receivedAt,elapsedTenths:time,stateCode:state,
                    fanRaw:fan,heaterRaw:heater,lowerTempTenths:inlet,
                    fanRPMMeasured:rpm,fanRPMTarget:rpmTarget,setpointTenths:setpoint)
    }
}

struct RoastMonitorSession: Codable, Equatable, Identifiable {
    static let maximumSamples = 1800
    let id: UUID
    let profileName: String
    let startedAt: Date
    private(set) var samples: [RoastStatusSample] = []
    private(set) var stoppedAt: Date?
    private(set) var endReason: String?
    private(set) var interrupted = false
    private(set) var roastEnded = false
    private(set) var joinedRoast = false
    enum EventKind: String, Codable, CaseIterable {
        case colorChange="Color change", firstCrack="First crack", secondCrack="Second crack"
    }
    struct Event: Codable, Equatable, Identifiable {
        let kind:EventKind
        let sampleID:UUID
        let elapsedSeconds:Double
        let receivedAt:Date
        let markedAt:Date
        var id:String {kind.rawValue}
    }
    // Optional for backwards compatibility with existing Build 12/13 checkpoints.
    private(set) var recordedEvents:[Event]?
    var events:[Event] {recordedEvents ?? []}
    var active: Bool { stoppedAt == nil }
    var latest: RoastStatusSample? { samples.last }

    init(profileName: String, startedAt: Date) {
        id=UUID();self.profileName=profileName;self.startedAt=startedAt
    }

    // Only validated status packets from this explicitly started polling
    // session enter the log. No synthetic clock, interpolation or fake readings.
    mutating func ingest(_ sample: RoastStatusSample) {
        guard active else { return }
        guard sample.receivedAt >= startedAt,
              samples.last.map({sample.receivedAt >= $0.receivedAt}) ?? true else {
            finish("Phone receipt time went backwards",at:sample.receivedAt,interrupted:true);return
        }
        if samples.count >= Self.maximumSamples {
            finish("Monitoring sample limit reached; export this log",at:sample.receivedAt,interrupted:true);return
        }
        let lastRoast=samples.last(where:{$0.stateCode==3})
        if sample.stateCode == 3 {
            guard !roastEnded else {
                finish("New roast detected; start a separate monitoring log",at:sample.receivedAt,interrupted:true);return
            }
            if let lastRoast, sample.elapsedTenths < lastRoast.elapsedTenths {
                finish("Roaster elapsed time reset unexpectedly",at:sample.receivedAt,interrupted:true);return
            }
            if let lastRoast, sample.receivedAt.timeIntervalSince(lastRoast.receivedAt)>6,
               abs(sample.elapsedSeconds-lastRoast.elapsedSeconds-sample.receivedAt.timeIntervalSince(lastRoast.receivedAt))>8 {
                finish("Roast continuity uncertain after a gap; separate log required",at:sample.receivedAt,interrupted:true);return
            }
            // Polling can first see Roasting a fraction of a second after
            // the transition. A recent observed Preheat/Ready is not a mid-roast join.
            if lastRoast==nil, sample.elapsedTenths>0 {
                let sawStart = samples.last.map { [0,1,2].contains($0.stateCode) &&
                    sample.receivedAt.timeIntervalSince($0.receivedAt)<=6 && sample.elapsedSeconds<=6 } ?? false
                joinedRoast = !sawStart
            }
        } else if lastRoast != nil {roastEnded=true}
        samples.append(sample)
        if sample.stateCode == 7 || sample.stateCode == 9 || !(0...9).contains(sample.stateCode) {
            finish("Machine reported \(sample.stateLabel); monitoring stopped",at:sample.receivedAt,interrupted:true)
        } else if roastEnded && sample.stateCode == 0 {
            finish("Roaster returned to Idle",at:sample.receivedAt,interrupted:false)
        }
    }

    mutating func finish(_ reason:String, at:Date, interrupted:Bool) {
        guard active else { return }
        stoppedAt=at;endReason=reason;self.interrupted=interrupted
    }

    // A tap records only the most recent verified sample, never an
    // extrapolated time or a command to the machine.
    @discardableResult mutating func mark(_ kind:EventKind, at now:Date) -> Bool {
        guard active,let sample=latest,sample.stateCode==3,
              now>=sample.receivedAt,now.timeIntervalSince(sample.receivedAt)<=6,
              !events.contains(where:{$0.kind==kind}) else{return false}
        if kind == .secondCrack && !events.contains(where:{$0.kind == .firstCrack}) {return false}
        if kind == .colorChange && events.contains(where:{$0.kind == .firstCrack || $0.kind == .secondCrack}) {return false}
        recordedEvents=events+[Event(kind:kind,sampleID:sample.id,elapsedSeconds:sample.elapsedSeconds,receivedAt:sample.receivedAt,markedAt:now)]
        return true
    }
    var development: (seconds:Double,ratio:Double)? {
        guard let first=events.first(where:{$0.kind == .firstCrack}),
              let last=samples.last(where:{$0.stateCode==3}),
              last.elapsedSeconds>0,last.elapsedSeconds>=first.elapsedSeconds else{return nil}
        let dt=last.elapsedSeconds-first.elapsedSeconds
        return (dt,100*dt/last.elapsedSeconds)
    }
    enum Series { case inlet, setpoint, measuredRPM, fanRaw }
    struct ChartPoint: Identifiable {
        let id: UUID
        let elapsed: Double
        let value: Double
        let segment: Int
    }
    func points(_ series: Series) -> [ChartPoint] {
        var result:[ChartPoint]=[]
        var previous:RoastStatusSample?
        var segment=0
        for sample in samples where sample.stateCode==3 {
            let value:Double?
            switch series {
            case .inlet: value=sample.inletC
            case .setpoint: value=sample.setpointC
            case .measuredRPM: value=sample.fanRPMMeasured.map(Double.init)
            case .fanRaw: value=Double(sample.fanRaw)
            }
            guard let value else {previous=nil;segment+=1;continue}
            if let previous {
                if sample.elapsedTenths==previous.elapsedTenths {continue}
                if sample.receivedAt.timeIntervalSince(previous.receivedAt)>6 ||
                    sample.elapsedSeconds-previous.elapsedSeconds>6 {segment+=1}
            }
            result.append(ChartPoint(id:sample.id,elapsed:sample.elapsedSeconds,value:value,segment:segment))
            previous=sample
        }
        return result
    }

    // Finite-difference inlet-air rate of rise, averaged over ~10–20
    // seconds of received samples. Never bridge missing/gapped segments.
    func inletRoR()->[ChartPoint] {
        let inlet=points(.inlet)
        var result:[ChartPoint]=[]
        for (index,point) in inlet.enumerated() {
            guard let baseline=inlet[..<index].reversed().first(where:{
                $0.segment==point.segment && point.elapsed-$0.elapsed>=10 && point.elapsed-$0.elapsed<=20
            }) else{continue}
            let rate=(point.value-baseline.value)*60/(point.elapsed-baseline.elapsed)
            result.append(ChartPoint(id:point.id,elapsed:point.elapsed,value:rate,segment:point.segment))
        }
        return result
    }

    var csv: String {
        let clock=ISO8601DateFormatter();clock.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
        func quote(_ s:String)->String {
            // Preserve the underlying profile name; make spreadsheet export text-safe.
            let first=s.trimmingCharacters(in:.whitespacesAndNewlines).first
            let safe=first.map{"=+-@".contains($0)} == true ? "'"+s:s
            return "\""+safe.replacingOccurrences(of:"\"",with:"\"\"")+"\""
        }
        func number(_ n:Int?)->String {n.map(String.init) ?? ""}
        func tenths(_ n:Int?)->String {n.map{String(format:"%.1f",locale:Locale(identifier:"en_US_POSIX"),Double($0)/10)} ?? ""}
        var rows=[
            "source,profile,monitor_started_utc,monitor_stopped_utc,monitor_end_reason,reading_received_utc,machine_state,machine_elapsed_seconds,lower_inlet_c,fan_raw,fan_rpm_measured,fan_rpm_target,heater_raw,setpoint_c,manual_event,event_marked_utc",
        ]
        let prefix=["IKAWA Home read-only status",profileName,clock.string(from:startedAt),
                    stoppedAt.map{clock.string(from:$0)} ?? "",endReason ?? ""].map(quote)
        for s in samples {
            rows.append((prefix+[quote(clock.string(from:s.receivedAt)),quote(s.stateLabel),
                                  tenths(s.elapsedTenths),tenths(s.lowerTempTenths),String(s.fanRaw),
                                  number(s.fanRPMMeasured),number(s.fanRPMTarget),String(s.heaterRaw),tenths(s.setpointTenths),
                                  quote(events.filter{$0.sampleID==s.id}.map{$0.kind.rawValue}.joined(separator:"; ")),
                                  quote(events.filter{$0.sampleID==s.id}.map{clock.string(from:$0.markedAt)}.joined(separator:"; "))]).joined(separator:","))
        }
        return rows.joined(separator:"\n")+"\n"
    }
}
