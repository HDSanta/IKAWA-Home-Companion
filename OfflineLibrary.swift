import Foundation
import CryptoKit

enum OfflineLibraryError:LocalizedError {
    case invalidLink, invalidProfile, invalidArchive, duplicate, unavailable, tooLarge
    var errorDescription:String? {
        switch self {
        case .invalidLink: "Paste a complete official IKAWA Home profile link."
        case .invalidProfile: "This profile format or point data is unsupported. The original file has not been modified."
        case .invalidArchive: "This is not a valid companion archive."
        case .duplicate: "This exact profile is already in your library."
        case .unavailable: "The local library could not be read or saved."
        case .tooLarge: "The profile or archive is too large."
        }
    }
}
struct OfflinePoint:Codable,Equatable {
    let seconds:Double
    let value:Double
}
struct ImportedProfile:Codable,Identifiable,Equatable {
    let id:String  // SHA256 of unmodified payload, not an inferred machine identity
    let originalURL:String
    let originalBytes:Data
    let name:String
    let temperatures:[OfflinePoint]
    let fan:[OfflinePoint]
    let cooling:[OfflinePoint]
    let importedAt:Date
    var userBatch:Int?
    static func decodeLink(_ pasted:String,at date:Date=Date()) throws -> Self {
        let original=pasted.trimmingCharacters(in:.whitespacesAndNewlines)
        guard original.utf8.count <= 65_536 else {throw OfflineLibraryError.tooLarge}
        guard let parts=URLComponents(string:original),
              parts.scheme?.lowercased()=="https",parts.host?.lowercased()=="share.ikawa.support",
              parts.path=="/profile_home/",parts.user==nil,parts.password==nil,parts.port==nil,parts.fragment==nil,
              let query=parts.percentEncodedQuery, let raw=query.removingPercentEncoding,
              !raw.isEmpty,raw.utf8.allSatisfy({(65...90).contains($0)||(97...122).contains($0)||(48...57).contains($0)||$0==43||$0==47||$0==61}),
              let bytes=Data(base64Encoded:raw),bytes.base64EncodedString()==raw,bytes.count<=32_768 else {throw OfflineLibraryError.invalidLink}
        let parsed=try IKAWAWire.parse(Array(bytes))
        guard parsed.numbers[1]?.count==1,parsed.blobs[2]?.count==1,parsed.blobs[3]?.count==1,
              parsed.number(1)==1,let oid=parsed.blobs[2]?.last,oid.count==16,
              let name=parsed.string(3),!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.count<=200 else {throw OfflineLibraryError.invalidProfile}
        func points(_ field:Int,scale:Double,required:Bool,max:Double)throws->[OfflinePoint]{
            let rows=try parsed.repeated(field)
            guard (!required || !rows.isEmpty),rows.count<=256 else {throw OfflineLibraryError.invalidProfile}
            var prior:Double = -1
            return try rows.map{row in
                guard row.numbers[1]?.count==1,row.numbers[2]?.count==1,let x=row.number(1),let y=row.number(2),x>=0,y>=0 else{throw OfflineLibraryError.invalidProfile}
                let second=Double(x)/10,value=Double(y)/scale
                guard second>=prior,second<=86_400,value<=max else{throw OfflineLibraryError.invalidProfile}
                prior=second;return OfflinePoint(seconds:second,value:value)
            }
        }
        return Self(id:SHA256.hash(data:bytes).map{String(format:"%02x",$0)}.joined(),originalURL:original,originalBytes:bytes,name:name,
                    temperatures:try points(4,scale:10,required:true,max:1000),
                    fan:try points(5,scale:1,required:true,max:255),
                    cooling:try points(7,scale:1,required:false,max:255),importedAt:date,userBatch:nil)
    }
    func validated() throws -> Self {
        let decoded=try Self.decodeLink(originalURL,at:importedAt)
        guard id==decoded.id,originalBytes==decoded.originalBytes,name==decoded.name,
              temperatures==decoded.temperatures,fan==decoded.fan,cooling==decoded.cooling,
              userBatch==nil || userBatch==50 || userBatch==100 else {throw OfflineLibraryError.invalidArchive}
        var result=decoded;result.userBatch=userBatch;return result
    }
}
struct TastingRecord: Codable,Identifiable,Equatable {
    let id:UUID
    let date:Date
    let coffee:String
    let profileID:String?
    let profileName:String?
    let notes:String
    let rating:Int?
    func validate()throws {
        guard !coffee.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,coffee.count<=120,notes.count<=4000,
              profileName?.count ?? 0 <= 200,profileID?.count ?? 0 <= 64,rating==nil || (1...5).contains(rating!) else {throw OfflineLibraryError.invalidArchive}
    }
}
struct CompanionArchive:Codable,Equatable {
    let schemaVersion:Int
    var profiles:[ImportedProfile]
    var tasting:[TastingRecord]
    static let empty=Self(schemaVersion:1,profiles:[],tasting:[])
    static func decoded(_ data:Data)throws->Self {
        guard data.count<=8_388_608 else {throw OfflineLibraryError.tooLarge}
        var value=try JSONDecoder().decode(Self.self,from:data)
        guard value.schemaVersion==1,value.profiles.count<=250,value.tasting.count<=1000,
              Set(value.profiles.map(\.id)).count==value.profiles.count,Set(value.tasting.map(\.id)).count==value.tasting.count else {throw OfflineLibraryError.invalidArchive}
        value.profiles=try value.profiles.map{try $0.validated()}
        for record in value.tasting {try record.validate()}
        return value
    }
    func encoded()throws->Data {
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        let data=try encoder.encode(self)
        _=try Self.decoded(data)
        return data
    }
    mutating func append(_ p:ImportedProfile)throws {
        guard !profiles.contains(where:{$0.id==p.id}) else {throw OfflineLibraryError.duplicate}
        guard profiles.count<250 else {throw OfflineLibraryError.tooLarge}
        profiles.append(try p.validated())
    }
    mutating func merge(_ incoming:Self)throws {
        var candidate=self
        for p in incoming.profiles where !candidate.profiles.contains(where:{$0.id==p.id}) {try candidate.append(p)}
        for r in incoming.tasting where !candidate.tasting.contains(where:{$0.id==r.id}) {candidate.tasting.append(r)}
        _=try candidate.encoded();self=candidate
    }
}
struct OfflineArchiveFile {
    let url:URL
    func load()throws->CompanionArchive {
        if !FileManager.default.fileExists(atPath:url.path){return .empty}
        let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
        guard (attrs[.size] as? NSNumber)?.intValue ?? 0 <= 8_388_608 else{throw OfflineLibraryError.tooLarge}
        return try CompanionArchive.decoded(Data(contentsOf:url))
    }
    func save(_ value:CompanionArchive)throws {
        let data=try value.encoded()
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
    }
}

