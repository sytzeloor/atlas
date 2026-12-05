import Foundation

/// What the app leaves for the home screen widget: the place last looked at, the reader's units
/// and the latest forecast answer, in an App Group both can read.
enum SharedStore {
    static let groupID = "group.app.atlasweather.Atlas"
    static var defaults: UserDefaults? { UserDefaults(suiteName: groupID) }

    private static let placeKey = "widget.place.v1", unitsKey = "widget.units.v1"
    private static let forecastKey = "widget.forecast.v1", fetchedKey = "widget.fetched.v1"

    struct Snapshot {
        var place: Place
        var units: Units
        var forecast: Data?
        var fetchedAt: Date?
    }

    static func save(_ s: Snapshot, to d: UserDefaults? = defaults) {
        guard let d, let place = try? JSONEncoder().encode(s.place), let units = try? JSONEncoder().encode(s.units) else { return }
        d.set(place, forKey: placeKey)
        d.set(units, forKey: unitsKey)
        // The forecast must be for this place: nil when there is none yet, so another place's never shows.
        d.set(s.forecast, forKey: forecastKey)
        d.set(s.fetchedAt, forKey: fetchedKey)
    }

    /// How long a kept answer is used as it is, without asking Open-Meteo again. Each widget size makes
    /// its own timeline; within this they all share one answer.
    static let freshFor: TimeInterval = 15 * 60

    /// Whether the kept forecast is recent enough to show without fetching.
    static func isFresh(_ s: Snapshot, now: Date = .now) -> Bool {
        guard s.forecast != nil, let at = s.fetchedAt else { return false }
        return now.timeIntervalSince(at) < freshFor && now.timeIntervalSince(at) > -60
    }

    /// Keep a newer forecast for the place, but only if that is still the place on record: the app
    /// may have moved on to another while this one was being fetched.
    static func storeForecast(_ data: Data, fetchedAt: Date, for place: Place, to d: UserDefaults? = defaults) {
        guard let d, let current = load(from: d)?.place, current.id == place.id,
              current.latitude == place.latitude, current.longitude == place.longitude else { return }
        d.set(data, forKey: forecastKey)
        d.set(fetchedAt, forKey: fetchedKey)
    }

    static func load(from d: UserDefaults? = defaults) -> Snapshot? {
        guard let d, let data = d.data(forKey: placeKey), let place = try? JSONDecoder().decode(Place.self, from: data) else { return nil }
        let units = d.data(forKey: unitsKey).flatMap { try? JSONDecoder().decode(Units.self, from: $0) } ?? .metric
        return Snapshot(place: place, units: units, forecast: d.data(forKey: forecastKey), fetchedAt: d.object(forKey: fetchedKey) as? Date)
    }
}

/// Everything a widget shows, worked out ahead so the views only lay it out.
struct WidgetContent: Equatable {
    struct Hour: Equatable { let label: String; let temperature: String; let symbol: String }

    let place: String
    let isCurrentLocation: Bool
    let temperature: String
    let condition: String
    let symbol: String
    let highLow: String
    let summary: String
    let hours: [Hour]
    /// "Updated 14:05", shown when the forecast is more than an hour old.
    let staleNote: String?

    static func make(_ f: Forecast, place: Place, units: Units, now: Date = .now) -> WidgetContent {
        let today = f.today
        let upcoming = f.upcomingHours(now: now)
        // Every second hour for the next eight, enough for a medium widget.
        let picks = stride(from: 0, to: min(upcoming.count, 10), by: 2).map { upcoming[$0] }
        let age = now.timeIntervalSince(f.fetchedAt)
        return WidgetContent(
            place: place.name,
            isCurrentLocation: place.isCurrentLocation,
            temperature: units.temp(f.current.temperature),
            condition: f.current.condition.name,
            symbol: f.current.condition.symbol,
            highLow: today.map { "H \(units.temp($0.high))  L \(units.temp($0.low))" } ?? "",
            summary: f.summary(in: units),
            hours: picks.enumerated().map { i, h in
                Hour(label: i == 0 ? "Now" : f.time(h.time), temperature: units.temp(h.temperature), symbol: h.condition.symbol)
            },
            staleNote: age > 3600 ? "Updated \(f.time(f.fetchedAt))" : nil)
    }

    /// Shown in the widget gallery and before Atlas has been opened.
    static let sample = WidgetContent(
        place: "Amsterdam", isCurrentLocation: true, temperature: "7°", condition: "Cloudy", symbol: "cloud",
        highLow: "H 8°  L 4°", summary: "No rain expected in the next three hours.",
        hours: [("Now", "7°", "cloud"), ("14:00", "8°", "cloud.sun"), ("16:00", "7°", "cloud"), ("18:00", "6°", "cloud.drizzle"), ("20:00", "5°", "cloud.moon")]
            .map { Hour(label: $0.0, temperature: $0.1, symbol: $0.2) },
        staleNote: nil)
}
