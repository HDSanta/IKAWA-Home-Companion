import Foundation
import CryptoKit

/// Planning only. Values use the machine's original Celsius representation.
/// No protocol encoder, Bluetooth dependency, or machine-write path is provided.
struct DraftTemperaturePoint: Codable, Equatable, Identifiable {
    var id=UUID()
    var seconds:Double
    var celsius:Double
}
struct ProfileTemperatureDraft: Codable, Equatable {
    static let maxPoints=6
    static let maxCelsius=290.0
    static let maxDuration=720.0
    let sourceKey:String
    let duration:Double
    var points:[DraftTemperaturePoint]

    static func sourceKey(name:String, identifier:String, temperatures:[(Double,Double)], fan:[(Double,Double)]) -> String {
        // Binary representations, not rounded display labels; exact original curves remain unchanged.
        let fields=[name,identifier] + temperatures.flatMap{[String($0.0.bitPattern),String($0.1.bitPattern)]} + ["airflow"] + fan.flatMap{[String($0.0.bitPattern),String($0.1.bitPattern)]}
        let data=(try? JSONEncoder().encode(fields)) ?? Data()
        return SHA256.hash(data:data).map{String(format:"%02x",Int($0))}.joined()
    }
    static func make(sourceKey:String, temperatures:[(Double,Double)]) -> Self? {
        guard let last=temperatures.last else{return nil}
        let draft=Self(sourceKey:sourceKey,duration:last.0,points:temperatures.map{DraftTemperaturePoint(seconds:$0.0,celsius:$0.1)})
        return draft.isValid ? draft : nil
    }
    var isValid:Bool {
        guard duration.isFinite, duration>0, duration<=Self.maxDuration,
              (2...Self.maxPoints).contains(points.count), points.first?.seconds==0, points.last?.seconds==duration,
              Set(points.map(\.id)).count==points.count else{return false}
        guard points.allSatisfy({$0.seconds.isFinite && $0.celsius.isFinite && $0.seconds>=0 && $0.seconds<=duration && $0.celsius>=0 && $0.celsius<=Self.maxCelsius}) else{return false}
        return zip(points,points.dropFirst()).allSatisfy{$1.seconds-$0.seconds>=0.1-1e-9}
    }
    static func celsius(display:Double,fahrenheit:Bool)->Double {fahrenheit ? (display-32)*5/9:display}
    static func display(celsius:Double,fahrenheit:Bool)->Double {fahrenheit ? celsius*9/5+32:celsius}
    mutating func updateTemperature(id:UUID,display:Double,fahrenheit:Bool)->Bool {
        guard let i=points.firstIndex(where:{$0.id==id}),display.isFinite else{return false}
        let original=points[i]
        // Round edited values to a tenth °C; do not round untouched source readings.
        let c=Self.celsius(display:display,fahrenheit:fahrenheit)
        guard c.isFinite,c>=0-1e-9,c<=Self.maxCelsius+1e-9 else{return false}
        points[i].celsius=min(Self.maxCelsius,max(0,(c*10).rounded()/10))
        if !isValid {points[i]=original;return false};return true
    }
    mutating func updateTime(id:UUID,seconds:Double)->Bool {
        guard let i=points.firstIndex(where:{$0.id==id}),i>0,i<points.count-1,seconds.isFinite else{return false}
        let original=points[i]; points[i].seconds=(seconds*10).rounded()/10
        if !isValid {points[i]=original;return false};return true
    }
    mutating func add(after id:UUID)->Bool {
        guard points.count<Self.maxPoints,let i=points.firstIndex(where:{$0.id==id}),i<points.count-1 else{return false}
        let left=points[i],right=points[i+1]
        let t=((left.seconds+right.seconds)*5).rounded()/10
        guard t-left.seconds>=0.1-1e-9,right.seconds-t>=0.1-1e-9 else{return false}
        let c=left.celsius+(right.celsius-left.celsius)*(t-left.seconds)/(right.seconds-left.seconds)
        let new=DraftTemperaturePoint(seconds:t,celsius:(c*10).rounded()/10)
        points.insert(new,at:i+1)
        if !isValid {points.remove(at:i+1);return false};return true
    }
    mutating func remove(id:UUID)->Bool {
        guard points.count>2,let i=points.firstIndex(where:{$0.id==id}),i>0,i<points.count-1 else{return false}
        points.remove(at:i);return isValid
    }
}
