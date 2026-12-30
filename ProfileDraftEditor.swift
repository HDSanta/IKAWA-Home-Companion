import SwiftUI
import Charts

struct ProfileDraftEditor:View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var entryFocused:Bool
    @State private var draft:ProfileTemperatureDraft
    @State private var selectedID:UUID?
    @State private var temperatureText=""
    @State private var timeText=""
    @State private var message:String?
    let original:ProfileTemperatureDraft
    let profileName:String
    let fahrenheit:Bool
    let save:(ProfileTemperatureDraft)->Bool
    private var unit:String{fahrenheit ? "°F":"°C"}
    init(original:ProfileTemperatureDraft,initialDraft:ProfileTemperatureDraft,profileName:String,fahrenheit:Bool,save:@escaping(ProfileTemperatureDraft)->Bool){
        self.original=original;self.profileName=profileName;self.fahrenheit=fahrenheit;self.save=save
        _draft=State(initialValue:initialDraft);_selectedID=State(initialValue:initialDraft.points.first?.id)
    }
    private var selectedIndex:Int?{draft.points.firstIndex{$0.id==selectedID}}
    private func number(_ x:Double)->String{String(format:"%.1f",x)}
    private func value(_ p:DraftTemperaturePoint)->Double{ProfileTemperatureDraft.display(celsius:p.celsius,fahrenheit:fahrenheit)}
    private func parse(_ text:String)->Double?{Double(text.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:",",with:"."))}
    private func reload(){guard let i=selectedIndex else{return};temperatureText=number(value(draft.points[i]));timeText=number(draft.points[i].seconds)}
    private func apply()->Bool {
        guard let i=selectedIndex,let t=parse(temperatureText),let seconds=parse(timeText) else {message="Enter a valid number for both fields.";return false}
        var changed=draft
        let id=changed.points[i].id
        if temperatureText != number(value(changed.points[i])) && !changed.updateTemperature(id:id,display:t,fahrenheit:fahrenheit){message="Enter a temperature from \(fahrenheit ? "32–554":"0–290") \(unit).";return false}
        if timeText != number(changed.points[i].seconds) && !changed.updateTime(id:id,seconds:seconds){message="Time must be strictly between adjacent points. Start and finish stay fixed.";return false}
        draft=changed;message=nil;reload();entryFocused=false;return true
    }
    var body:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:15){
                    Text(profileName).font(.title2.bold()).foregroundStyle(IKAWAPalette.ink)
                    Text("DRAFT ONLY · NOT SENT TO ROASTER").font(.caption.bold()).tracking(0.6).foregroundStyle(IKAWAPalette.accent)
                    Text("Compare changes to the original recipe. Editing never alters the imported recipe or controls the machine.").font(.subheadline).foregroundStyle(IKAWAPalette.muted)
                    card {
                        HStack {Text("Temperature curve").font(.headline);Spacer();Text("\(draft.points.count)/6 points · \(unit)").font(.caption.bold()).foregroundStyle(IKAWAPalette.cardMuted)}
                        Chart {
                            ForEach(original.points){p in LineMark(x:.value("Seconds",p.seconds),y:.value(unit,value(p)),series:.value("Curve","Original")).foregroundStyle(IKAWAPalette.cardChartComparison).lineStyle(StrokeStyle(lineWidth:2,dash:[5,5]))}
                            ForEach(draft.points){p in LineMark(x:.value("Seconds",p.seconds),y:.value(unit,value(p)),series:.value("Curve","Draft")).foregroundStyle(IKAWAPalette.cardChartTemperature).lineStyle(StrokeStyle(lineWidth:2.5));PointMark(x:.value("Seconds",p.seconds),y:.value(unit,value(p))).foregroundStyle(p.id==selectedID ? IKAWAPalette.cardSecondary:IKAWAPalette.cardChartTemperature).symbolSize(p.id==selectedID ? 65:25)}
                        }.chartLegend(.hidden).chartXAxisLabel(position:.bottom,alignment:.leading){Text("Seconds").font(.caption).foregroundStyle(IKAWAPalette.cardMuted)}.chartYAxisLabel(position:.top,alignment:.trailing){Text(unit).font(.caption).foregroundStyle(IKAWAPalette.cardMuted)}.chartYAxis{AxisMarks(position:.leading){AxisGridLine().foregroundStyle(IKAWAPalette.cardOutline.opacity(0.4));AxisValueLabel().foregroundStyle(IKAWAPalette.cardInk)}}.chartXAxis{AxisMarks{AxisGridLine().foregroundStyle(IKAWAPalette.cardOutline.opacity(0.4));AxisValueLabel().foregroundStyle(IKAWAPalette.cardInk)}}.frame(height:220).accessibilityIdentifier("draftCurveChart")
                        HStack {Label("Original",systemImage:"line.diagonal").foregroundStyle(IKAWAPalette.cardChartComparison);Spacer();Label("Draft",systemImage:"circle.fill").foregroundStyle(IKAWAPalette.cardChartTemperature)}.font(.caption.bold())
                    }
                    card {
                        Text("Select a control point").font(.headline)
                        ForEach(Array(draft.points.enumerated()),id:\.element.id){index,p in
                            Button {if apply(){selectedID=p.id;reload()}} label:{HStack{Text(String(format:"%02d",index+1)).foregroundStyle(IKAWAPalette.cardAccent);Text(number(p.seconds)+" s");Spacer();Text(number(value(p))+" "+unit);if selectedID==p.id{Image(systemName:"checkmark.circle.fill").foregroundStyle(IKAWAPalette.cardSecondary)}}.font(.subheadline.bold().monospacedDigit()).padding(10).background(IKAWAPalette.cardInset,in:RoundedRectangle(cornerRadius:9))}.buttonStyle(.plain).accessibilityIdentifier("draftPoint-\(index)").accessibilityAddTraits(selectedID==p.id ? .isSelected:[])
                        }
                    }
                    if let i=selectedIndex {
                        card {
                            Text("Edit point \(i+1)").font(.headline)
                            HStack {Text("Temperature (\(unit))");Spacer();TextField("Temperature",text:$temperatureText).keyboardType(.decimalPad).focused($entryFocused).multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).foregroundStyle(IKAWAPalette.ink).frame(width:105).accessibilityIdentifier("draftTemperature");Button{temperatureText="";entryFocused=false}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(IKAWAPalette.cardMuted)}.buttonStyle(.plain).accessibilityLabel("Clear temperature").accessibilityIdentifier("clearDraftTemperature")}
                            HStack {Text("Time (seconds)");Spacer();TextField("Time",text:$timeText).keyboardType(.decimalPad).focused($entryFocused).multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder).foregroundStyle(IKAWAPalette.ink).frame(width:105).disabled(i==0 || i==draft.points.count-1).accessibilityIdentifier("draftTime");Button{timeText="";entryFocused=false}label:{Image(systemName:"xmark.circle.fill").foregroundStyle(IKAWAPalette.cardMuted)}.buttonStyle(.plain).disabled(i==0 || i==draft.points.count-1).accessibilityLabel("Clear time").accessibilityIdentifier("clearDraftTime")}
                            Button("Apply point"){_=apply()}.buttonStyle(.borderedProminent).tint(IKAWAPalette.accent).accessibilityIdentifier("applyDraftPoint")
                            HStack {
                                Button("Add after point"){if apply(){let id=draft.points[i].id;if draft.add(after:id){selectedID=draft.points[i+1].id;reload()}else{message="No space between these points."}}}.disabled(draft.points.count>=ProfileTemperatureDraft.maxPoints || i==draft.points.count-1).opacity(draft.points.count>=ProfileTemperatureDraft.maxPoints || i==draft.points.count-1 ? 0.45:1).accessibilityIdentifier("addDraftPoint")
                                Spacer()
                                Button("Remove point"){if apply(),draft.remove(id:draft.points[i].id){selectedID=draft.points[max(0,i-1)].id;reload()}}.disabled(i==0 || i==draft.points.count-1 || draft.points.count<=2).opacity(i==0 || i==draft.points.count-1 || draft.points.count<=2 ? 0.45:1).accessibilityIdentifier("removeDraftPoint")
                            }.font(.subheadline.bold()).foregroundStyle(IKAWAPalette.cardAccent)
                            if let message {Text(message).font(.caption.weight(.semibold)).foregroundStyle(IKAWAPalette.cardAccent).accessibilityIdentifier("draftValidationMessage")}
                            Text("Home editor: up to six temperature points. Airflow, cooling and roast duration stay unchanged in this draft.").font(.caption).foregroundStyle(IKAWAPalette.cardMuted)
                        }
                    }
                    Button {if apply(){if save(draft){dismiss()}else{message="Could not save the draft. Original recipe is unchanged."}}} label:{Label("Save draft",systemImage:"square.and.arrow.down").bold().foregroundStyle(IKAWAPalette.onAccent).frame(maxWidth:.infinity).padding(12)}.buttonStyle(.borderedProminent).tint(IKAWAPalette.accent).accessibilityIdentifier("saveProfileDraft")
                }.padding(18)
            }.scrollDismissesKeyboard(.interactively).background(IKAWAPalette.background).foregroundStyle(IKAWAPalette.ink)
            .navigationTitle("Edit temperature draft").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}};ToolbarItemGroup(placement:.keyboard){Spacer();Button("Done"){entryFocused=false}}}
            .onAppear{reload()}
        }.tint(IKAWAPalette.accent)
    }
    @ViewBuilder private func card<Content:View>(@ViewBuilder _ content:()->Content)->some View {VStack(alignment:.leading,spacing:10,content:content).padding(15).frame(maxWidth:.infinity,alignment:.leading).foregroundStyle(IKAWAPalette.cardInk).background(IKAWAPalette.cardSurface,in:RoundedRectangle(cornerRadius:14))}
}
