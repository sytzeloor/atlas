import CoreGraphics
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

/// The night texture worked out by rows and columns matches working out every pixel on its own.
struct NightTextureTests {
    private func pixels(_ image: CGImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: image.width * image.height * 4)
        px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return px
    }

    /// The straightforward version: the sun's elevation for every pixel.
    private func reference(at date: Date, dark: Bool, width: Int) -> CGImage? {
        let sun = Sun.subsolarPoint(at: date)
        var out = Raster(width: width, height: width / 2)
        let (r, g, b): (Double, Double, Double) = dark ? (4, 8, 16) : (22, 38, 62)
        let strength = dark ? 0.55 : 0.36
        for y in 0..<(width / 2) {
            for x in 0..<width {
                let a = Sun.darkness(elevation: Sun.elevation(latitude: out.latitude(y), longitude: out.longitude(x), sun: sun))
                if a > 0.004 { out.set(x, y, r, g, b, alpha: a * strength) }
            }
        }
        return out.makeImage()
    }

    @Test(arguments: ["2026-03-20T12:07:00Z", "2026-06-21T03:00:00Z", "2026-12-04T22:30:00Z"])
    func matchesThePerPixelSum(_ when: String) throws {
        let date = ISO8601DateFormatter().date(from: when)!
        for dark in [false, true] {
            let fast = try #require(Sun.nightTexture(at: date, dark: dark, width: 360))
            let slow = try #require(reference(at: date, dark: dark, width: 360))
            let a = pixels(fast), b = pixels(slow)
            let worst = zip(a, b).map { abs(Int($0) - Int($1)) }.max() ?? 0
            #expect(worst <= 1)
        }
    }
}
