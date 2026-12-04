import Foundation

/// Daylight and the moon, worked out from orbits rather than fetched: they never need a network.
enum Almanac {
    // MARK: Daylight

    /// Hours between sunrise and sunset on the day around `date`, using the standard 0.833° allowance
    /// for refraction and the sun's disc. 0 in polar night, 24 in midnight sun.
    static func dayLength(latitude: Double, on date: Date) -> Double {
        let dec = Sun.subsolarPoint(at: date).latitude * .pi / 180
        let phi = latitude * .pi / 180
        let cosH = (sin(-0.833 * .pi / 180) - sin(phi) * sin(dec)) / (cos(phi) * cos(dec))
        if cosH >= 1 { return 0 }
        if cosH <= -1 { return 24 }
        return 2 * acos(cosH) * 180 / .pi / 15
    }

    /// "7 h 52 m"
    static func duration(hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        return "\(minutes / 60) h \(minutes % 60) m"
    }

    /// How the day compares with yesterday: "3 min longer than yesterday".
    static func change(latitude: Double, on date: Date) -> String? {
        let today = dayLength(latitude: latitude, on: date)
        let yesterday = dayLength(latitude: latitude, on: date.addingTimeInterval(-86400))
        if today == 0 && yesterday == 0 { return "The sun stays below the horizon" }
        if today == 24 && yesterday == 24 { return "The sun stays up all day" }
        let minutes = Int(((today - yesterday) * 60).rounded())
        if minutes == 0 {
            let seconds = Int(((today - yesterday) * 3600).rounded())
            return seconds == 0 ? "As long as yesterday" : "Under a minute \(seconds > 0 ? "longer" : "shorter") than yesterday"
        }
        return "\(abs(minutes)) min \(minutes > 0 ? "longer" : "shorter") than yesterday"
    }

    // MARK: Moon

    static let synodicMonth = 29.530588853
    /// A new moon: 6 January 2000, 18:14 UTC.
    static let referenceNewMoon = Date(timeIntervalSince1970: 947_182_440)

    /// Days since the last new moon, 0 up to one synodic month.
    static func moonAge(at date: Date) -> Double {
        let days = date.timeIntervalSince(referenceNewMoon) / 86400
        let age = days.truncatingRemainder(dividingBy: synodicMonth)
        return age < 0 ? age + synodicMonth : age
    }

    /// The lit share of the moon's face, 0–1.
    static func illumination(at date: Date) -> Double {
        (1 - cos(2 * .pi * moonAge(at: date) / synodicMonth)) / 2
    }

    enum Phase: String, CaseIterable {
        case new = "New moon", waxingCrescent = "Waxing crescent", firstQuarter = "First quarter", waxingGibbous = "Waxing gibbous"
        case full = "Full moon", waningGibbous = "Waning gibbous", lastQuarter = "Last quarter", waningCrescent = "Waning crescent"
    }

    /// The phase name, with the four principal phases holding for about a day either side.
    static func phase(at date: Date) -> Phase {
        let a = moonAge(at: date), q = synodicMonth / 4
        func near(_ x: Double) -> Bool { abs(a - x) < 1 || abs(a - x - synodicMonth) < 1 || abs(a - x + synodicMonth) < 1 }
        if near(0) { return .new }
        if near(q) { return .firstQuarter }
        if near(2 * q) { return .full }
        if near(3 * q) { return .lastQuarter }
        switch a {
        case ..<q: return .waxingCrescent
        case ..<(2 * q): return .waxingGibbous
        case ..<(3 * q): return .waningGibbous
        default: return .waningCrescent
        }
    }

    /// When the moon next reaches a given age (0 new, half a month full), after `date`.
    static func next(age target: Double, after date: Date) -> Date {
        var wait = target - moonAge(at: date)
        if wait <= 0.5 { wait += synodicMonth }   // already there or just past: the next one
        return date.addingTimeInterval(wait * 86400)
    }

    static func nextFullMoon(after date: Date) -> Date { next(age: synodicMonth / 2, after: date) }
    static func nextNewMoon(after date: Date) -> Date { next(age: 0, after: date) }

    /// Whether the moon is waxing: lit on the right, as seen from the northern hemisphere.
    static func isWaxing(at date: Date) -> Bool { moonAge(at: date) < synodicMonth / 2 }
}
