import SwiftUI
import Foundation
import Testing
@testable import Atlas

/// The next-24-hours strip with the sun's rising and setting placed among the hours.
struct StripTests {
    private func forecast(timelineFrom start: Date, hours: Int = 48, sunrise: [String], sunset: [String]) -> Forecast {
        let timeline = (0..<hours).map {
            Forecast.Hour(time: start.addingTimeInterval(Double($0) * 3600), temperature: 5,
                          condition: WeatherCondition(code: 3, isDay: true), precipitationProbability: 0)
        }
        let days = zip(sunrise, sunset).enumerated().map { i, s in
            Forecast.Day(date: start.addingTimeInterval(Double(i) * 86400), high: 8, low: 2,
                         condition: WeatherCondition(code: 3, isDay: true), precipitationProbability: 0,
                         sunrise: Fixtures.date(s.0), sunset: Fixtures.date(s.1), uvMax: nil)
        }
        return Forecast(fetchedAt: start, timeZone: Fixtures.amsterdam, current: Fixtures.current, nowcast: [],
                        hours: Array(timeline.prefix(25)), days: days, timeline: timeline)
    }

    @Test func placesSunsetAndSunriseBetweenTheHours() {
        let f = forecast(timelineFrom: Fixtures.date("2026-12-04 00:00"),
                         sunrise: ["2026-12-04 08:35", "2026-12-05 08:36"], sunset: ["2026-12-04 16:28", "2026-12-05 16:28"])
        let strip = f.strip(now: Fixtures.date("2026-12-04 14:10"))
        // 25 hours from 14:00, plus today's sunset and tomorrow's sunrise.
        #expect(strip.count == 27)
        guard case .hour(let first) = strip.first else { Issue.record("starts with an hour"); return }
        #expect(first.time == Fixtures.date("2026-12-04 14:00"))
        let suns = strip.enumerated().compactMap { i, item -> (Int, Bool)? in
            if case .sun(_, let rising) = item { return (i, rising) } else { return nil }
        }
        #expect(suns.map(\.1) == [false, true])
        // Sunset at 16:28 comes right after the 16:00 hour; sunrise at 08:36 right after 08:00 the next day.
        #expect(strip[suns[0].0 - 1].time == Fixtures.date("2026-12-04 16:00"))
        #expect(strip[suns[1].0 - 1].time == Fixtures.date("2026-12-05 08:00"))
        #expect(zip(strip, strip.dropFirst()).allSatisfy { $0.time <= $1.time })
    }

    @Test func leavesOutWhatHasAlreadyHappened() {
        let f = forecast(timelineFrom: Fixtures.date("2026-12-04 00:00"),
                         sunrise: ["2026-12-04 08:35", "2026-12-05 08:36"], sunset: ["2026-12-04 16:28", "2026-12-05 16:28"])
        // At 16:40 the 16:00 hour still shows as now, but today's sunset is past; the strip runs to 16:00
        // tomorrow, so only tomorrow's sunrise falls inside it.
        let strip = f.strip(now: Fixtures.date("2026-12-04 16:40"))
        let suns = strip.compactMap { item -> Date? in if case .sun(let t, _) = item { return t } else { return nil } }
        #expect(suns == [Fixtures.date("2026-12-05 08:36")])
    }

    @Test func noSunWithoutSunTimes() {
        let f = Fixtures.forecast()
        #expect(f.strip(now: Fixtures.date("2026-12-04 12:00")).allSatisfy { if case .hour = $0 { return true } else { return false } })
    }

    @Test func upcomingHoursStartAtThePresentHour() {
        let f = forecast(timelineFrom: Fixtures.date("2026-12-04 00:00"), sunrise: [], sunset: [])
        let hours = f.upcomingHours(now: Fixtures.date("2026-12-04 10:59"))
        #expect(hours.count == 25)
        #expect(hours.first?.time == Fixtures.date("2026-12-04 10:00"))
        // Near the end of the timeline there are fewer than a day's hours left.
        #expect(f.upcomingHours(now: Fixtures.date("2026-12-05 22:30")).count == 2)
        #expect(f.upcomingHours(now: Fixtures.date("2026-12-07 00:00")).isEmpty)
    }

