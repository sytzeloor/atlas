import Foundation

struct Forecast {
    struct Current {
        let temperature: Double
        let apparentTemperature: Double
        let humidity: Double
        let condition: WeatherCondition
        let windSpeed: Double
        let windDirection: Double
        let pressure: Double
        let visibility: Double?
        let uvIndex: Double?
    }
    struct Slot { let time: Date; let precipitation: Double }
    struct Hour: Equatable { let time: Date; let temperature: Double; let condition: WeatherCondition; let precipitationProbability: Int }
    struct Day {
        let date: Date
        let high: Double
        let low: Double
        let condition: WeatherCondition
        let precipitationProbability: Int
        let sunrise: Date?
        let sunset: Date?
        let uvMax: Double?
        var precipitationSum: Double? = nil
        var windMax: Double? = nil
        var windDirection: Double? = nil
    }

    let fetchedAt: Date
    let timeZone: TimeZone
    let current: Current
    let nowcast: [Slot]
    let hours: [Hour]
    let days: [Day]
    /// Every hour of the ten days, for opening up a single day.
    var timeline: [Hour] = []

    var today: Day? { days.first }

    /// The next day of hours from now. A forecast kept from earlier still starts at the present hour.
    func upcomingHours(now: Date = Date()) -> [Hour] {
        guard !timeline.isEmpty else { return hours }
        let from = now.addingTimeInterval(-3600)
        // The timeline is in time order: skip to the first hour still to come instead of filtering all ten days.
        guard let start = timeline.firstIndex(where: { $0.time > from }) else { return [] }
        return Array(timeline[start..<min(start + 25, timeline.count)])
    }

    /// One cell of the next-24-hours strip: an hour, or the sun rising or setting between two hours.
    enum StripItem: Equatable {
        case hour(Hour)
        case sun(Date, rising: Bool)
        var time: Date {
            switch self {
            case .hour(let h): return h.time
            case .sun(let t, _): return t
            }
        }
    }

    /// The next day of hours, with sunrise and sunset placed among them where they fall, still to come.
    func strip(now: Date = Date()) -> [StripItem] {
        let upcoming = upcomingHours(now: now)
        guard let first = upcoming.first?.time, let last = upcoming.last?.time else { return [] }
        var events: [StripItem] = []
        for d in days {
            if let rise = d.sunrise { events.append(.sun(rise, rising: true)) }
            if let set = d.sunset { events.append(.sun(set, rising: false)) }
        }
        let shown = events.filter { $0.time > max(first, now) && $0.time <= last }
        // A stable sort keeps an hour ahead of a sun event at the very same minute.
        return (upcoming.map(StripItem.hour) + shown).enumerated()
            .sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
            .map(\.element)
    }

    /// The hours of one day, in the forecast's own time zone.
    func hours(on day: Day) -> [Hour] {
        let cal = Formatters.calendar(timeZone)
        return timeline.filter { cal.isDate($0.time, inSameDayAs: day.date) }
    }

    // MARK: Formatting

    func time(_ date: Date) -> String {
        Formatters.date("HH:mm", timeZone: timeZone, locale: "en_US_POSIX").string(from: date)
    }

    /// "Wed 9 Dec", in the place's own time zone.
    func weekday(_ date: Date) -> String {
        Formatters.date("EEE d MMM", timeZone: timeZone, locale: "en_GB").string(from: date)
    }

    func dayName(_ day: Day, index: Int) -> String {
        if index == 0 { return "Today" }
        if index == 1 { return "Tomorrow" }
        return Formatters.date("EEEE", timeZone: timeZone, locale: "en_GB").string(from: day.date)
    }

    // MARK: The one sentence on the sheet

    var summary: String { summary(in: .metric) }

    func summary(in units: Units) -> String {
        let wetThreshold = 0.05
        let frozen = current.condition.isFrozen || (hours.prefix(3).contains { $0.condition.isFrozen })
        let noun = frozen ? "Snow" : (current.condition.sky == .drizzle ? "Drizzle" : "Rain")
        var first: String

        if let now = nowcast.first, now.precipitation >= wetThreshold {
            if let stop = nowcast.firstIndex(where: { $0.precipitation < wetThreshold }) {
                first = "\(noun) until about \(time(nowcast[stop].time)), then dry."
            } else {
                first = "\(noun) for at least the next three hours."
            }
        } else if let start = nowcast.first(where: { $0.precipitation >= 0.1 }) {
            first = "\(frozen ? "Snow" : "Rain") starting around \(time(start.time))."
        } else if let wet = hours.prefix(12).first(where: { $0.precipitationProbability >= 50 }) {
            first = "Dry for now. \(wet.condition.isFrozen ? "Snow" : "Rain") likely from around \(time(wet.time))."
        } else {
            first = "No rain expected in the next three hours."
        }

        guard days.count > 1 else { return first }
        let diff = days[1].high - days[0].high
        let second: String
        if diff >= 3 { second = "Warmer tomorrow, up to \(units.temp(days[1].high))." }
        else if diff <= -3 { second = "Colder tomorrow, up to \(units.temp(days[1].high))." }
        else if days[1].precipitationProbability >= 60 { second = "A wet day tomorrow." }
        else if days[1].precipitationProbability <= 15 { second = "A dry day tomorrow." }
        else { second = "Much the same tomorrow." }
        return first + " " + second
    }
}
