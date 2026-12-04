import Foundation
import SwiftUI
import Testing
@testable import Atlas

struct AlmanacTests {
    private let utc = TimeZone(identifier: "UTC")!

    @Test func amsterdamInDecemberAndJune() {
        // Almanac values: about 7 h 41 m at the winter solstice (08:48 to 16:29), 16 h 50 m at the summer one.
        let winter = Almanac.dayLength(latitude: 52.37, on: Fixtures.date("2026-12-21 12:00", utc))
        let summer = Almanac.dayLength(latitude: 52.37, on: Fixtures.date("2026-06-21 12:00", utc))
        #expect(abs(winter - 7.68) < 0.05)
        #expect(abs(summer - 16.8) < 0.15)
    }

    @Test func equatorIsAboutTwelveHoursAllYear() {
        for month in ["03", "06", "09", "12"] {
            #expect(abs(Almanac.dayLength(latitude: 0, on: Fixtures.date("2026-\(month)-15 12:00", utc)) - 12.1) < 0.1)
        }
    }

    @Test func polarNightAndMidnightSun() {
        let december = Fixtures.date("2026-12-21 12:00", utc)
        #expect(Almanac.dayLength(latitude: 78.2, on: december) == 0)       // Longyearbyen
        #expect(Almanac.dayLength(latitude: -77.8, on: december) == 24)     // McMurdo
        #expect(Almanac.change(latitude: 78.2, on: december) == "The sun stays below the horizon")
        #expect(Almanac.change(latitude: -77.8, on: december) == "The sun stays up all day")
    }

    @Test func daysShortenInAutumnAndLengthenInSpring() {
        #expect(Almanac.change(latitude: 52.37, on: Fixtures.date("2026-10-15 12:00", utc))?.hasSuffix("shorter than yesterday") == true)
        #expect(Almanac.change(latitude: 52.37, on: Fixtures.date("2026-03-15 12:00", utc))?.hasSuffix("longer than yesterday") == true)
        #expect(Almanac.change(latitude: 52.37, on: Fixtures.date("2026-10-15 12:00", utc)) == "4 min shorter than yesterday")
    }

    @Test func durations() {
        #expect(Almanac.duration(hours: 7.87) == "7 h 52 m")
        #expect(Almanac.duration(hours: 24) == "24 h 0 m")
    }

    // Published phases for 2026 (UTC): full moon 24 Nov 14:53, new moon 9 Dec 00:52, full moon 24 Dec 01:28.
    @Test func phasesMatchThePublishedDates() {
        #expect(Almanac.phase(at: Fixtures.date("2026-11-24 15:00", utc)) == .full)
        #expect(Almanac.phase(at: Fixtures.date("2026-12-09 01:00", utc)) == .new)
        #expect(Almanac.phase(at: Fixtures.date("2026-12-24 01:00", utc)) == .full)
        #expect(Almanac.phase(at: Fixtures.date("2026-12-04 12:00", utc)) == .waningCrescent)
        #expect(Almanac.phase(at: Fixtures.date("2026-12-14 12:00", utc)) == .waxingCrescent)
    }

    @Test func nextFullAndNewMoonFallOnTheRightDay() {
        let now = Fixtures.date("2026-12-05 00:00", utc)
        let full = Almanac.nextFullMoon(after: now), new = Almanac.nextNewMoon(after: now)
        #expect(abs(full.timeIntervalSince(Fixtures.date("2026-12-24 01:28", utc))) < 18 * 3600)
        #expect(abs(new.timeIntervalSince(Fixtures.date("2026-12-09 00:52", utc))) < 18 * 3600)
        #expect(new < full)
    }

    @Test func moonDatesAreWrittenInThePlacesTimeZone() {
        let f = Fixtures.forecast()
        #expect(f.weekday(Fixtures.date("2026-12-23 23:30", utc)) == "Thu 24 Dec")   // already the 24th in Amsterdam
    }

    @Test func theLitPartGrowsWithTheMoon() {
        func area(_ k: Double) -> Double {
            let p = MoonView.litPath(center: .init(x: 50, y: 50), radius: 50, illumination: k, rightSide: true)
            var n = 0
            for x in stride(from: 0.5, to: 100, by: 1) { for y in stride(from: 0.5, to: 100, by: 1) where p.contains(.init(x: x, y: y)) { n += 1 } }
            return Double(n) / (Double.pi * 2500)
        }
        #expect(area(0.02) < 0.06)
        #expect(abs(area(0.5) - 0.5) < 0.03)
        #expect(abs(area(0.75) - 0.75) < 0.05)
        #expect(area(0.99) > 0.95)
        // Waxing is lit on the right.
        let half = MoonView.litPath(center: .init(x: 50, y: 50), radius: 50, illumination: 0.5, rightSide: true)
        #expect(half.contains(.init(x: 80, y: 50)) && !half.contains(.init(x: 20, y: 50)))
    }

    @Test func illuminationRunsFromDarkToFull() {
        #expect(Almanac.illumination(at: Fixtures.date("2026-12-09 01:00", utc)) < 0.03)
        #expect(Almanac.illumination(at: Fixtures.date("2026-12-24 01:00", utc)) > 0.97)
        #expect(Almanac.isWaxing(at: Fixtures.date("2026-12-14 12:00", utc)))
        #expect(!Almanac.isWaxing(at: Fixtures.date("2026-12-04 12:00", utc)))
    }
}
