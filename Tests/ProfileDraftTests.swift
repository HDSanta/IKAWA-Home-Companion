import Foundation

@main struct ProfileDraftTests {
    static func main() {
        var count=0
        func assert(_ b:@autoclosure ()->Bool,_ name:String){guard b() else{fatalError(name)};count+=1}
        let source=[(0.0,55.0),(40.0,245.0),(90.0,235.0),(165.0,225.0),(285.0,252.0),(360.0,243.0)]
        let key=ProfileTemperatureDraft.sourceKey(name:"Sample",identifier:"test",temperatures:source,fan:[(0,200)])
        var d=ProfileTemperatureDraft.make(sourceKey:key,temperatures:source)!
        let original=d
        assert(d.isValid,"six original points")
        assert(!d.add(after:d.points[1].id),"seventh point blocked")
        assert(!d.remove(id:d.points[0].id),"start protected")
        assert(!d.remove(id:d.points.last!.id),"end protected")
        assert(!d.updateTime(id:d.points[1].id,seconds:90),"overlap blocked")
        assert(!d.updateTime(id:d.points[1].id,seconds:-1),"negative time blocked")
        assert(!d.updateTime(id:d.points[0].id,seconds:5),"start locked")
        assert(!d.updateTemperature(id:d.points[1].id,display:555,fahrenheit:true),"temperature above documented editor cap blocked")
        assert(!d.updateTemperature(id:d.points[1].id,display:Double.nan,fahrenheit:false),"nonfinite rejected")
        assert(d==original,"failed changes do not mutate")
        assert(d.updateTemperature(id:d.points[1].id,display:482,fahrenheit:true),"Fahrenheit edit accepted")
        assert(d.points[1].celsius==250,"Fahrenheit canonical conversion")
        assert(d.updateTemperature(id:d.points[1].id,display:249.5,fahrenheit:false),"Celsius edit accepted")
        assert(abs(ProfileTemperatureDraft.display(celsius:249.5,fahrenheit:true)-481.1)<1e-6,"Celsius to Fahrenheit")
        assert(d.remove(id:d.points[2].id),"remove interior")
        assert(d.points.count==5,"five points")
        assert(d.add(after:d.points[1].id),"insert interpolated point")
        assert(d.points.count==6 && d.isValid,"valid six points")
        assert(original.points[1].celsius==245.0,"original remains unmodified")
        assert(try! JSONDecoder().decode(ProfileTemperatureDraft.self,from:JSONEncoder().encode(d))==d,"draft persists exactly")
        assert(ProfileTemperatureDraft.make(sourceKey:key,temperatures:[(0,20),(721,200)])==nil,"duration bounded")
        assert(ProfileTemperatureDraft.sourceKey(name:"Sample",identifier:"test",temperatures:source,fan:[(0,201)]) != key,"different airflow content not confused")
        print("PASS: \(count) offline draft checks; no Bluetooth or roaster commands")
    }
}
