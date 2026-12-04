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
    struct Hour { let time: Date; let temperature: Double; let condition: WeatherCondition; let precipitationProbability: Int }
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
        return Array(timeline.filter { $0.time > now.addingTimeInterval(-3600) }.prefix(25))
    }

    /// The hours of one day, in the forecast's own time zone.
    func hours(on day: Day) -> [Hour] {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        return timeline.filter { cal.isDate($0.time, inSameDayAs: day.date) }
    }

    // MARK: Formatting

    func time(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = timeZone
        let c = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// "Wed 9 Dec", in the place's own time zone.
    func weekday(_ date: Date) -> String {
        let f = DateFormatter(); f.timeZone = timeZone; f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEE d MMM"
        return f.string(from: date)
    }

    func dayName(_ day: Day, index: Int) -> String {
        if index == 0 { return "Today" }
        if index == 1 { return "Tomorrow" }
        let f = DateFormatter(); f.timeZone = timeZone; f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEEE"
        return f.string(from: day.date)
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
