import SwiftUI
import UniformTypeIdentifiers

final class OfflineLibraryStore:ObservableObject {
    @Published private(set) var archive=CompanionArchive.empty
    @Published private(set) var blocked=false
    @Published var message:String?
    private let file:OfflineArchiveFile
    init() {
        let directory=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first!
        var filename="library-v1.json"
        #if targetEnvironment(simulator)
        if let token=ProcessInfo.processInfo.environment["IKAWA_UI_TEST_ARCHIVE"],let id=UUID(uuidString:token) {filename="ui-test-"+id.uuidString+".json"}
        #endif
        file=OfflineArchiveFile(url:directory.appendingPathComponent("IKAWAModCompanion/"+filename))
        do {archive=try file.load()} catch {blocked=true;message="Local library could not be decoded. It has not been overwritten."}
    }
    private func update(_ action:(inout CompanionArchive)throws->Void)throws {
        guard !blocked else {throw OfflineLibraryError.unavailable}
        var candidate=archive
        try action(&candidate);try file.save(candidate);archive=candidate
    }
    func importLink(_ url:String)throws {
        let profile=try ImportedProfile.decodeLink(url)
        try update {try $0.append(profile)}
    }
    func label(_ id:String,_ batch:Int?)throws {
        try update {value in
            guard let index=value.profiles.firstIndex(where:{$0.id==id}) else{throw OfflineLibraryError.invalidArchive}
            value.profiles[index].userBatch=batch
        }
    }
    func saveTasting(_ record:TastingRecord)throws {try update { $0.tasting.append(record) }}
    func importBackup(_ data:Data)throws {
        let verified=try CompanionArchive.decoded(data)
        try update{try $0.merge(verified)}
    }
    func backup()throws->Data {guard !blocked else {throw OfflineLibraryError.unavailable};return try archive.encoded()}
}
struct LibraryBackupDocument:FileDocument {
    static var readableContentTypes:[UTType] { [.json] }
    var data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let data=configuration.file.regularFileContents else{throw OfflineLibraryError.invalidArchive}
        self.data=data
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
struct ImportProfileSheet:View {
    @ObservedObject var library:OfflineLibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var text=""
    @State private var error:String?
    var body:some View {
        NavigationStack {
            Form {
                SwiftUI.Section("Original IKAWA Home link") {
                    TextEditor(text:$text).font(.body.weight(.medium)).scrollContentBackground(.hidden).background(IKAWAPalette.inset).foregroundStyle(IKAWAPalette.ink).frame(minHeight:120).accessibilityIdentifier("importProfileLinkText")
                    Text("Paste the full share link from the original app. Decoding is local; we preserve the exact original link and payload. Batch size starts unknown. No recipe is sent to a roaster.").font(.caption.weight(.medium)).foregroundStyle(IKAWAPalette.muted)
                    if let error {Text(error).foregroundStyle(IKAWAPalette.danger)}
                }.listRowBackground(IKAWAPalette.surface)
                Button("Import to library") {
                    do {try library.importLink(text);dismiss()}
                    catch {self.error=error.localizedDescription}
                }.disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || library.blocked).accessibilityIdentifier("importProfileConfirm").listRowBackground(IKAWAPalette.surface)
            }.scrollContentBackground(.hidden).background(IKAWAPalette.background).foregroundStyle(IKAWAPalette.ink).navigationTitle("Import profile")
                .toolbar {ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
        }
    }
}
struct TastingEntrySheet:View {
    @ObservedObject var library:OfflineLibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var coffee=""
    @State private var notes=""
    @State private var selectedProfile:String?
    @State private var rating:Int?
    @State private var date=Date()
    @State private var error:String?
    var body:some View {
        NavigationStack {
            Form {
                SwiftUI.Section("Manual roast & tasting notes") {
                    TextField("Coffee name",text:$coffee,prompt:Text("Coffee name").foregroundStyle(IKAWAPalette.muted)).accessibilityIdentifier("tastingCoffee")
                    DatePicker("Roast date",selection:$date,displayedComponents:[.date,.hourAndMinute])
                    Picker("Recipe reference",selection:$selectedProfile) {
                        Text("No linked profile").tag(String?.none)
                        ForEach(library.archive.profiles){Text($0.name.trimmingCharacters(in:.whitespacesAndNewlines)).tag(Optional($0.id))}
                    }
                    Picker("Tasting rating",selection:$rating){Text("Not rated").tag(Int?.none);ForEach(1...5,id:\.self){Text("\($0) / 5").tag(Optional($0))}}
                    TextEditor(text:$notes).font(.body.weight(.medium)).scrollContentBackground(.hidden).background(IKAWAPalette.inset).foregroundStyle(IKAWAPalette.ink).frame(minHeight:130).accessibilityIdentifier("tastingNotes")
                    Text("Enter your own observations. This record does not contain measured telemetry or an inferred roast curve.").font(.caption.weight(.medium)).foregroundStyle(IKAWAPalette.muted)
                    if let error {Text(error).foregroundStyle(IKAWAPalette.danger)}
                }.listRowBackground(IKAWAPalette.surface)
                Button("Save tasting record") {
                    let p=library.archive.profiles.first(where:{$0.id==selectedProfile})
                    let entry=TastingRecord(id:UUID(),date:date,coffee:coffee.trimmingCharacters(in:.whitespacesAndNewlines),profileID:p?.id,profileName:p?.name,notes:notes,rating:rating)
                    do {try library.saveTasting(entry);dismiss()}catch{self.error=error.localizedDescription}
                }.disabled(coffee.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || library.blocked).accessibilityIdentifier("saveTastingRecord").listRowBackground(IKAWAPalette.surface)
            }.scrollContentBackground(.hidden).background(IKAWAPalette.background).foregroundStyle(IKAWAPalette.ink).navigationTitle("Tasting record")
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
        }
    }
}
