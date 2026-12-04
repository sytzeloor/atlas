import Foundation

struct Place: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var region: String?
    var latitude: Double
    var longitude: Double
    var timeZoneID: String?
    var isCurrentLocation: Bool = false

    static let currentLocationID = UUID(uuidString: "00000000-0000-0000-0000-00000000C0DE")!

    var timeZone: TimeZone? { timeZoneID.flatMap(TimeZone.init(identifier:)) }
}
