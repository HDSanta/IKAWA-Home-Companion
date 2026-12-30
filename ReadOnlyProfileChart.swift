import SwiftUI
import Charts

/// Display recorded/imported setpoints only; no telemetry or inferred RoR.
struct ReadOnlyProfileChart:View {
    struct PlotPoint:Identifiable {
        let id:String
        let time:Double
        let value:Double
        let series:String
    }
    let primary:RoastProfile
    let comparison:RoastProfile?
    let fahrenheit:Bool
    @State private var selectedTime:Double?
    @State private var dragTime:Double?
    private let primaryColor=IKAWAPalette.cardChartTemperature
    private let airflowColor=IKAWAPalette.cardChartAirflow
    private let compareColor=IKAWAPalette.cardChartComparison
    private var scaleUnit:String{fahrenheit ? "°F":"°C"}
    private var maxTime:Double{max(1,primary.temperatures.last?.0 ?? 0,primary.fan.last?.0 ?? 0,comparison?.temperatures.last?.0 ?? 0,comparison?.fan.last?.0 ?? 0)}
    private func degrees(_ c:Double)->Double{fahrenheit ? c*9/5+32:c}
    private func values(_ temperature:Bool)->[PlotPoint]{
        func series(_ profile:RoastProfile,_ name:String)->[PlotPoint]{
            (temperature ? profile.temperatures:profile.fan).enumerated().map{idx,p in
                PlotPoint(id:name+String(idx),time:p.0,value:temperature ? degrees(p.1):p.1,series:name)
            }
        }
        return series(primary,"Selected")+(comparison.map{series($0,"Comparison")} ?? [])
    }
    private func plot(_ temperature:Bool)->some View {
        let data=values(temperature)
        let yMax=temperature ? max(degrees(300),data.map(\.value).max() ?? 0) : 255
        return Chart {
            ForEach(data){p in
                LineMark(x:.value("Seconds",p.time),y:.value(temperature ? scaleUnit:"Fan raw",p.value))
                    .foregroundStyle(by:.value("Profile",p.series))
                    .lineStyle(StrokeStyle(lineWidth:2.8,lineCap:.round,dash:p.series == "Comparison" ? [6,4] : []))
                PointMark(x:.value("Seconds",p.time),y:.value(temperature ? scaleUnit:"Fan raw",p.value))
                    .foregroundStyle(by:.value("Profile",p.series))
                    .symbol(by:.value("Profile",p.series))
                    .symbolSize(32)
            }
            if let time=selectedTime {
                RuleMark(x:.value("Selected time",time)).foregroundStyle(IKAWAPalette.cardChartRule).lineStyle(StrokeStyle(lineWidth:1,dash:[4,4]))
            }
        }
        .chartForegroundStyleScale(["Selected":temperature ? primaryColor:airflowColor,"Comparison":compareColor])
        .chartSymbolScale(["Selected":BasicChartSymbolShape.circle,"Comparison":BasicChartSymbolShape.diamond])
        .chartLegend(.hidden)
        .chartXScale(domain:0...maxTime)
        .chartYScale(domain:0...yMax)
        .chartXAxis {
            AxisMarks { axis in
                AxisGridLine().foregroundStyle(IKAWAPalette.cardOutline.opacity(0.4))
                AxisTick().foregroundStyle(IKAWAPalette.cardOutline)
                AxisValueLabel {
                    if let number=axis.as(Double.self) { Text(number,format:.number.precision(.fractionLength(0...1))).font(.caption.weight(.bold)).foregroundStyle(IKAWAPalette.cardMuted) }
                }
            }
        }
        .chartYAxis {
            AxisMarks { axis in
                AxisGridLine().foregroundStyle(IKAWAPalette.cardOutline.opacity(0.4))
                AxisTick().foregroundStyle(IKAWAPalette.cardOutline)
                AxisValueLabel {
                    if let number=axis.as(Double.self) { Text(number,format:.number.precision(.fractionLength(0...1))).font(.caption.weight(.bold)).foregroundStyle(IKAWAPalette.cardMuted) }
                }
            }
        }
        .chartXAxisLabel(position:.bottom,alignment:.leading){Text("Elapsed (seconds)").font(.caption.weight(.semibold)).foregroundStyle(IKAWAPalette.cardMuted)}
        .chartYAxisLabel(position:.top,alignment:.trailing){Text(temperature ? "Setpoint "+scaleUnit:"Fan raw (0–255)").font(.caption.weight(.semibold)).foregroundStyle(IKAWAPalette.cardMuted)}
        .chartXSelection(value:$dragTime)
        .onChange(of:dragTime){_,value in if let value {selectedTime=value}}
        .frame(height:temperature ? 185:130)
        .padding(10).background(IKAWAPalette.cardInset,in:RoundedRectangle(cornerRadius:9))
        .accessibilityLabel(temperature ? "Temperature setpoint chart":"Fan raw setpoint chart")
        .accessibilityIdentifier(temperature ? "temperatureChart":"fanChart")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Recipe setpoints").font(.headline)
            Text("Recorded profile targets, not measured bean temperature. Tap or drag a chart to inspect the closest actual points.").font(.caption.weight(.semibold)).foregroundStyle(IKAWAPalette.cardMuted)
            Text(primary.name).font(.caption.weight(.bold)).foregroundStyle(IKAWAPalette.cardInk)
            HStack {
                Label("Temperature",systemImage:"circle.fill").foregroundStyle(primaryColor)
                Label("Airflow",systemImage:"circle.fill").foregroundStyle(airflowColor)
            }.font(.caption.weight(.semibold))
            if let comparison {
                Label(comparison.name,systemImage:"diamond.fill").font(.caption.weight(.semibold)).foregroundStyle(compareColor)
                Text("Comparison is visual only; it does not establish batch or machine compatibility.").font(.caption.weight(.semibold)).foregroundStyle(IKAWAPalette.cardMuted)
            }
            plot(true)
            plot(false)
            Text("Inspect nearby recorded points").font(.caption.weight(.semibold))
            Slider(value:Binding(get:{selectedTime ?? 0},set:{selectedTime=$0}),in:0...maxTime)
                .accessibilityLabel("Inspect elapsed time").accessibilityIdentifier("inspectTimeSlider")
            if let time=selectedTime {
                VStack(alignment:.leading,spacing:5){
                    if let nearest=primary.temperatures.min(by:{abs($0.0-time)<abs($1.0-time)}) {
                        Text("Selected point: \(nearest.0,format:.number.precision(.fractionLength(1)))s · \(degrees(nearest.1),format:.number.precision(.fractionLength(1)))\(scaleUnit)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(primaryColor)
                    }
                    if let nearest=primary.fan.min(by:{abs($0.0-time)<abs($1.0-time)}) {
                        Text("Fan point: \(nearest.0,format:.number.precision(.fractionLength(1)))s · raw \(nearest.1,format:.number.precision(.fractionLength(0)))").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(airflowColor)
                    }
                    if let comparison,let nearest=comparison.temperatures.min(by:{abs($0.0-time)<abs($1.0-time)}) {
                        Text("Comparison point: \(nearest.0,format:.number.precision(.fractionLength(1)))s · \(degrees(nearest.1),format:.number.precision(.fractionLength(1)))\(scaleUnit)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(compareColor)
                    }
                }.accessibilityIdentifier("chartPointDetails")
            }
        }
        .onChange(of:primary.id){_,_ in selectedTime=nil;dragTime=nil}
        .onChange(of:comparison?.id){_,_ in selectedTime=nil;dragTime=nil}
    }
}
