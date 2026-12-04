import Foundation
import Testing
@testable import Atlas

struct SunTests {
    private func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func overheadAtTheEquatorAtTheMarchEquinoxNoon() {
        // 2026-03-20 ~12:07 UTC: the sun crosses the equator near the Greenwich meridian.
        let p = Sun.subsolarPoint(at: date("2026-03-20T12:07:00Z"))
        #expect(abs(p.latitude) < 0.5)
        #expect(abs(p.longitude) < 3)
    }

    @Test func overTheTropicOfCancerInJune() {
        let p = Sun.subsolarPoint(at: date("2026-06-21T12:00:00Z"))
        #expect(abs(p.latitude - 23.44) < 0.2)
    }

    @Test func overTheTropicOfCapricornInDecember() {
        let p = Sun.subsolarPoint(at: date("2026-12-21T12:00:00Z"))
        #expect(abs(p.latitude + 23.44) < 0.2)
    }

    @Test func movesWestFifteenDegreesAnHour() {
        let a = Sun.subsolarPoint(at: date("2026-05-01T10:00:00Z"))
        let b = Sun.subsolarPoint(at: date("2026-05-01T11:00:00Z"))
        var d = b.longitude - a.longitude
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        #expect(abs(d + 15) < 0.1)
    }

    @Test func dayAndNightInAmsterdam() {
        // Midday in winter: the sun is up but low. Midnight: well below the horizon.
        let noon = Sun.elevation(latitude: 52.37, longitude: 4.90, at: date("2026-12-04T11:40:00Z"))
        let midnight = Sun.elevation(latitude: 52.37, longitude: 4.90, at: date("2026-12-04T23:40:00Z"))
        #expect(noon > 12 && noon < 16)
        #expect(midnight < -50)
    }

    @Test func darknessEasesThroughTwilight() {
        #expect(Sun.darkness(elevation: 20) == 0)
        #expect(Sun.darkness(elevation: -20) == 1)
        let dusk = Sun.darkness(elevation: -5)
        #expect(dusk > 0.2 && dusk < 0.8)
        #expect(Sun.darkness(elevation: -2) < Sun.darkness(elevation: -8))
    }

    @Test func nightTextureIsClearUnderTheSunAndDarkOpposite() throws {
        let when = date("2026-06-21T12:00:00Z")
        let image = try #require(Sun.nightTexture(at: when, dark: false, width: 360))
        #expect(image.width == 360 && image.height == 180)
        let bytes = try #require(image.dataProvider?.data as Data?)
        let sun = Sun.subsolarPoint(at: when)
        func alpha(_ lat: Double, _ lon: Double) -> Double {
            var l = lon; if l > 180 { l -= 360 } else if l < -180 { l += 360 }
            let x = min(Int((l + 180) / 360 * 360), 359), y = min(Int((90 - lat) / 180 * 180), 179)
            return Double(bytes[y * image.bytesPerRow + x * 4 + 3]) / 255
        }
        #expect(alpha(sun.latitude, sun.longitude) < 0.01)
        #expect(alpha(-sun.latitude, sun.longitude + 180) > 0.2)
    }
}