// Pure offline audit of an original share payload versus a read-only device
// response. It deliberately does not generate a profile-set command, declare
// a profile safe for heating, or infer the machine's batch size.
struct OriginalProfileReadbackAudit {
    let exactBytesMatch:Bool
    let schemaMatches:Bool
    let explicitBatchMatches:Bool
    let hasExactLowerSensorAndCooldown:Bool
    var requiresReview:Bool {
        !exactBytesMatch || !schemaMatches || !explicitBatchMatches || !hasExactLowerSensorAndCooldown
    }
    static func inspect(original:ImportedProfile, readback:LiveRoastProfile,
                        verifiedMachineBatch:Int?, reportedSchema:Int?) throws -> Self {
        let valid=try original.validated()
        let parsed=try IKAWAWire.parse(Array(valid.originalBytes))
        let schema=parsed.number(1)
        let sensor=parsed.numbers[6] == [1]
        let cooling=parsed.blobs[7]?.count==1 && valid.cooling.count==1
        let sameBatch=verifiedMachineBatch != nil && valid.userBatch==verifiedMachineBatch &&
            (verifiedMachineBatch==50 || verifiedMachineBatch==100)
        return Self(exactBytesMatch:valid.originalBytes==readback.originalBytes,
                    schemaMatches:schema != nil && schema==readback.schema && schema==reportedSchema,
                    explicitBatchMatches:sameBatch,hasExactLowerSensorAndCooldown:sensor && cooling)
    }
}
