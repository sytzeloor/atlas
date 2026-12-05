import Foundation
import UIKit

/// What VoiceOver reads for the parts of the sheet that are drawn rather than written.
enum Spoken {
    /// Rain per 15 minutes, in words; the same bands the rain chart draws.
    static func intensity(_ mm: Double) -> String {
        mm < 0.25 ? "light" : (mm < 0.75 ? "moderate" : "heavy")
    }

    /// The next three hours of rain as one sentence: when it starts, when it stops and how hard it falls.
    static func nowcast(_ f: Forecast, wet: Double = 0.02) -> String {
        let slots = f.nowcast
        guard let first = slots.firstIndex(where: { $0.precipitation >= wet }) else { return "Dry for the next three hours" }
        let peak = intensity(slots.map(\.precipitation).max() ?? 0)
        let start = first == 0 ? "Rain now" : "Rain from \(f.time(slots[first].time))"
        if let stop = slots[first...].firstIndex(where: { $0.precipitation < wet }) {
            return "\(start) until \(f.time(slots[stop].time)), \(peak) at most"
        }
        return "\(start), lasting beyond three hours, \(peak) at most"
    }

    static func hour(_ h: Forecast.Hour, in f: Forecast, units: Units, isNow: Bool) -> String {
        var parts = [isNow ? "Now" : f.time(h.time), h.condition.name.lowercased(), units.temp(h.temperature)]
        if h.precipitationProbability >= 20 { parts.append("\(h.precipitationProbability)% chance of rain") }
        return parts.joined(separator: ", ")
    }

    static func sun(_ time: Date, rising: Bool, in f: Forecast) -> String {
        "\(rising ? "Sunrise" : "Sunset") at \(f.time(time))"
    }

    static func day(_ d: Forecast.Day, name: String, units: Units) -> String {
        var parts = [name, d.condition.name.lowercased(), "low \(units.temp(d.low))", "high \(units.temp(d.high))"]
        if d.precipitationProbability >= 20 { parts.append("\(d.precipitationProbability)% chance of rain") }
        return parts.joined(separator: ", ")
    }
}

/// Text that grows with the reader's text size, up to a limit the layout can carry.
enum TypeScale {
    static let maxFactor: CGFloat = 1.6

    static func scaled(_ size: CGFloat, traits: UITraitCollection? = nil) -> CGFloat {
        let metrics = UIFontMetrics(forTextStyle: .body)
        let s = traits.map { metrics.scaledValue(for: size, compatibleWith: $0) } ?? metrics.scaledValue(for: size)
        return min(s, size * maxFactor)
    }
}
