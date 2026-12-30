import SwiftUI
import UIKit
import Charts
import Combine
import UniformTypeIdentifiers

private let bg=IKAWAPalette.background
private let surface=IKAWAPalette.surface
private let inset=IKAWAPalette.inset
private let chrome=IKAWAPalette.chrome
private let line=IKAWAPalette.outline
private let amber=IKAWAPalette.accent
private let muted=IKAWAPalette.muted
private let mint=IKAWAPalette.secondary
private let ink=IKAWAPalette.ink
private let onAccent=IKAWAPalette.onAccent
private let chipFill=IKAWAPalette.chip

private let cardInk=IKAWAPalette.cardInk
private let cardMuted=IKAWAPalette.cardMuted
private let cardAmber=IKAWAPalette.cardAccent
private let cardMint=IKAWAPalette.cardSecondary
private let cardSurface=IKAWAPalette.cardSurface
private let cardInset=IKAWAPalette.cardInset
private let cardLine=IKAWAPalette.cardOutline

enum Section: String, CaseIterable {
    case lab = "RoR / Burner Lab", library = "Library", editor = "Point Editor", roaster = "Roaster"
    var icon: String {
        switch self {
        case .lab: "waveform.path.ecg"
        case .library: "books.vertical"
        case .editor: "chart.xyaxis.line"
        case .roaster: "antenna.radiowaves.left.and.right"
        }
    }
}
struct RoastProfile: Identifiable, Equatable {
    let id: String
    let name: String
    let category: String
    let grams: Int
    let duration: Double
    let temperature: Double
    let points: Int
    let note: String
    let temperatures: [(Double, Double)]
    let fan: [(Double, Double)]
    var provenance: String {
        if id == "live-capture" { return "Device capture · this session" }
        if id.hasPrefix("saved:") { return "Imported original profile" }
        return "Illustrative sample"
    }
    var batchLabel: String { grams > 0 ? "\(grams)g" : "Batch unknown" }
    var capacityNote: String {
        if id == "live-capture" { return "The protocol response does not establish 50g or 100g capacity." }
        if id.hasPrefix("saved:") { return grams == 0 ? "Original share format has no verified capacity." : "Batch label supplied by you; compatibility is not verified." }
        return "Sample batch label only; compatibility has not been verified."
    }
    var timeString: String {
        let s = Int(duration.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}
private let profiles: [RoastProfile] = [
    .init(id:"example-100",name:"Six-point editor example",category:"Illustrative sample",grams:100,duration:360,temperature:243,points:6,note:"Synthetic display-only example, not a validated recipe or device capture.",temperatures:[(0,55),(40,245),(90,235),(165,225),(285,252),(360,243)],fan:[(0,200),(160,205),(360,180)]),
    .init(id:"demo-washed",name:"Washed Light Espresso",category:"Stepped Burner",grams:50,duration:345,temperature:244,points:5,note:"Illustrative editor preview, not a machine-ready recipe.",temperatures:[(0,155),(90,193),(180,213),(290,238),(345,244)],fan:[(0,190),(345,190)]),
    .init(id:"demo-filter",name:"Natural Filter Light",category:"Natural Filter",grams:50,duration:299.9,temperature:240.1,points:5,note:"Illustrative library placeholder; demonstrates correct minute rollover.",temperatures:[(0,150),(40,190),(120,216),(240,234),(299.9,240.1)],fan:[(0,190),(299.9,190)]),
    .init(id:"demo-origin",name:"Origin Classics",category:"Origin Classics",grams:100,duration:390,temperature:248,points:5,note:"Illustrative preview. No upload or machine control.",temperatures:[(0,150),(70,193),(180,210),(300,240),(390,248)],fan:[(0,195),(390,195)])
]

@main struct IkawamodCompanionApp: App {
    var body: some Scene {
        WindowGroup {
            CompanionView()
                #if os(macOS)
                .frame(minWidth: 370, idealWidth: 430, minHeight: 650, idealHeight: 860)
                #endif
        }
        #if os(macOS)
        .defaultSize(width:430,height:860)
        #endif
    }
}

final class CompanionState: ObservableObject {
    @Published var selected: Section = .library
    @Published var search: String = ""
    @Published var batch: Int? = nil
    @Published var category: String = "All"
    @Published var active: RoastProfile = profiles[0]
    @Published var libraryTab: String = "Profile Catalog"
    @Published var mode: String = "RoR Segments"
    @Published var showTechnical: Bool = false
    @Published var showMenu: Bool = false
    @Published var selectedPoint: Int = 0
    @Published var expandedProfiles: Set<String> = []
}

struct CompanionView: View {
    @StateObject private var state = CompanionState()
    @StateObject private var ble = IKAWABluetooth(checkpointURL:IKAWABluetooth.appCheckpointURL())
    @StateObject private var archive=OfflineLibraryStore()
    @State private var showImportLink=false
    @State private var showTasting=false
    @State private var importBackup=false
    @State private var exportBackup=false
    @State private var backupDocument:LibraryBackupDocument?
    @State private var comparisonID:String?
    @State private var exportRoastLog=false
    @State private var roastLogDocument:RoastCSVDocument?
    @State private var roastLogMessage:String?
    @State private var confirmNewMonitor=false
    @State private var showLargeGraph=false
    @State private var showDraftEditor=false
    @State private var draftMessage:String?
    @AppStorage("ikawa.profileDrafts.v1") private var draftData=Data()
    private var originalDraft:ProfileTemperatureDraft? {
        let key=ProfileTemperatureDraft.sourceKey(name:active.name,identifier:active.id,temperatures:active.temperatures,fan:active.fan)
        return ProfileTemperatureDraft.make(sourceKey:key,temperatures:active.temperatures)
    }
    private var storedDrafts:[String:ProfileTemperatureDraft]? {
        draftData.isEmpty ? [:] : try? JSONDecoder().decode([String:ProfileTemperatureDraft].self,from:draftData)
    }
    private func savedDraft(for original:ProfileTemperatureDraft)->ProfileTemperatureDraft? {
        guard let d=storedDrafts?[original.sourceKey],d.sourceKey==original.sourceKey,d.duration==original.duration,d.isValid else{return nil}
        return d
    }
    private func saveDraft(_ d:ProfileTemperatureDraft,original:ProfileTemperatureDraft)->Bool {
        guard d.sourceKey==original.sourceKey,d.duration==original.duration,d.isValid,var all=storedDrafts,all.count<64 || all[d.sourceKey] != nil else{return false}
        all[d.sourceKey]=d
        guard let data=try? JSONEncoder().encode(all),data.count<256_000 else{return false}
        draftData=data;draftMessage="Draft saved locally; original recipe unchanged.";return true
    }
    private var catalog:[RoastProfile] {
        archive.archive.profiles.map { p in
            RoastProfile(id:"saved:"+p.id,name:p.name.trimmingCharacters(in:.whitespacesAndNewlines),category:"Imported originals",grams:p.userBatch ?? 0,duration:p.temperatures.last?.seconds ?? 0,temperature:p.temperatures.last?.value ?? 0,points:p.temperatures.count,note:"Original share link and payload retained exactly. Viewing only.",temperatures:p.temperatures.map{($0.seconds,$0.value)},fan:p.fan.map{($0.seconds,$0.value)})
        } + profiles
    }
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("ikawa.keepAwake.v1") private var keepAwake=true
    @AppStorage("ikawa.temperatureUnit.v1") private var storedTemperatureUnit="°F"
    @AppStorage("ikawa.appearance.v1") private var storedAppearance=CompanionAppearance.light.rawValue
    private var appearance:CompanionAppearance { CompanionAppearance(rawValue:storedAppearance) ?? .light }
    @FocusState private var profileSearchFocused:Bool
    private var selected: Section { get { state.selected } nonmutating set { state.selected = newValue } }
    private var search: String { get { state.search } nonmutating set { state.search = newValue } }
    private var batch: Int? { get { state.batch } nonmutating set { state.batch = newValue } }
    private var category: String { get { state.category } nonmutating set { state.category = newValue } }
    private var active: RoastProfile { get { state.active } nonmutating set { state.active = newValue } }
    private var libraryTab: String { get { state.libraryTab } nonmutating set { state.libraryTab = newValue } }
    private var mode: String { get { state.mode } nonmutating set { state.mode = newValue } }
    private var unit: String { get { storedTemperatureUnit == "°C" ? "°C" : "°F" } nonmutating set { storedTemperatureUnit = newValue == "°C" ? "°C" : "°F" } }
    private var showTechnical: Bool { get { state.showTechnical } nonmutating set { state.showTechnical = newValue } }
    private var showMenu: Bool { get { state.showMenu } nonmutating set { state.showMenu = newValue } }
    private var selectedPoint: Int { get { state.selectedPoint } nonmutating set { state.selectedPoint = newValue } }

    var filtered: [RoastProfile] {
        catalog.filter { p in
            (batch == nil || p.grams == batch) &&
            (category == "All" || p.category == category) &&
            (search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || [p.name,p.category,p.note,p.provenance,p.batchLabel].joined(separator:" ").localizedCaseInsensitiveContains(search.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }
    var body: some View {
        VStack(spacing:0) {
            header
            tabStrip
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    switch selected {
                    case .library: library
                    case .lab: lab
                    case .editor: editor
                    case .roaster: roaster
                    }
                }
                .padding(18)
                .frame(maxWidth:780)
                .frame(maxWidth:.infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of:ble.monitoring){_,value in
                if value && selected == .roaster {withAnimation(.easeInOut(duration:0.2)){proxy.scrollTo("proMonitorPanel",anchor:.top)}}
            }
            }
            Divider().overlay(line)
            HStack(spacing:7) {
                Circle().fill(amber).frame(width:7,height:7)
                Text("READ-ONLY BETA").font(.caption2.weight(.semibold)).tracking(1.1).foregroundStyle(amber)
                Text("• No roast control").font(.caption2.weight(.medium)).foregroundStyle(muted)
                Spacer()
            }.padding(.horizontal,18).padding(.vertical,12).background(chrome)
        }
        .foregroundStyle(ink)
        .background(bg.ignoresSafeArea())
        .tint(amber)
        .preferredColorScheme(appearance.scheme)
        .onAppear{ updateScreenAwake() }
        .onChange(of:scenePhase) { _,value in
            if value == .background { ble.suspend() }
            if value == .active { ble.resumeForeground() }
            updateScreenAwake()
        }
        .onChange(of:ble.monitoring){_,_ in updateScreenAwake()}
        .onChange(of:keepAwake){_,_ in updateScreenAwake()}
        .onDisappear{UIApplication.shared.isIdleTimerDisabled=false}
        .fullScreenCover(isPresented:$showLargeGraph) {expandedLiveGraph.onAppear{updateScreenAwake()}.onDisappear{updateScreenAwake()}}
        .sheet(isPresented:$showDraftEditor) {
            if let original=originalDraft {ProfileDraftEditor(original:original,initialDraft:savedDraft(for:original) ?? original,profileName:active.name,fahrenheit:unit=="°F",save:{saveDraft($0,original:original)}).preferredColorScheme(appearance.scheme)}
        }
        .sheet(isPresented:$showImportLink){ImportProfileSheet(library:archive).preferredColorScheme(appearance.scheme).tint(amber)}
        .sheet(isPresented:$showTasting){TastingEntrySheet(library:archive).preferredColorScheme(appearance.scheme).tint(amber)}
        .fileExporter(isPresented:$exportBackup,document:backupDocument,contentType:.json,defaultFilename:"IKAWA-Companion-Backup") {result in
            if case .failure(let error)=result {archive.message=error.localizedDescription}
            backupDocument=nil
        }
        .fileImporter(isPresented:$importBackup,allowedContentTypes:[.json]){result in
            do {
                let url=try result.get()
                let access=url.startAccessingSecurityScopedResource()
                defer {if access {url.stopAccessingSecurityScopedResource()}}
                let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                guard size<=8_388_608 else{throw OfflineLibraryError.tooLarge}
                try archive.importBackup(Data(contentsOf:url));archive.message="Backup imported; existing originals preserved."
            }catch{archive.message=error.localizedDescription}
        }
        .sheet(isPresented:$state.showMenu) {
            VStack(alignment:.leading,spacing:0) {
                HStack {
                    VStack(alignment:.leading,spacing:4) {
                        Text("Bluetooth Diagnostics").font(.title2.bold()).foregroundStyle(ink)
                        Text("DIRECT BLE  /  READ-ONLY").font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(amber)
                    }
                    Spacer()
                    Button { showMenu=false } label: { Image(systemName:"xmark.circle.fill").font(.title2).foregroundStyle(muted) }.buttonStyle(.plain).accessibilityLabel("Close diagnostics")
                }.padding(18).background(chrome)
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        panel {
                            Text("Appearance").font(.headline)
                            HStack(spacing:8) {
                                ForEach(CompanionAppearance.allCases,id:\.self){option in
                                    chip(option.rawValue,selected:appearance==option){storedAppearance=option.rawValue}
                                        .accessibilityIdentifier("appearance-"+option.rawValue)
                                        .accessibilityAddTraits(appearance==option ? .isSelected:[])
                                }
                            }
                            Text("Latte & Cocoa is the default. Choose dark or follow your system.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                        }
                        panel {
                            Text("Roast display").font(.headline)
                            Text("Temperature units").font(.subheadline.weight(.semibold))
                            HStack(spacing:8) {
                                chip("Fahrenheit (°F)",selected:unit == "°F") { unit="°F" }
                                    .accessibilityIdentifier("temperatureUnit-F").accessibilityAddTraits(unit == "°F" ? .isSelected:[])
                                chip("Celsius (°C)",selected:unit == "°C") { unit="°C" }
                                    .accessibilityIdentifier("temperatureUnit-C").accessibilityAddTraits(unit == "°C" ? .isSelected:[])
                            }
                            Text("Applies to live and saved graphs, recipe temperatures and inlet rate of rise. Raw CSV exports retain Celsius for data integrity.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                            awakeToggle
                        }
                        panel {
                            HStack { Text("Connection state").font(.headline); Spacer(); badge(ble.ready ? "Connected" : "Offline",icon:ble.ready ? "checkmark.circle" : "circle.slash",color:ble.ready ? cardMint : cardMuted) }
                            Text(ble.phase).font(.caption.weight(.semibold)).foregroundStyle(cardAmber)
                            Text("Connect to your roaster to run read-only diagnostics. Failed requests disconnect; scan again to retry. No heating or profile writes are available.").font(.subheadline.weight(.semibold)).foregroundStyle(cardMuted)
                            ForEach(["Bluetooth adapter","Device discovery","GATT connection","IKAWA service","GATT characteristics","Response subscription","Bootloader info","Machine type","Profile schema","Machine status","Error status","Read profile"],id:\.self) { stage in
                                HStack {
                                    Image(systemName:ble.steps[stage] == "Pass" ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ble.steps[stage] == "Pass" ? cardMint : cardMuted)
                                    Text(stage).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(ble.steps[stage] ?? "Not run").font(.caption.weight(.semibold)).foregroundStyle(ble.steps[stage] == "Pass" ? cardMint : cardMuted).multilineTextAlignment(.trailing)
                                }
                            }
                            primaryAction(ble.ready ? "Run Diagnostics" : "Find Roaster",icon:"waveform.path.ecg",enabled:!ble.busy) { if ble.ready {ble.runDiagnostics()} else {showMenu=false;selected = .roaster;ble.scan()} }
                        }
                        panel {
                            Text("Diagnostics log").font(.headline)
                            if ble.log.isEmpty {Text("No live diagnostic events yet.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)}
                            else {ForEach(Array(ble.log.suffix(25).enumerated()),id:\.offset) { _,entry in Text(entry).font(.caption.weight(.semibold).monospaced()).foregroundStyle(cardMuted)}}
                            Text("Machine identifiers are omitted.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                            if !ble.log.isEmpty { ShareLink(item:ble.log.joined(separator:"\n")) {Label("Share redacted diagnostic log",systemImage:"square.and.arrow.up").font(.caption.weight(.semibold)).foregroundStyle(cardAmber)} }
                        }
                    }.padding(18)
                }
            }.frame(minWidth:350,minHeight:550)
            .background(bg).foregroundStyle(ink).tint(amber).preferredColorScheme(appearance.scheme)
        }
    }

    var header: some View {
        HStack(alignment:.center,spacing:12) {
            Image(systemName:"cup.and.saucer.fill")
                .font(.system(size:21,weight:.semibold)).foregroundStyle(amber)
                .frame(width:42,height:42).background(IKAWAPalette.accentTonal,in:RoundedRectangle(cornerRadius:12))
            VStack(alignment:.leading,spacing:4) {
                Text("Ikawamod").font(.system(size:24,weight:.bold,design:.default))
                Text("HOME PRO SUITE  /  NATIVE BETA").font(.system(size:9,weight:.semibold)).tracking(1.0).foregroundStyle(muted)
            }
            Spacer()
            Button { showMenu = true } label: { Image(systemName:"gearshape").font(.title3).foregroundStyle(ink) }
            .buttonStyle(.plain).accessibilityLabel("Bluetooth Diagnostics")
        }.padding(18).background(chrome)
    }
    var tabStrip: some View {
        HStack(spacing:0) {
            ForEach(Section.allCases,id:\.self) { section in
                Button {
                    profileSearchFocused=false;selected=section
                } label: {
                    VStack(spacing:8) {
                        Image(systemName:section.icon).font(.system(size:17,weight:.semibold))
                        Text(section.rawValue).font(.system(size:10,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                        Rectangle().fill(selected == section ? amber : .clear).frame(height:2)
                    }.frame(maxWidth:.infinity).foregroundStyle(selected == section ? amber : muted)
                }.buttonStyle(.plain).accessibilityAddTraits(selected == section ? .isSelected : []).accessibilityIdentifier("section-" + section.rawValue)
            }
        }.padding(.horizontal,10).padding(.top,14).background(bg)
    }
    @ViewBuilder var library: some View {
        panel {
            Text("Local Profile Library").font(.title2.bold())
            Text(archive.archive.profiles.isEmpty ? "Browse four illustrative samples. Import your own original profiles to start your library." : "Your imported originals are kept locally. Samples remain explicitly marked. No recipe is sent to a roaster.").font(.subheadline.weight(.semibold)).foregroundStyle(cardMuted)
            HStack {
                badge("Local-first",icon:"internaldrive",color:cardMint)
                badge("\(archive.archive.profiles.count) imported originals",icon:"books.vertical",color:cardAmber)
            }
            primaryAction("Import original share link",icon:"link",enabled:!archive.blocked){showImportLink=true}
                .accessibilityIdentifier("importProfileLink")
            HStack {
                primaryAction("Backup JSON",icon:"arrow.down.to.line",enabled:!archive.blocked){
                    do{backupDocument=LibraryBackupDocument(data:try archive.backup());exportBackup=true}catch{archive.message=error.localizedDescription}
                }
                primaryAction("Import backup",icon:"arrow.up.to.line",enabled:!archive.blocked){importBackup=true}
            }
            if let message=archive.message {Text(message).font(.caption.weight(.semibold)).foregroundStyle(cardAmber)}
        }
        HStack(spacing:16) {
            ForEach(["Profile Catalog","Roast Logs"],id:\.self) { item in
                Button { libraryTab=item } label: {
                    VStack(spacing:9) {
                        Text(item + (item == "Profile Catalog" ? " (\(catalog.count))" : " (\(archive.archive.tasting.count))")).font(.subheadline.weight(.semibold))
                        Rectangle().fill(libraryTab == item ? amber : line).frame(height:2)
                    }.foregroundStyle(libraryTab == item ? amber : muted)
                }.buttonStyle(.plain)
            }
        }
        if libraryTab == "Roast Logs" {
            tastingHistory
        } else {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(muted)
                TextField("Search profile names or source",text:$state.search,prompt:Text("Search profile names or source").foregroundStyle(muted)).font(.body.weight(.medium)).textFieldStyle(.plain).focused($profileSearchFocused).submitLabel(.search).onSubmit{ profileSearchFocused=false }.accessibilityIdentifier("profileSearch")
                if !search.isEmpty { Button { search = "" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(muted).frame(minWidth:44,minHeight:44) }.buttonStyle(.plain).accessibilityLabel("Clear profile search") }
            }.padding(12).background(surface,in:RoundedRectangle(cornerRadius:10)).overlay(RoundedRectangle(cornerRadius:10).stroke(line))
            HStack(spacing:7) {
                chip("All batches",selected:batch == nil) { batch=nil }.accessibilityIdentifier("batchAll")
                chip("50g",selected:batch == 50) { batch=50 }.accessibilityIdentifier("batch50")
                chip("100g",selected:batch == 100) { batch=100 }.accessibilityIdentifier("batch100")
                Spacer()
            }
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:7) {
                    ForEach(["All","Imported originals","Illustrative sample","Stepped Burner","Natural Filter","Origin Classics"],id:\.self) { c in
                        chip(c,selected:category == c) { category=c }
                    }
                }
            }
            if filtered.isEmpty {
                panel { Text("No matching profiles").font(.headline); Text("Try another search or batch size.").font(.subheadline.weight(.semibold)).foregroundStyle(cardMuted); Button("Reset filters") { search="";batch=nil;category="All";profileSearchFocused=false }.buttonStyle(.plain).foregroundStyle(cardAmber).accessibilityIdentifier("resetProfileFilters") }
            }
            Text("\(filtered.count) of \(catalog.count) catalog entries").font(.caption.weight(.medium)).foregroundStyle(muted).accessibilityIdentifier("profileCount")
            VStack(spacing:8) {
                ForEach(filtered) { p in profileRow(p) }
            }
        }
    }
    func profileRow(_ p:RoastProfile)->some View {
        let expanded = state.expandedProfiles.contains(p.id)
        let actionName = expanded ? "collapse" : "expand"
        let label = [p.name,p.batchLabel,p.provenance,actionName].joined(separator:", ")
        return
                    VStack(alignment:.leading,spacing:0) {
                        Button {
                            withAnimation(.easeInOut(duration:0.2)) {
                                if expanded { state.expandedProfiles.remove(p.id) }
                                else { state.expandedProfiles.insert(p.id) }
                            }
                        } label: {
                            profileRowLabel(p,expanded:expanded)
                        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier("profile-" + p.id)
                        if expanded {
                            Divider().overlay(cardLine)
                            VStack(alignment:.leading,spacing:11) {
                                badge(p.category,icon:"folder",color:cardMuted)
                                Text("\(p.timeString)  •  \(temperatureLabel(p.temperature))  •  \(p.points) points").font(.subheadline.weight(.bold).monospacedDigit()).foregroundStyle(cardMuted)
                                Text(p.capacityNote).font(.caption.weight(.semibold)).foregroundStyle(cardAmber).fixedSize(horizontal:false,vertical:true)
                                Text(p.note).font(.caption.weight(.semibold)).foregroundStyle(cardMuted).fixedSize(horizontal:false,vertical:true)
                                if p.id.hasPrefix("saved:") { importedActions(p) }
                                chart(p, compact:true)
                                HStack {
                                    Button { active=p; selectedPoint=0; selected = .editor } label: { Label("Open",systemImage:"square.and.pencil").font(.subheadline.weight(.bold)).padding(.horizontal,18).padding(.vertical,10).foregroundStyle(onAccent).background(amber,in:RoundedRectangle(cornerRadius:8)) }.buttonStyle(.plain).accessibilityIdentifier("open-" + p.id)
                                    Spacer()
                                    Label("View only",systemImage:"lock.shield").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                                }
                            }.padding(12)
                        }
                    }.foregroundStyle(cardInk).tint(cardAmber).background(cardSurface,in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(cardLine))
    }
    @ViewBuilder func importedActions(_ p:RoastProfile)->some View {
        if let original=archive.archive.profiles.first(where:{"saved:"+$0.id==p.id}) {
            Menu("Batch label: "+p.batchLabel) {
                ForEach([0,50,100],id:\.self){g in
                    Button(g==0 ? "Unknown" : "\(g)g (my label)") {
                        do{try archive.label(original.id,g==0 ? nil : g)}catch{archive.message=error.localizedDescription}
                    }
                }
            }.foregroundStyle(cardAmber)
            ShareLink(item:original.originalURL){Label("Share original link",systemImage:"square.and.arrow.up").font(.caption.weight(.semibold)).foregroundStyle(cardAmber)}
            Text("Original preserved · \(original.originalBytes.count) bytes · \(original.cooling.count) cooldown points").font(.caption2.weight(.semibold)).foregroundStyle(cardMuted)
        }
    }
    @ViewBuilder var tastingHistory:some View {
        panel {
            Text("Roast & tasting records").font(.headline)
            Text("Manual notes only; no sensor readings are invented.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
            primaryAction("Add tasting record",icon:"plus",enabled:!archive.blocked){showTasting=true}.accessibilityIdentifier("addTastingRecord")
            if archive.archive.tasting.isEmpty {Text("No roast logs yet").font(.subheadline.weight(.semibold)).foregroundStyle(cardMuted)}
        }
        ForEach(archive.archive.tasting.sorted{$0.date>$1.date}) {record in
            panel {
                Text(record.coffee).font(.headline)
                Text(record.date.formatted(date:.abbreviated,time:.shortened)).font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                if let profile=record.profileName {Text("Recipe: "+profile).font(.caption.weight(.semibold)).foregroundStyle(cardAmber)}
                if let rating=record.rating {Text("Tasting: \(rating)/5").font(.subheadline.weight(.semibold))}
                if !record.notes.isEmpty{Text(record.notes).font(.subheadline.weight(.semibold)).fixedSize(horizontal:false,vertical:true)}
                badge("Manual record",icon:"pencil",color:cardMuted)
            }
        }
    }
    func profileRowLabel(_ p:RoastProfile,expanded:Bool)->some View {
        let sourceColor:Color = cardAmber
        return HStack(spacing:10) {
            Image(systemName:"cup.and.saucer").font(.system(size:15,weight:.semibold)).foregroundStyle(cardAmber)
                .frame(width:34,height:34).background(cardInset,in:RoundedRectangle(cornerRadius:8))
            VStack(alignment:.leading,spacing:4) {
                Text(p.name).font(.subheadline.weight(.bold)).foregroundStyle(cardInk)
                Text(p.category + "  ·  " + p.timeString).font(.caption.weight(.semibold)).foregroundStyle(cardMuted).lineLimit(1)
                Text(p.provenance).font(.caption2.weight(.semibold)).foregroundStyle(sourceColor)
            }
            Spacer(minLength:6)
            badge(p.batchLabel,icon:nil,color:cardAmber)
            Image(systemName:expanded ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundStyle(cardMuted)
        }.contentShape(Rectangle()).padding(12)
    }
    @ViewBuilder var editor: some View {
        panel {
            Text("Point Editor").font(.title2.bold())
            Text(active.name).font(.headline).foregroundStyle(cardAmber).accessibilityIdentifier("viewerProfileName")
            badge(active.provenance,icon:"lock.shield",color:cardAmber)
            Text(active.capacityNote).font(.caption.weight(.semibold)).foregroundStyle(cardMuted).fixedSize(horizontal:false,vertical:true)
            HStack {
                badge(active.batchLabel,icon:nil,color:cardAmber)
                badge(active.timeString,icon:"clock",color:cardMuted)
                badge("\(active.points) points",icon:"chart.xyaxis.line",color:cardMuted)
            }
            ReadOnlyProfileChart(primary:active,comparison:nil,fahrenheit:unit=="°F")
            Text("TEMPERATURE CURVE").font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(cardMuted)
            ForEach(Array(active.temperatures.enumerated()),id:\.offset) { index,pair in
                Button { selectedPoint=index } label: {
                    HStack {
                        Text(String(format:"%02d",index+1)).font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(cardAmber)
                        Text(String(format:"%.1f s",pair.0)).font(.subheadline.weight(.bold).monospacedDigit())
                        Spacer()
                        Text(temperatureLabel(pair.1)).font(.subheadline.weight(.bold).monospacedDigit())
                    }.padding(10).background(selectedPoint == index ? IKAWAPalette.cardSelected:cardInset,in:RoundedRectangle(cornerRadius:8))
                }.buttonStyle(.plain)
            }
            if let original=originalDraft,storedDrafts != nil {
                primaryAction(savedDraft(for:original)==nil ? "Edit temperature draft" : "Open saved temperature draft",icon:"square.and.pencil",enabled:true){draftMessage=nil;showDraftEditor=true}.accessibilityIdentifier("openTemperatureDraft")
                if savedDraft(for:original) != nil {badge("Local draft saved",icon:"checkmark.circle",color:cardMint)}
            } else {Text("Draft editing unavailable for this source curve or draft storage.").font(.caption).foregroundStyle(cardMuted)}
            if let draftMessage {Text(draftMessage).font(.caption).foregroundStyle(cardMint)}
            disabledAction("Send to Roaster",icon:"lock.fill")
            Text("Draft changes are local only. Original recipes and machine controls remain read-only.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
        }
    }
    @ViewBuilder var lab: some View {
        panel {
            Text("Precision Profile Lab").font(.title2.bold())
            Text("Compare recorded recipe setpoints. RoR, burner control and measured telemetry are not available.").font(.subheadline.weight(.semibold)).foregroundStyle(cardMuted)
            HStack {
                chip("°C",selected:unit == "°C") { unit="°C" }
                chip("°F",selected:unit == "°F") { unit="°F" }
                Spacer()
            }
            Picker("Compare profile",selection:$comparisonID){
                Text("No comparison").tag(String?.none)
                ForEach(catalog.filter{$0.id != active.id}){p in Text(p.name+" · "+p.provenance).tag(Optional(p.id))}
            }.accessibilityIdentifier("compareProfilePicker")
            ReadOnlyProfileChart(primary:active,comparison:catalog.first(where:{$0.id==comparisonID && $0.id != active.id}),fahrenheit:unit=="°F")
            HStack {
                badge(active.timeString,icon:"clock",color:cardAmber)
                badge(temperatureLabel(active.temperature),icon:"thermometer",color:cardAmber)
            }
            Text("VIEW ONLY • RECIPE SETPOINTS").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
            Button { selected = .editor } label: { Label("Open in Editor",systemImage:"square.and.pencil").font(.subheadline.weight(.semibold)).foregroundStyle(onAccent).padding(12).frame(maxWidth:.infinity).background(amber,in:RoundedRectangle(cornerRadius:9)) }.buttonStyle(.plain)
        }
        panel {
            Text("Decoupled Fan Control").font(.headline)
            Text("Independent airflow and thermal controls").foregroundStyle(cardMuted).font(.subheadline.weight(.semibold))
            badge("Disabled in preview",icon:"lock",color:cardMuted)
        }
        panel {
            Text("Virtual Bean & Batch Scaler").font(.headline)
            Text("50g and 100g model-specific validation would be required before enabling any compensation.").font(.subheadline.weight(.semibold)).foregroundStyle(cardMuted)
        }
    }
    private func updateScreenAwake(){
        UIApplication.shared.isIdleTimerDisabled = keepAwake && ble.monitoring && scenePhase == .active
    }
    private var awakeToggle:some View {
        VStack(alignment:.leading,spacing:6){
            Toggle("Keep Screen Awake",isOn:$keepAwake)
                .font(.subheadline.weight(.semibold)).tint(cardMint)
                .accessibilityIdentifier("keepScreenAwake")
            Text("Prevents automatic sleep during foreground monitoring. iOS may pause readings when you switch apps or lock the phone.").font(.caption).foregroundStyle(cardMuted)
        }
    }
    @ViewBuilder var roaster: some View {
        if ble.monitorSession != nil {roastMonitorPanel.id("proMonitorPanel")}
        panel {
            HStack {
                Text("Direct Bluetooth").font(.title2.bold())
                Spacer()
                badge(ble.ready ? "Connected" : "Offline",icon:ble.ready ? "checkmark.circle" : "circle.slash",color:ble.ready ? cardMint : cardMuted)
            }
            Text(ble.phase).font(.subheadline.weight(.semibold)).foregroundStyle(ble.ready ? cardMint : cardAmber)
            if !ble.ready {
                Text("Disconnect other IKAWA controllers first. Keep the roaster idle.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                primaryAction("Find Roaster",icon:"antenna.radiowaves.left.and.right",enabled:!ble.busy && ble.phase != "Scanning for IKAWA") {ble.scan()}
                ForEach(ble.found) { device in
                    primaryAction(device.label + " · " + String(device.rssi) + " dBm",icon:"antenna.radiowaves.left.and.right",enabled:!ble.busy){ble.connect(device.id)}
                }
                if ble.busy {primaryAction("Cancel",icon:"xmark",enabled:true){ble.disconnect()}}
            } else {
                HStack {primaryAction("Disconnect",icon:"xmark",enabled:true){ble.disconnect()};primaryAction("Info",icon:"info.circle",enabled:!ble.busy){ble.info()}}
                HStack {primaryAction("Read Profile",icon:"book",enabled:!ble.busy){ble.readProfile()};primaryAction("Status",icon:"arrow.clockwise",enabled:!ble.busy){ble.status()}}
                primaryAction(ble.monitoring ? "Stop Monitoring" : "Start Monitoring",icon:"waveform.path.ecg",enabled:ble.monitoring || ble.canStartMonitoring){
                    if !ble.monitoring, let previous=ble.monitorSession,!previous.samples.isEmpty {confirmNewMonitor=true}
                    else {ble.toggleMonitor()}
                }
                .alert("Start a new monitoring log?",isPresented:$confirmNewMonitor) {
                    Button("Cancel",role:.cancel){}
                    Button("Start new log"){ble.toggleMonitor()}
                } message:{Text("Export the previous log first if you want to keep it. This starts read-only polling, not a roast.")}
                Text("Monitoring does not start or control a roast. Verify the loaded recipe, remain with the roaster, and use the physical Go button only when ready.").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                if !ble.monitoring && ble.loaded==nil {
                    Text("Read the loaded recipe before monitoring.").font(.caption).foregroundStyle(cardMuted)
                }
            }
        }
        panel {awakeToggle}
        if ble.monitorSession == nil {roastMonitorPanel.id("proMonitorPanel")}
        if ble.ready {
            panel {
                HStack { Text("Latest Machine Read").font(.headline); Spacer(); badge("Read-only",icon:"checkmark.shield",color:cardMint) }
                HStack {metric("MODEL",ble.model ?? "—");metric("BOOTLOADER",ble.bootloader ?? "—")}
                HStack {metric("STATUS",ble.machineState ?? "—");metric("ERROR",ble.errorState ?? "—")}
                HStack {metric("HEATER RAW",ble.heaterRaw.map(String.init) ?? "—");metric("FAN RAW",ble.fanRaw.map(String.init) ?? "—")}
                if let ts=ble.lastStatus {Text("Last status: "+ts.formatted(date:.omitted,time:.standard)).font(.caption.weight(.semibold)).foregroundStyle(cardMuted)}
                if let loaded=ble.loaded {
                    Divider().overlay(cardLine)
                    Text("ROASTER LOADED PROFILE").font(.caption2.weight(.semibold)).tracking(1.1).foregroundStyle(cardMuted)
                    Text(loaded.name).font(.headline)
                    Text(String(loaded.temperatures.count)+" temperature points  •  "+String(loaded.fan.count)+" fan points").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                    let captured=RoastProfile(id:"live-capture",name:loaded.name,category:"Live read-only capture",grams:0,duration:loaded.temperatures.last?.0 ?? 0,temperature:loaded.temperatures.last?.1 ?? 0,points:loaded.temperatures.count,note:"Read from the connected roaster; capacity is unverified. No write operation available.",temperatures:loaded.temperatures,fan:loaded.fan)
                    chart(captured,compact:true)
                    Button {active=captured;selectedPoint=0;selected = .editor} label:{Label("Use in Editor",systemImage:"chart.xyaxis.line").font(.subheadline.weight(.semibold)).foregroundStyle(cardAmber)}.buttonStyle(.plain)
                }
                Button {showMenu=true} label:{Label("Bluetooth Diagnostics",systemImage:"gearshape").font(.subheadline.weight(.semibold)).foregroundStyle(cardAmber)}.buttonStyle(.plain)
            }
        }

    }
    private var roastMonitorPanel:some View {
        panel {
            HStack {
                Text("Roast Command Center").font(.title2.bold())
                Spacer()
                badge(ble.monitoring ? "Read-only" : "Not live",icon:"waveform.path.ecg",color:ble.monitoring ? cardMint : cardMuted)
            }
            if let session=ble.monitorSession {
                Text("Loaded recipe at start: "+session.profileName).font(.subheadline.weight(.semibold))
                if let reason=session.endReason {
                    Text((session.interrupted ? "Interrupted: " : "Ended: ")+reason)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(cardAmber)
                } else {
                    Text(ble.monitorPaused ? "Background monitoring limited by iOS; log retained" : session.roastEnded ? "Roast ended; monitoring machine status" : "Polling status — no roast control").font(.subheadline.weight(.semibold)).foregroundStyle(cardMint)
                }
                TimelineView(.periodic(from:.now,by:1)) { context in
                    if let sample=session.latest {
                        let fresh=ble.ready && ble.monitoring && !ble.monitorPaused && ble.liveStatus?.id == sample.id && context.date.timeIntervalSince(sample.receivedAt) <= 6
                        VStack(alignment:.leading,spacing:8) {
                            Text(fresh ? "LIVE MACHINE-REPORTED STATUS" : "LAST RECORDED STATUS · NOT LIVE")
                                .font(.caption2.weight(.bold)).foregroundStyle(fresh ? cardMint : cardAmber)
                            HStack(alignment:.center) {
                                VStack(alignment:.leading,spacing:2) {
                                    Text("MACHINE TIME").font(.caption.weight(.bold)).foregroundStyle(cardMuted)
                                    Text(roastClock(sample.elapsedSeconds)).font(.system(size:42,weight:.bold,design:.monospaced)).foregroundStyle(cardInk)
                                }
                                Spacer()
                                badge(sample.stateLabel,icon:"waveform.path.ecg",color:cardMint)
                            }.padding(12).background(cardInset,in:RoundedRectangle(cornerRadius:14))
                            HStack {metric("MEASURED INLET",temperatureLabel(sample.inletC));metric("REPORTED TARGET",temperatureLabel(sample.setpointC))}
                            if !session.points(.inlet).isEmpty {
                                temperatureGraphHeader
                                temperatureGraphLegend(session)
                                temperatureMonitorChart(session,height:285)
                                if session.points(.setpoint).isEmpty {Text("Machine target not reported; only measured inlet is plotted.").font(.caption).foregroundStyle(cardMuted)}
                            }
                            HStack {metric("FAN RPM",sample.fanRPMMeasured.map(String.init) ?? "Unavailable");metric("INLET RoR",rorLabel(sample.stateCode==3 && session.inletRoR().last?.id==sample.id ? session.inletRoR().last?.value : nil))}
                            if let development=session.development {
                                HStack {metric("DEVELOPMENT",roastClock(development.seconds));metric("DTR",String(format:"%.1f%%",development.ratio))}
                                Text("Based on last received roasting sample.").font(.caption2).foregroundStyle(cardMuted)
                            }
                            if fresh && sample.stateCode==3 {
                                Text("MANUAL ROAST EVENTS").font(.caption.weight(.bold)).foregroundStyle(cardMuted)
                                HStack(spacing:6) {
                                    ForEach(RoastMonitorSession.EventKind.allCases,id:\.self){kind in
                                        let marked=session.events.contains{$0.kind==kind}
                                        Button {ble.markRoastEvent(kind)} label:{
                                            VStack(spacing:4) {
                                                Image(systemName:marked ? "checkmark.circle.fill" : "flag")
                                                Text(kind.rawValue).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                                            }.frame(maxWidth:.infinity).padding(9).foregroundStyle(marked ? cardMint : cardAmber)
                                                .background(cardInset,in:RoundedRectangle(cornerRadius:10))
                                        }.buttonStyle(.plain).disabled(marked || (kind == .secondCrack && !session.events.contains{$0.kind == .firstCrack}) || (kind == .colorChange && session.events.contains{$0.kind == .firstCrack}))
                                    }
                                }
                                Text("Markers record your observation; they do not change the roast.").font(.caption).foregroundStyle(cardMuted)
                            }
                            if !session.events.isEmpty {
                                ForEach(session.events){event in
                                    Label(event.kind.rawValue+" · "+roastClock(event.elapsedSeconds),systemImage:"flag.fill")
                                        .font(.caption.weight(.semibold)).foregroundStyle(cardAmber)
                                }
                            }
                            Text("Phone received: "+sample.receivedAt.formatted(date:.abbreviated,time:.standard))
                                .font(.caption).foregroundStyle(cardMuted)
                            if !fresh && ble.monitoring {Text("No recent verified response. Do not rely on this display; supervise the physical roaster.").font(.caption.weight(.semibold)).foregroundStyle(cardAmber)}
                        }
                    } else {
                        Text("Waiting for the first verified status response…").font(.subheadline).foregroundStyle(cardMuted)
                    }
                }
                if ble.monitoring {
                    Button {ble.toggleMonitor()} label:{Label("Stop logging (roast continues)",systemImage:"stop.circle").font(.caption.weight(.semibold)).foregroundStyle(cardAmber)}.buttonStyle(.plain)
                }
                if session.joinedRoast {Text("Monitoring joined an existing roast; earlier readings are not recorded.").font(.caption).foregroundStyle(cardMuted)}
                let temperature=session.points(.inlet)
                let rpm=session.points(.measuredRPM)
                let fan=session.points(.fanRaw)
                if !temperature.isEmpty {
                    if !session.inletRoR().isEmpty {
                        HStack{Text("Inlet rate of rise").font(.headline);Spacer();Text(unit+"/min").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)}
                        monitorChart(session.inletRoR(),color:cardAmber,yLabel:unit+"/min",temperature:false,rate:true)
                        Text("10–20 second measured-air rate; not bean RoR.").font(.caption).foregroundStyle(cardMuted)
                    }
                }
                if !rpm.isEmpty {
                    Text("Measured fan RPM").font(.headline)
                    monitorChart(rpm,color:cardMint,yLabel:"RPM",temperature:false)
                } else if !fan.isEmpty {
                    Text("Reported fan raw value · not measured RPM").font(.headline)
                    monitorChart(fan,color:cardMint,yLabel:"raw",temperature:false)
                }
                if temperature.isEmpty && fan.isEmpty {Text("Curves appear only after a verified Roasting status.").font(.caption).foregroundStyle(cardMuted)}
                DisclosureGroup("Raw machine diagnostics") {
                    if let sample=session.latest {HStack {metric("FAN RAW",String(sample.fanRaw));metric("HEATER RAW",String(sample.heaterRaw))}}
                }.tint(cardAmber)
                Text("\(session.samples.count) status samples · phone receipt timestamps retained. Curves connect received roasting samples only; missing values and polling gaps are not filled. Lower/inlet is not direct bean temperature.").font(.caption).foregroundStyle(cardMuted)
                Button {
                    roastLogDocument=RoastCSVDocument(data:Data(session.csv.utf8));exportRoastLog=true
                } label:{Label("Export monitoring CSV",systemImage:"square.and.arrow.up").font(.subheadline.weight(.semibold)).foregroundStyle(cardAmber)}
                    .buttonStyle(.plain).disabled(session.samples.isEmpty)
                if let message=roastLogMessage {Text(message).font(.caption).foregroundStyle(cardMuted)}
                if let warning=ble.logSaveError {Text(warning).font(.caption.weight(.semibold)).foregroundStyle(cardAmber)}
                Text("Latest log is saved locally. Export to Files before starting another log. Background gaps are not filled.").font(.caption).foregroundStyle(cardMuted)
            } else {
                Text("Connect, read the loaded recipe, and choose Start Monitoring. No live samples or roast curves are displayed until verified status responses arrive.").font(.subheadline).foregroundStyle(cardMuted)
            }
        }.fileExporter(isPresented:$exportRoastLog,document:roastLogDocument,contentType:.commaSeparatedText,defaultFilename:"IKAWA-Monitoring-Log") {result in
            switch result {
            case .success: roastLogMessage="Monitoring log exported."
            case .failure(let error): roastLogMessage=error.localizedDescription
            }
            roastLogDocument=nil
        }
    }
    private func temperatureLabel(_ c:Double?)->String {
        guard let c else{return "Unavailable"}
        return String(format:"%.1f %@",displayTemperature(c),unit)
    }
    private func roastClock(_ seconds:Double)->String {
        let count=max(0,Int(seconds))
        return String(format:"%02d:%02d",count/60,count%60)
    }
    private func rorLabel(_ c:Double?)->String {
        guard let c else{return "—"}
        return String(format:"%+.1f %@/min",displayRate(c),unit)
    }
    private func displayTemperature(_ c:Double)->Double {unit=="°F" ? c*9/5+32:c}
    private func displayRate(_ c:Double)->Double {unit=="°F" ? c*9/5:c}
    private var temperatureGraphHeader:some View {
        HStack {
            VStack(alignment:.leading,spacing:2) {
                Text("Temperature profile").font(.headline)
                Text("Inlet air · "+unit).font(.caption).foregroundStyle(cardMuted)
            }
            Spacer()
            Button {showLargeGraph=true} label:{
                Label("Expand",systemImage:"arrow.up.left.and.arrow.down.right").font(.subheadline.weight(.semibold)).foregroundStyle(cardAmber)
            }.buttonStyle(.plain).accessibilityIdentifier("expandLiveGraph")
        }
    }
    private func temperatureGraphLegend(_ session:RoastMonitorSession)->some View {
        HStack(spacing:12) {
            Label("Measured inlet",systemImage:"circle.fill").foregroundStyle(cardAmber)
            if !session.points(.setpoint).isEmpty {
                Label("Machine target",systemImage:"line.diagonal").foregroundStyle(cardInk)
            }
        }.font(.caption.weight(.semibold))
    }
    private var expandedLiveGraph:some View {
        GeometryReader {geo in
            TimelineView(.periodic(from:.now,by:1)) {context in
                VStack(alignment:.leading,spacing:12) {
                    HStack {
                        VStack(alignment:.leading,spacing:3) {
                            Text("Roast graph").font(.title.bold()).foregroundStyle(cardInk)
                            Text("Measured inlet & reported target · "+unit).font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                        }
                        Spacer()
                        Button {showLargeGraph=false} label:{Image(systemName:"xmark.circle.fill").font(.title).foregroundStyle(cardInk)}
                            .buttonStyle(.plain).accessibilityLabel("Close expanded graph")
                    }
                    if let session=ble.monitorSession,let sample=session.latest {
                        let fresh=ble.ready && ble.monitoring && !ble.monitorPaused && ble.liveStatus?.id == sample.id && context.date.timeIntervalSince(sample.receivedAt)<=6
                        HStack {
                            Text(roastClock(sample.elapsedSeconds)).font(.system(.largeTitle,design:.monospaced).bold()).foregroundStyle(cardInk)
                            Spacer()
                            badge(fresh ? "Live · "+sample.stateLabel : "Recorded · not live",icon:"waveform.path.ecg",color:fresh ? cardMint : cardAmber)
                        }
                        temperatureGraphLegend(session)
                        temperatureMonitorChart(session,height:max(150,geo.size.height-260))
                        HStack {
                            metric("INLET",temperatureLabel(sample.inletC))
                            metric("TARGET",temperatureLabel(sample.setpointC))
                        }
                        Text("Read-only · Inlet air, not bean temperature").font(.caption.weight(.semibold)).foregroundStyle(cardMuted)
                        if !fresh && ble.monitoring {Text("No recent verified reading; supervise the roaster.").font(.caption.weight(.semibold)).foregroundStyle(cardAmber)}
                    } else {
                        Text("No captured readings yet.").foregroundStyle(cardMuted)
                    }
                    Spacer(minLength:0)
                }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            }
        }.background(cardSurface.ignoresSafeArea()).preferredColorScheme(appearance.scheme)
    }
    private func temperatureMonitorChart(_ session:RoastMonitorSession,height:CGFloat=232)->some View {
        Chart {
            ForEach(session.points(.inlet)){point in
                LineMark(x:.value("Time",point.elapsed),y:.value(unit,displayTemperature(point.value)),series:.value("Measured segment","M"+String(point.segment)))
                    .foregroundStyle(cardAmber).lineStyle(StrokeStyle(lineWidth:2.8)).interpolationMethod(.linear)
                PointMark(x:.value("Time",point.elapsed),y:.value(unit,displayTemperature(point.value))).foregroundStyle(cardAmber).symbolSize(8)
            }
            ForEach(session.points(.setpoint)){point in
                LineMark(x:.value("Time",point.elapsed),y:.value(unit,displayTemperature(point.value)),series:.value("Target segment","T"+String(point.segment)))
                    .foregroundStyle(cardInk).lineStyle(StrokeStyle(lineWidth:1.8,dash:[5,4])).interpolationMethod(.linear)
            }
            ForEach(session.events){event in
                RuleMark(x:.value("Time",event.elapsedSeconds))
                    .foregroundStyle(cardMint).lineStyle(StrokeStyle(lineWidth:1,dash:[3,3]))
                    .annotation(position:.top,alignment:.leading){Text(event.kind == .firstCrack ? "FC" : event.kind == .secondCrack ? "SC" : "CC").font(.caption2.bold()).foregroundStyle(cardMint)}
            }
            if let last=session.points(.inlet).last {
                PointMark(x:.value("Time",last.elapsed),y:.value(unit,displayTemperature(last.value))).foregroundStyle(cardAmber).symbolSize(42)
            }
        }
        .chartXAxis {AxisMarks(values:.automatic(desiredCount:5)){value in
            AxisGridLine().foregroundStyle(cardLine.opacity(0.32))
            AxisValueLabel {if let secs=value.as(Double.self){Text(roastClock(secs)).foregroundStyle(cardInk)}}
        }}
        .chartYAxis {AxisMarks(values:.automatic(desiredCount:4)){AxisGridLine().foregroundStyle(cardLine.opacity(0.32));AxisValueLabel().foregroundStyle(cardInk)}}
        .frame(height:height)
        .padding(12).background(cardInset,in:RoundedRectangle(cornerRadius:12))
        .accessibilityLabel("Measured inlet and reported machine target temperature")
    }
    private func monitorChart(_ points:[RoastMonitorSession.ChartPoint],color:Color,yLabel:String,temperature:Bool,rate:Bool=false)->some View {
        Chart(points) {point in
            let y=temperature ? displayTemperature(point.value) : rate ? displayRate(point.value):point.value
            LineMark(x:.value("Machine seconds",point.elapsed),y:.value(yLabel,y),series:.value("Received segment",point.segment))
                .foregroundStyle(color)
                .interpolationMethod(.linear)
            PointMark(x:.value("Machine seconds",point.elapsed),y:.value(yLabel,y))
                .foregroundStyle(color).symbolSize(16)
        }
        .chartXAxis {AxisMarks(values:.automatic(desiredCount:4)){value in
            AxisGridLine().foregroundStyle(cardLine.opacity(0.32))
            AxisValueLabel {if let secs=value.as(Double.self){Text(roastClock(secs)).foregroundStyle(cardInk)}}
        }}
        .chartYAxis {AxisMarks(values:.automatic(desiredCount:4)){AxisGridLine().foregroundStyle(cardLine.opacity(0.32));AxisValueLabel().foregroundStyle(cardInk)}}
        .frame(height:155)
        .padding(10).background(cardInset,in:RoundedRectangle(cornerRadius:12))
        .accessibilityLabel("Received monitoring samples, \(yLabel)")
    }
    func panel<Content:View>(@ViewBuilder _ content: ()->Content) -> some View {
        VStack(alignment:.leading,spacing:12,content:content)
            .padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .foregroundStyle(cardInk).tint(cardAmber)
            .background(cardSurface,in:RoundedRectangle(cornerRadius:14))
            .overlay(RoundedRectangle(cornerRadius:14).stroke(cardLine,lineWidth:1))
    }
    func chip(_ title:String,selected:Bool,action:@escaping()->Void)->some View {
        Button(action:action) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(selected ? onAccent : ink)
                .padding(.horizontal,10).padding(.vertical,8)
                .background(selected ? amber : chipFill,in:Capsule())
        }.buttonStyle(.plain)
    }
    func badge(_ title:String,icon:String?,color:Color)->some View {
        HStack(spacing:5) {
            if let icon { Image(systemName:icon).font(.system(size:10,weight:.semibold)) }
            Text(title).font(.caption2.weight(.semibold)).lineLimit(1)
        }.padding(.horizontal,8).padding(.vertical,6).foregroundStyle(color).background(cardInset,in:Capsule())
    }
    func primaryAction(_ title:String,icon:String,enabled:Bool,action:@escaping()->Void)->some View {
        Button(action:action) {
            Label(title,systemImage:icon).font(.caption.weight(.semibold)).padding(.vertical,11)
                .frame(maxWidth:.infinity).foregroundStyle(enabled ? cardAmber:cardMuted)
                .background(cardInset,in:RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).stroke(cardLine))
        }.buttonStyle(.plain).disabled(!enabled)
    }
    func disabledAction(_ title:String,icon:String)->some View {
        Label(title,systemImage:icon).font(.caption.weight(.semibold))
            .foregroundStyle(cardMuted).padding(.vertical,11)
            .frame(maxWidth:.infinity).background(cardInset,in:RoundedRectangle(cornerRadius:8))
            .overlay(RoundedRectangle(cornerRadius:8).stroke(cardLine))
            .accessibilityHint("Unavailable in design preview")
    }
    func metric(_ title:String,_ value:String)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(cardMuted)
            Text(value).font(.title3.monospacedDigit().weight(.semibold)).foregroundStyle(cardInk)
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(cardInset,in:RoundedRectangle(cornerRadius:9))
    }
    func chart(_ profile:RoastProfile,compact:Bool)->some View {
        VStack(alignment:.leading,spacing:6) {
            Canvas { ctx,size in
                let plotMargin:CGFloat = 10
                let w = size.width - plotMargin*2
                let h = size.height - plotMargin*2
                func point(_ t:Double,_ v:Double, scale:Double)->CGPoint {
                    CGPoint(x:plotMargin + CGFloat(t/max(profile.duration,1))*w,y:plotMargin + (1-CGFloat(v/scale))*h)
                }
                for step in 0...4 {
                    let y = plotMargin + h*CGFloat(step)/4
                    var grid=Path(); grid.move(to:CGPoint(x:plotMargin,y:y));grid.addLine(to:CGPoint(x:size.width-plotMargin,y:y))
                    ctx.stroke(grid,with:.color(cardLine),lineWidth:0.8)
                }
                var tp=Path()
                for (i,p) in profile.temperatures.enumerated() {
                    let pt=point(p.0,p.1,scale:300)
                    if i==0 { tp.move(to:pt) } else { tp.addLine(to:pt) }
                }
                ctx.stroke(tp,with:.color(IKAWAPalette.cardChartTemperature),style:StrokeStyle(lineWidth:compact ? 2 : 2.6,lineCap:.round,lineJoin:.round))
                var fp=Path()
                for (i,p) in profile.fan.enumerated() {
                    let pt=point(p.0,p.1,scale:255)
                    if i==0 { fp.move(to:pt) } else { fp.addLine(to:pt) }
                }
                ctx.stroke(fp,with:.color(IKAWAPalette.cardChartAirflow),style:StrokeStyle(lineWidth:1.7,dash:[5,4]))
                if !compact {
                    for (i,p) in profile.temperatures.enumerated() {
                        let pt=point(p.0,p.1,scale:300)
                        let r:CGFloat=i == selectedPoint ? 5:3
                        ctx.fill(Path(ellipseIn:CGRect(x:pt.x-r,y:pt.y-r,width:2*r,height:2*r)),with:.color(IKAWAPalette.cardChartTemperature))
                    }
                }
            }.frame(height:compact ? 64:170)
            HStack {
                Text("0:00")
                Spacer()
                Text("INLET TEMP").foregroundStyle(IKAWAPalette.cardChartTemperature)
                Text("· FAN RAW").foregroundStyle(IKAWAPalette.cardChartAirflow)
                Spacer()
                Text(profile.timeString)
            }.font(.system(size:9,weight:.semibold,design:.monospaced)).foregroundStyle(cardMuted)
        }.padding(9).background(cardInset,in:RoundedRectangle(cornerRadius:9)).accessibilityLabel("Profile curve preview, duration \(profile.timeString)")
    }
}


private struct RoastCSVDocument:FileDocument {
    static var readableContentTypes:[UTType] { [.commaSeparatedText] }
    let data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let bytes=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)}
        data=bytes
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
