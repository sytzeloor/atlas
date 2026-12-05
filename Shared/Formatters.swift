import Foundation

/// Date formatters and calendars, made once per format, time zone and locale and then reused.
/// Making a `DateFormatter` costs far more than using one, and the forecast sheet formats dozens of
/// times each time it is drawn. Formatting with a shared formatter is thread-safe.
enum Formatters {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var dates: [String: DateFormatter] = [:]
    nonisolated(unsafe) private static var calendars: [TimeZone: Calendar] = [:]

    /// A formatter for a fixed format. A nil locale follows the user's own.
    static func date(_ format: String, timeZone: TimeZone, locale: String? = nil) -> DateFormatter {
        let key = "\(format)|\(timeZone.identifier)|\(locale ?? "-")"
        lock.lock(); defer { lock.unlock() }
        if let f = dates[key] { return f }
        let f = DateFormatter()
        f.dateFormat = format
        f.timeZone = timeZone
        f.locale = locale.map(Locale.init(identifier:)) ?? .current
        if dates.count > 64 { dates.removeAll() }   // time zones come and go with places; keep it small
        dates[key] = f
        return f
    }

    /// A Gregorian calendar in a time zone.
    static func calendar(_ timeZone: TimeZone) -> Calendar {
        lock.lock(); defer { lock.unlock() }
        if let c = calendars[timeZone] { return c }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        if calendars.count > 32 { calendars.removeAll() }
        calendars[timeZone] = c
        return c
    }
}
