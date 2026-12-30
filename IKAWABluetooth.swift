import Foundation
import Combine
import CoreBluetooth

final class IKAWABluetooth: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Found:Identifiable { let id:UUID; let label:String; let rssi:Int }
    static let service=CBUUID(string:"C92A6046-6C8D-4116-9D1D-D20A8F6A245F")
    static let tx=CBUUID(string:"851A4582-19C1-4E6C-AB37-E7A03766BA16")
    static let rx=CBUUID(string:"948C5059-7F00-46D9-AC55-BF090AE066E3")
    @Published private(set) var phase="Offline"
    @Published private(set) var adapter="Not requested"
    @Published private(set) var found:[Found]=[]
    @Published private(set) var ready=false
    @Published private(set) var busy=false
    @Published private(set) var steps:[String:String]=[:]
    @Published private(set) var log:[String]=[]
    @Published private(set) var model:String?
    @Published private(set) var bootloader:String?
    @Published private(set) var schema:Int?
    @Published private(set) var machineState:String?
    @Published private(set) var errorState:String?
    @Published private(set) var heaterRaw:Int?
    @Published private(set) var fanRaw:Int?
    @Published private(set) var inletRaw:Int?
    @Published private(set) var lastStatus:Date?
    @Published private(set) var loaded:LiveRoastProfile?
    @Published private(set) var lastProfileAt:Date?
    @Published private(set) var monitoring=false
    @Published private(set) var liveStatus:RoastStatusSample?
    @Published private(set) var monitorPaused=false
    @Published private(set) var logSaveError:String?
    @Published private(set) var monitorSession:RoastMonitorSession? {didSet {saveMonitorCheckpoint()}}
    private let checkpointURL:URL?
    override convenience init(){self.init(checkpointURL:nil)}
    init(checkpointURL:URL?) {
        self.checkpointURL=checkpointURL
        super.init()
        #if DEBUG
        if ProcessInfo.processInfo.environment["IKAWA_UI_TEST_DASHBOARD"]=="1",
           ProcessInfo.processInfo.environment["IKAWA_UI_TEST_ARCHIVE"] != nil {
            let base=Date().addingTimeInterval(-145)
            var preview=RoastMonitorSession(profileName:"Synthetic dashboard preview",startedAt:base)
            for n in 0...70 {
                let seconds=Double(n*2)
                let measured=Int(450+1850*(1-exp(-seconds/30)))
                var p=IKAWAWire.Packet()
                p.numbers=[1:[UInt64(n*20)],3:[200],4:[3],5:[45],9:[UInt64(2450)],12:[UInt64(measured)],13:[12450]]
                if let sample=try? RoastStatusSample.decode(p,receivedAt:base.addingTimeInterval(seconds)) {preview.ingest(sample)}
                if n==30 {_=preview.mark(.colorChange,at:base.addingTimeInterval(seconds))}
                if n==55 {_=preview.mark(.firstCrack,at:base.addingTimeInterval(seconds))}
            }
            preview.finish("Synthetic test fixture — no hardware",at:base.addingTimeInterval(140),interrupted:false)
            monitorSession=preview
            return
        }
        #endif
        if let url=checkpointURL, FileManager.default.fileExists(atPath:url.path) {
            do {
                var restored=try JSONDecoder().decode(RoastMonitorSession.self,from:Data(contentsOf:url))
                if restored.active {restored.finish("App closed; last recorded samples recovered",at:restored.latest?.receivedAt ?? restored.startedAt,interrupted:true)}
                monitorSession=restored
            } catch {logSaveError="Previous monitoring log could not be recovered. Export any current readings."}
        }
    }
    static func appCheckpointURL()->URL? {
        guard let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else{return nil}
        let test=ProcessInfo.processInfo.environment["IKAWA_UI_TEST_ARCHIVE"]
        return base.appendingPathComponent("IKAWA",isDirectory:true).appendingPathComponent(test.map{"monitor-test-"+$0+".json"} ?? "monitor-current.json")
    }
    private func saveMonitorCheckpoint() {
        guard let url=checkpointURL,let capture=monitorSession else{return}
        do {
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            try JSONEncoder().encode(capture).write(to:url,options:.atomic)
            logSaveError=nil
        } catch {logSaveError="Could not save monitoring log locally. Export the CSV before closing."}
    }
    private var central:CBCentralManager?
    private var candidates:[UUID:CBPeripheral]=[:]
    private var peripheral:CBPeripheral?
    private var closingPeripheral:CBPeripheral?
    private var write:CBCharacteristic?
    private var notify:CBCharacteristic?
    private var stream=FrameStream()
    private var queue:[ReadCommand]=[]
    private var current:(ReadCommand,UInt32)?
    private var seq:UInt32=0
    private var writeAcknowledged=false
    private var validatedResponse:IKAWAWire.Packet?
    private var validatedResponseAt:Date?
    private var timeout:DispatchWorkItem?
    private var scanTimeout:DispatchWorkItem?
    private var monitorTimer:Timer?
    private var wantsScan=false
    private var refreshAfterReads=false
    private var generation=UUID()
    private func record(_ text:String){
        let t=Date().formatted(date:.omitted,time:.standard)
        log.append(t+"  "+text); if log.count>120 {log.removeFirst(log.count-120)}
    }
    private func setStep(_ title:String,_ result:String){steps[title]=result;record(title+": "+result)}
    func scan(){
        guard peripheral==nil,!busy else {return}
        // Do not reuse a GATT session until asynchronous cancellation completes.
        if let closing=closingPeripheral,closing.state != .disconnected {
            phase="Waiting for previous disconnect — try again";return
        }
        closingPeripheral=nil
        found=[];candidates=[:];wantsScan=true
        if central==nil {phase="Requesting Bluetooth";central=CBCentralManager(delegate:self,queue:.main)}
        else if central?.state == .poweredOn {startScan()}
        else {phase="Bluetooth unavailable";wantsScan=false}
    }
    func centralManagerDidUpdateState(_ central:CBCentralManager){
        switch central.state {
        case .poweredOn: adapter="Ready";setStep("Bluetooth adapter","Pass");if wantsScan {startScan()}
        case .poweredOff: adapter="Off";stopForAdapter("Bluetooth is off")
        case .unauthorized: adapter="Permission denied";stopForAdapter("Bluetooth not authorized")
        case .unsupported: adapter="Unsupported";stopForAdapter("Bluetooth unavailable on this device")
        case .resetting: adapter="Resetting";stopForAdapter("Bluetooth is resetting")
        default: adapter="Unknown";phase="Waiting for Bluetooth"
        }
    }
    private func stopForAdapter(_ message:String){
        wantsScan=false;central?.stopScan();scanTimeout?.cancel()
        stopMonitor(reason:message,interrupted:true)
        closeSession();phase=message;record(message)
    }
    private func startScan(){
        guard wantsScan,peripheral==nil,closingPeripheral==nil,let c=central,c.state == .poweredOn else{return}
        wantsScan=false;phase="Scanning for IKAWA";record("Scanning for known IKAWA service")
        c.scanForPeripherals(withServices:[Self.service],options:[CBCentralManagerScanOptionAllowDuplicatesKey:false])
        scanTimeout?.cancel()
        let work=DispatchWorkItem{[weak self] in
            guard let self,self.phase=="Scanning for IKAWA" else{return}
            self.central?.stopScan()
            self.phase=self.found.isEmpty ? "No roaster discovered" : "Choose roaster"
            self.setStep("Device discovery", self.found.isEmpty ? "No response — release other app" : "Pass")
        }
        scanTimeout=work;DispatchQueue.main.asyncAfter(deadline:.now()+8,execute:work)
    }
    func centralManager(_ central:CBCentralManager,didDiscover p:CBPeripheral,advertisementData:[String:Any],rssi RSSI:NSNumber){
        guard phase=="Scanning for IKAWA" else{return}
        candidates[p.identifier]=p
        if !found.contains(where:{$0.id==p.identifier}) {
            found.append(Found(id:p.identifier,label:"IKAWA roaster "+String(found.count+1),rssi:RSSI.intValue))
            setStep("Device discovery","Pass")
        }
    }
    func connect(_ id:UUID){
        guard let c=central,c.state == .poweredOn,let p=candidates[id],peripheral==nil,closingPeripheral==nil,!busy,
              phase=="Scanning for IKAWA" || phase=="Choose roaster" else{return}
        c.stopScan();scanTimeout?.cancel()
        resetSession(); generation=UUID(); peripheral=p;p.delegate=self
        phase="Connecting";busy=true;record("Connecting to selected IKAWA device")
        c.connect(p,options:nil);armConnectionTimeout()
    }
    private func armConnectionTimeout(){
        timeout?.cancel();let token=generation
        let work=DispatchWorkItem{[weak self] in
            guard let self,self.generation==token,!self.ready else{return}
            self.failConnection("Connection setup timed out")
        };timeout=work;DispatchQueue.main.asyncAfter(deadline:.now()+12,execute:work)
    }
    func centralManager(_ central:CBCentralManager,didConnect p:CBPeripheral){
        guard p===peripheral else{return}
        setStep("GATT connection","Pass");phase="Discovering service"
        p.discoverServices([Self.service])
    }
    func centralManager(_ central:CBCentralManager,didFailToConnect p:CBPeripheral,error:Error?){
        if p===closingPeripheral {closingPeripheral=nil;return}
        guard p===peripheral else{return}
        failConnection("Connection failed — close other IKAWA app")
    }
    func centralManager(_ central:CBCentralManager,didDisconnectPeripheral p:CBPeripheral,error:Error?){
        if p===closingPeripheral {closingPeripheral=nil;return}
        guard p===peripheral else{return}
        stopMonitor(reason:"Bluetooth connection lost",interrupted:true)
        resetSession();phase="Disconnected";record("Bluetooth disconnected; live readings cleared; monitoring log retained")
    }
    func peripheral(_ p:CBPeripheral,didDiscoverServices error:Error?){
        guard p===peripheral, error==nil,let service=p.services?.first(where:{$0.uuid==Self.service}) else {
            if p===peripheral {failConnection("IKAWA service not found")};return
        }
        setStep("IKAWA service","Pass")
        p.discoverCharacteristics([Self.tx,Self.rx],for:service)
    }
    func peripheral(_ p:CBPeripheral,didDiscoverCharacteristicsFor service:CBService,error:Error?){
        guard p===peripheral,service.uuid==Self.service,error==nil,
              let tx=service.characteristics?.first(where:{$0.uuid==Self.tx}),
              let rx=service.characteristics?.first(where:{$0.uuid==Self.rx}),
              tx.properties.contains(.write),rx.properties.contains(.notify) || rx.properties.contains(.indicate) else {
            if p===peripheral {failConnection("Required GATT characteristics not available")};return
        }
        write=tx;notify=rx;setStep("GATT characteristics","Pass")
        phase="Subscribing";p.setNotifyValue(true,for:rx)
    }
    func peripheral(_ p:CBPeripheral,didUpdateNotificationStateFor characteristic:CBCharacteristic,error:Error?){
        guard p===peripheral,characteristic.uuid==Self.rx else{return}
        guard error==nil,characteristic.isNotifying else {failConnection("Response subscription failed — reconnect");return}
        guard !ready else{return}
        timeout?.cancel();ready=true;busy=false;phase="Connected — read-only"
        setStep("Response subscription","Pass");runDiagnostics()
    }
    func disconnect(){
        stopMonitor(reason:"Disconnected by user",interrupted:true)
        closeSession();phase="Disconnected";record("Disconnected by user")
    }
    func suspend(){
        guard peripheral != nil || wantsScan || phase=="Scanning for IKAWA" || !found.isEmpty else{return}
        if ready {
            // Keep an established connection even before monitoring starts.
            // Only an active monitor owns a timer; no idle background polling.
            // iOS may suspend the timer or terminate the connection.
            monitorPaused=true
            liveStatus=nil;saveMonitorCheckpoint()
            record(monitoring ? "Background: polling subject to iOS scheduling; existing samples saved" :
                                "Background: idle read-only connection retained")
            return
        }
        stopMonitor(reason:"App moved to background",interrupted:true)
        closeSession();phase="Offline — app in background";record("Read-only session stopped in background")
    }
    func resumeForeground(){
        guard monitorPaused else{return}
        monitorPaused=false;liveStatus=nil
        guard ready,peripheral?.state == .connected,notify?.isNotifying == true else {
            failConnection("Bluetooth connection unavailable after background");return
        }
        if monitoring {
            record("Foreground: resuming same read-only monitoring log")
            if !busy {status()}
            scheduleMonitorTimer()
        } else {
            record("Foreground: refreshing existing read-only connection")
            // Avoid displaying an old recipe or machine status as current.
            // If a read is already in flight, let its validated response finish
            // before starting an additional refresh.
            loaded=nil;lastProfileAt=nil;lastStatus=nil;machineState=nil;errorState=nil
            heaterRaw=nil;fanRaw=nil;inletRaw=nil
            if busy {refreshAfterReads=true}
            else {refreshAfterReads=false;start([.status,.error,.profile])}
        }
    }
    private func failConnection(_ reason:String){
        stopMonitor(reason:reason,interrupted:true)
        closeSession();phase=reason;record(reason)
    }
    private func closeSession(){
        let p=peripheral
        if let p,p.state != .disconnected {closingPeripheral=p}
        resetSession()
        if let p,p.state != .disconnected {central?.cancelPeripheralConnection(p)}
    }
    private func resetSession(){
        wantsScan=false;central?.stopScan();scanTimeout?.cancel();scanTimeout=nil
        found=[];candidates=[:]
        timeout?.cancel();timeout=nil;stopMonitor(reason:"Read-only connection closed",interrupted:true);generation=UUID()
        ready=false;busy=false;refreshAfterReads=false;current=nil;queue=[];writeAcknowledged=false;validatedResponse=nil;validatedResponseAt=nil;seq=0;stream.reset()
        peripheral=nil;write=nil;notify=nil
        model=nil;bootloader=nil;schema=nil;machineState=nil;errorState=nil;heaterRaw=nil;fanRaw=nil;inletRaw=nil;lastStatus=nil;liveStatus=nil;loaded=nil;lastProfileAt=nil
        for key in ["GATT connection","IKAWA service","GATT characteristics","Response subscription","Bootloader info","Machine type","Profile schema","Machine status","Error status","Read profile"] {steps.removeValue(forKey:key)}
    }
    func runDiagnostics(){start([.bootloader,.machineType,.support,.status,.error,.profile])}
    func info(){start([.bootloader,.machineType,.support])}
    func status(){start([.status,.error])}
    func readProfile(){start([.profile])}
    var canStartMonitoring:Bool {ready && !busy && loaded != nil && model?.hasSuffix(" Home")==true}
    func toggleMonitor(){
        if monitoring {stopMonitor(reason:"Stopped by user",interrupted:false);record("Monitoring stopped");return}
        guard canStartMonitoring,let loaded else {return}
        monitorSession=RoastMonitorSession(profileName:loaded.name,startedAt:Date())
        monitoring=true;monitorPaused=false;record("Read-only roast monitoring started; no roast start command");status()
        scheduleMonitorTimer()
    }
    private func scheduleMonitorTimer(){
        monitorTimer?.invalidate();monitorTimer=nil
        // start(_:) can fail synchronously if the link has gone away.
        guard monitoring,!monitorPaused else{return}
        let ticket=generation
        monitorTimer=Timer.scheduledTimer(withTimeInterval:2.0,repeats:true){[weak self] _ in
            guard let self,self.monitoring,self.generation==ticket,self.ready,!self.busy else{return}
            self.status()
        }
    }
    private func stopMonitor(reason:String,interrupted:Bool){
        monitorTimer?.invalidate();monitorTimer=nil;monitoring=false;monitorPaused=false
        if var capture=monitorSession,capture.active {
            capture.finish(reason,at:Date(),interrupted:interrupted);monitorSession=capture
        }
    }
    private func recordMonitorSample(_ sample:RoastStatusSample){
        guard monitoring,var capture=monitorSession else{return}
        capture.ingest(sample);monitorSession=capture
        if !capture.active {
            stopMonitor(reason:capture.endReason ?? "Monitoring ended",interrupted:capture.interrupted)
            record("Monitoring ended: "+(capture.endReason ?? ""))
        }
    }
    func markRoastEvent(_ kind:RoastMonitorSession.EventKind) {
        guard monitoring,!monitorPaused,ready,var capture=monitorSession,
              liveStatus?.id==capture.latest?.id,capture.mark(kind,at:Date()) else{return}
        monitorSession=capture
        record("Manual roast marker: "+kind.rawValue)
    }
    private func start(_ cmds:[ReadCommand]){
        guard ready,!busy else{return}
        guard peripheral?.state == .connected,write != nil,notify?.isNotifying == true else {
            failConnection("Read-only session unavailable — scan again");return
        }
        queue=cmds;busy=true;sendNext()
    }
    private func sendNext(){
        guard ready,let p=peripheral,p.state == .connected,let w=write,notify?.isNotifying == true else {failConnection("Read-only session unavailable — scan again");return}
        guard !queue.isEmpty else {
            busy=false;current=nil
            if refreshAfterReads && !monitorPaused {refreshAfterReads=false;start([.status,.error,.profile])}
            return
        }
        let cmd=queue.removeFirst()
        seq=(seq+1)&0x7fffffff;if seq==0 {seq=1}
        current=(cmd,seq);writeAcknowledged=false;validatedResponse=nil;validatedResponseAt=nil
        let frame=IKAWAWire.request(cmd,seq:seq)
        // Every allowable command has no mutation fields and fits in a single ATT write.
        let maxLen=min(20,p.maximumWriteValueLength(for:.withResponse))
        guard maxLen>0,frame.count<=maxLen else {finishFailure("Unexpected request length; nothing sent");return}
        setStep(cmd.label,"Waiting")
        let ticket=generation, expected=seq
        timeout?.cancel()
        let timer=DispatchWorkItem{[weak self] in
            guard let self,self.generation==ticket,self.current?.1==expected else{return}
            self.finishFailure("Timeout — no verified response")
        }
        timeout=timer;DispatchQueue.main.asyncAfter(deadline:.now()+5,execute:timer)
        p.writeValue(frame,for:w,type:.withResponse)
    }
    func peripheral(_ p:CBPeripheral,didWriteValueFor characteristic:CBCharacteristic,error:Error?){
        guard p===peripheral,characteristic.uuid==Self.tx else{return}
        if error != nil {finishFailure("GATT request failed");return}
        guard current != nil else{return}
        writeAcknowledged=true;completeIfReady()
    }
    func peripheral(_ p:CBPeripheral,didUpdateValueFor characteristic:CBCharacteristic,error:Error?){
        guard p===peripheral,characteristic.uuid==Self.rx,let data=characteristic.value,error==nil else{return}
        let callbackReceivedAt=Date()
        for result in stream.feed(data) {
            switch result {
            case .failure: record("Rejected malformed or CRC-invalid frame")
            case .success(let payload):
                guard let (cmd,n)=current else {record("Ignored unsolicited response");continue}
                do {
                    guard let packet=try IKAWAWire.response(payload,for:cmd,sequence:n) else {record("Ignored mismatched sequence");continue}
                    guard validatedResponse==nil else {record("Ignored duplicate response");continue}
                    validatedResponse=packet;validatedResponseAt=callbackReceivedAt;completeIfReady()
                } catch {finishFailure("Response could not be validated")}
            }
        }
    }
    private func completeIfReady(){
        guard writeAcknowledged,let packet=validatedResponse,let receivedAt=validatedResponseAt,let (cmd,_)=current else{return}
        do {try accept(cmd,packet:packet,receivedAt:receivedAt);timeout?.cancel();current=nil;validatedResponse=nil;validatedResponseAt=nil;writeAcknowledged=false;setStep(cmd.label,"Pass");sendNext()}
        catch {finishFailure("Response fields could not be validated")}
    }
    private func finishFailure(_ reason:String){
        // A timed-out or rejected request may still receive its late GATT ACK.
        // CoreBluetooth's ACK callback has no sequence, so never reuse the session
        // after an ambiguous failure. Clear all readings and require a fresh scan.
        let label=current?.0.label
        stopMonitor(reason:reason,interrupted:true)
        closeSession()
        if let label {setStep(label,reason)}
        phase=reason+" — disconnected; scan again";record(phase)
    }
    private func accept(_ cmd:ReadCommand,packet:IKAWAWire.Packet,receivedAt:Date)throws{
        func req(_ field:Int)throws->Int {guard let n=packet.number(field) else{throw WireError.missingField};return n}
        switch cmd {
        case .bootloader: bootloader=String(try req(1))
        case .machineType:
            let type=try req(1),variant=try req(2)
            model=(type>=0 && type<=4 ? "v"+String(type+1):"Type "+String(type))+(variant==3 ? " Home":" / variant "+String(variant))
        case .support: schema=try req(1)
        case .status:
            let sample=try RoastStatusSample.decode(packet,receivedAt:receivedAt)
            liveStatus=sample;machineState=sample.stateLabel
            heaterRaw=sample.heaterRaw;fanRaw=sample.fanRaw;inletRaw=sample.lowerTempTenths;lastStatus=sample.receivedAt
            recordMonitorSample(sample)
        case .error:
            let e=try req(1)
            errorState=[1:"None",2:"Board too hot",3:"Upper sensor too hot",4:"Upper sensor too cold",5:"Fan not spinning",6:"Motor failure",7:"Lower sensor too hot",8:"Lower sensor too cold"][e] ?? "Unknown ("+String(e)+")"
            if monitoring,e != 1 {
                stopMonitor(reason:"Machine error: "+(errorState ?? "Unknown"),interrupted:true)
            }
        case .profile: loaded=try LiveRoastProfile.decode(packet);lastProfileAt=receivedAt
        }
    }
    #if DEBUG
    // Offline test seam: no central manager, peripheral, timer, or transport is
    // created. Exercise the real failure cleanup on synthetic bookkeeping only.
    static func offlineRecoveryChecks()->[String:Bool]{
        let b=IKAWABluetooth()
        b.ready=true;b.busy=true;b.wantsScan=true;b.seq=8
        b.queue=[.error,.profile];b.current=(.status,8);b.writeAcknowledged=true
        b.validatedResponse=IKAWAWire.Packet();b.validatedResponseAt=Date();b.model="fixture";b.machineState="Idle";b.lastStatus=Date()
        let previous=b.generation
        b.finishFailure("Synthetic timeout")
        let failed=[
            "read failure invalidates generation":b.generation != previous,
            "read failure disables writes and reads":!b.ready && !b.busy && b.current == nil && b.queue.isEmpty,
            "ambiguous ACK and response cleared":!b.writeAcknowledged && b.validatedResponse == nil && b.validatedResponseAt == nil,
            "pending discovery cancelled":!b.wantsScan && b.found.isEmpty && b.candidates.isEmpty,
            "stale readings cleared":b.model == nil && b.machineState == nil && b.lastStatus == nil,
            "failure reason remains visible":b.phase.contains("Synthetic timeout") && b.phase.contains("scan again"),
            "no hardware or timers initialized":b.central == nil && b.peripheral == nil && b.monitorTimer == nil
        ]
        b.start([.status])
        var result=failed
        result["cannot issue read after failure"] = b.current == nil && b.queue.isEmpty && !b.busy
        b.wantsScan=true;b.disconnect()
        result["disconnect before adapter ready cancels scan"] = !b.wantsScan && b.phase == "Disconnected"
        b.wantsScan=true;b.suspend()
        result["background cancels pending scan"] = !b.wantsScan && b.phase.contains("background")
        b.ready=true;b.wantsScan=true;b.suspend()
        result["idle connected background retains readiness without starting monitoring"]=b.ready && b.monitorPaused && !b.monitoring && b.monitorTimer == nil
        b.resumeForeground()
        result["idle missing connection fails safely on foreground"]=(!b.ready && !b.monitorPaused && !b.monitoring && b.monitorTimer == nil)
        return result
    }

    static func offlineMonitoringChecks() throws -> [String:Bool] {
        let b=IKAWABluetooth()
        let start=Date(timeIntervalSince1970:1_800_000_000)
        let receipt=start.addingTimeInterval(2)
        b.monitorSession=RoastMonitorSession(profileName:"Synthetic recipe",startedAt:start)
        b.monitoring=true;b.ready=true
        // Neither timer nor Bluetooth manager is instantiated. Drive actual
        // production accept and failure cleanup with the verified packet shape.
        var packet=IKAWAWire.Packet()
        packet.numbers=[1:[123],3:[180],4:[3],5:[200],12:[1955],13:[9800]]
        try b.accept(.status,packet:packet,receivedAt:receipt)
        var result=[
            "production status path records exact receipt":b.monitorSession?.samples.first?.receivedAt==receipt,
            "actual normalized values":b.liveStatus?.elapsedSeconds==12.3 && b.liveStatus?.inletC==195.5 && b.liveStatus?.fanRPMMeasured==9800,
            "missing optional target not zero":b.liveStatus?.fanRPMTarget==nil
        ]
        b.finishFailure("Synthetic status timeout")
        result["failure interrupted log retained"]=b.monitorSession?.interrupted==true && b.monitorSession?.samples.count==1 && b.monitorSession?.endReason=="Synthetic status timeout"
        result["failure clears live display and stops polling"]=b.liveStatus==nil && !b.monitoring && b.monitorTimer==nil && !b.ready
        try b.accept(.status,packet:packet,receivedAt:receipt.addingTimeInterval(2))
        result["stopped log rejects later packet"]=b.monitorSession?.samples.count==1
        b.monitorSession=RoastMonitorSession(profileName:"Synthetic recipe",startedAt:start)
        b.monitoring=true
        try b.accept(.status,packet:packet,receivedAt:receipt)
        b.ready=true;b.wantsScan=true;b.suspend()
        result["background retains active log and marks background state"]=b.monitorSession?.samples.count==1 && b.monitorSession?.active==true && b.monitoring && b.monitorPaused && b.liveStatus==nil
        b.resumeForeground()
        result["lost background connection ends safely without deleting samples"]=b.monitorSession?.samples.count==1 && b.monitorSession?.interrupted==true && !b.monitoring && !b.monitorPaused
        b.monitorSession=RoastMonitorSession(profileName:"Synthetic recipe",startedAt:start)
        b.monitoring=true
        try b.accept(.status,packet:packet,receivedAt:receipt)
        var error=IKAWAWire.Packet();error.numbers=[1:[5]]
        try b.accept(.error,packet:error,receivedAt:receipt)
        result["machine error stops polling"]=b.monitorSession?.endReason=="Machine error: Fan not spinning" && !b.monitoring
        result["read-only seam no hardware"]=b.central==nil && b.peripheral==nil && b.monitorTimer==nil
        return result
    }
    #endif

}