    @Test func spokenSun() {
        let f = Fixtures.forecast()
        #expect(Spoken.sun(Fixtures.date("2026-12-04 08:35"), rising: true, in: f) == "Sunrise at 08:35")
        #expect(Spoken.sun(Fixtures.date("2026-12-04 16:28"), rising: false, in: f) == "Sunset at 16:28")
    }
}

/// Shared date formatters give the same text as fresh ones, in each place's own time zone.
struct FormatterTests {
    @Test func reusesOneFormatterPerFormatAndZone() {
        let a = Formatters.date("HH:mm", timeZone: Fixtures.amsterdam, locale: "en_GB")
        let b = Formatters.date("HH:mm", timeZone: Fixtures.amsterdam, locale: "en_GB")
        #expect(a === b)
        let tokyo = Formatters.date("HH:mm", timeZone: TimeZone(identifier: "Asia/Tokyo")!, locale: "en_GB")
        #expect(a !== tokyo)
        let t = Fixtures.date("2026-12-04 08:35")
        #expect(a.string(from: t) == "08:35")
        #expect(tokyo.string(from: t) == "16:35")
    }

    @Test func forecastTimesAndDays() {
        let f = Fixtures.forecast()
        #expect(f.time(Fixtures.date("2026-12-04 07:05")) == "07:05")
        #expect(f.weekday(Fixtures.date("2026-12-09 12:00")) == "Wed 9 Dec")
        #expect(f.dayName(f.days[0], index: 0) == "Today")
        #expect(f.dayName(f.days[1], index: 1) == "Tomorrow")
        let later = Forecast.Day(date: Fixtures.date("2026-12-07 00:00"), high: 1, low: 0, condition: WeatherCondition(code: 3, isDay: true),
                                 precipitationProbability: 0, sunrise: nil, sunset: nil, uvMax: nil)
        #expect(f.dayName(later, index: 3) == "Monday")
    }

    @Test func calendarsKeepTheirZone() {
        #expect(Formatters.calendar(Fixtures.amsterdam).timeZone == Fixtures.amsterdam)
        #expect(Formatters.calendar(.gmt).timeZone == .gmt)
    }
}

struct TemperatureCurveTests {
    @Test func warmestSitsHighestAndColdestLowest() {
        let ys = TemperatureCurve.heights([4, 10, 7], top: 100, height: 20)
        #expect(ys[1] < ys[2] && ys[2] < ys[0])
        #expect(ys.allSatisfy { $0 >= 100 && $0 <= 120 })
        #expect(abs(ys[1] - 102) < 1e-9 && abs(ys[0] - 118) < 1e-9)   // the full swing uses the row
    }

    @Test func aFlatDayStaysNearTheMiddle() {
        let ys = TemperatureCurve.heights([6, 6.4, 6], top: 0, height: 20)
        #expect(ys.allSatisfy { abs($0 - 10) < 1.5 })
    }

    @Test func noHoursNoLine() {
        #expect(TemperatureCurve.heights([], top: 0, height: 16).isEmpty)
        #expect(TemperatureCurve.path(through: []).isEmpty)
    }

    @Test func lineStaysBetweenItsPoints() {
        let pts = [CGPoint(x: 0, y: 10), CGPoint(x: 50, y: 2), CGPoint(x: 100, y: 14)]
        let box = TemperatureCurve.path(through: pts).boundingRect
        #expect(box.minY >= 2 - 1e-9 && box.maxY <= 14 + 1e-9)   // no overshoot above or below
        #expect(box.minX == 0 && box.maxX == 100)
    }
}
