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
    /// The spot the user tapped on the globe, until they keep or drop it.
    static let pinID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!

    var timeZone: TimeZone? { timeZoneID.flatMap(TimeZone.init(identifier:)) }
    var isPin: Bool { id == Self.pinID }

    /// "52.37° N, 4.90° E"
    static func coordinateName(latitude: Double, longitude: Double) -> String {
        let lat = String(format: "%.2f° %@", abs(latitude), latitude >= 0 ? "N" : "S")
        let lon = String(format: "%.2f° %@", abs(longitude), longitude >= 0 ? "E" : "W")
        return "\(lat), \(lon)"
    }
}
