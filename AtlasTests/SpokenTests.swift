import Foundation
import Testing
import UIKit
@testable import Atlas

struct SpokenTests {
    @Test func dryNowcast() {
        #expect(Spoken.nowcast(Fixtures.forecast()) == "Dry for the next three hours")
    }

    @Test func rainThatStartsAndStops() {
        // Slots are 15 minutes apart from 12:00.
        let f = Fixtures.forecast(nowcast: [0, 0, 0.1, 0.5, 0.3, 0, 0, 0, 0, 0, 0, 0])
        #expect(Spoken.nowcast(f) == "Rain from 12:30 until 13:15, moderate at most")
    }

    @Test func rainNowThatKeepsGoing() {
        let f = Fixtures.forecast(nowcast: Array(repeating: 1.0, count: 12))
        #expect(Spoken.nowcast(f) == "Rain now, lasting beyond three hours, heavy at most")
    }

    @Test func hoursAndDaysReadAsSentences() {
        let f = Fixtures.forecast(hourly: [(61, 55), (3, 5)])
        #expect(Spoken.hour(f.hours[0], in: f, units: .metric, isNow: true) == "Now, light rain, 6°, 55% chance of rain")
        #expect(Spoken.hour(f.hours[1], in: f, units: .metric, isNow: false) == "13:00, cloudy, 6°")
        #expect(Spoken.day(f.days[0], name: "Today", units: .imperial) == "Today, cloudy, low 36°, high 48°")
    }

    @Test(arguments: [(0.1, "light"), (0.5, "moderate"), (2.0, "heavy")])
    func intensities(mm: Double, word: String) {
        #expect(Spoken.intensity(mm) == word)
    }
}

struct TypeScaleTests {
    @Test func defaultSizeIsUnchanged() {
        let t = UITraitCollection(preferredContentSizeCategory: .large)
        #expect(abs(TypeScale.scaled(16, traits: t) - 16) < 0.01)
    }

    @Test func growsWithTheReadersSizeButNotPastTheLimit() {
        let xl = TypeScale.scaled(16, traits: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        #expect(xl > 16 && xl < 16 * TypeScale.maxFactor)
        let huge = TypeScale.scaled(16, traits: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))
        #expect(huge == 16 * TypeScale.maxFactor)
        #expect(TypeScale.scaled(16, traits: UITraitCollection(preferredContentSizeCategory: .small)) < 16)
    }
}
