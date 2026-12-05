import CoreGraphics
import Foundation

/// Where the sun is, and how high it stands anywhere on earth. Accurate to a fraction of a degree,
/// plenty for shading the night side of the globe.
enum Sun {
    /// The point on earth where the sun is straight overhead.
    static func subsolarPoint(at date: Date) -> (latitude: Double, longitude: Double) {
        let d = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0   // days since J2000
        let g = rad(357.529 + 0.98560028 * d)                                 // mean anomaly
        let q = 280.459 + 0.98564736 * d                                       // mean longitude
        let l = rad(q + 1.915 * sin(g) + 0.020 * sin(2 * g))                  // ecliptic longitude
        let e = rad(23.439 - 0.00000036 * d)                                   // obliquity
        let ra = atan2(cos(e) * sin(l), cos(l))
        let dec = asin(sin(e) * sin(l))
        let gmst = rad(280.46061837 + 360.98564736629 * d)
        return (deg(dec), wrap(deg(ra - gmst)))
    }

    /// The sun's height above the horizon, in degrees (negative at night).
    static func elevation(latitude: Double, longitude: Double, at date: Date) -> Double {
        elevation(latitude: latitude, longitude: longitude, sun: subsolarPoint(at: date))
    }

    static func elevation(latitude: Double, longitude: Double, sun: (latitude: Double, longitude: Double)) -> Double {
        let p = rad(latitude), s = rad(sun.latitude), h = rad(longitude - sun.longitude)
        return deg(asin(max(-1, min(1, sin(p) * sin(s) + cos(p) * cos(s) * cos(h)))))
    }

    /// How dark the night shading is for a given sun elevation: 0 in daylight, 1 once the sun is
    /// 12° below the horizon (nautical dusk), easing through twilight.
    static func darkness(elevation: Double) -> Double {
        1 - smoothstep(-12, 0.8, elevation)
    }

    /// An equirectangular texture of the night side: transparent by day, a deep wash by night.
    static func nightTexture(at date: Date, dark: Bool, width: Int = 720) -> CGImage? {
        let height = width / 2
        let sun = subsolarPoint(at: date)
        var out = Raster(width: width, height: height)
        // Night ink: a deep blue on the paper globe, near-black on the dark one.
        let (r, g, b): (Double, Double, Double) = dark ? (4, 8, 16) : (22, 38, 62)
        let strength = dark ? 0.55 : 0.36
        // The sun's height is sin(lat)·sin(sun) + cos(lat)·cos(sun)·cos(hour angle): the latitude terms
        // change by row and the hour angle by column, so work them out once each instead of per pixel.
        let s = rad(sun.latitude), sinS = sin(s), cosS = cos(s)
        let cosH = (0..<width).map { cos(rad(out.longitude($0) - sun.longitude)) }
        for y in 0..<height {
            let p = rad(out.latitude(y))
            let a0 = sin(p) * sinS, a1 = cos(p) * cosS
            // Whole rows deep in daylight or night need no per-pixel work at all.
            let lowest = deg(asin(max(-1, min(1, a0 - abs(a1))))), highest = deg(asin(max(-1, min(1, a0 + abs(a1)))))
            if darkness(elevation: lowest) <= 0.004 { continue }
            if darkness(elevation: highest) >= 1 {
                for x in 0..<width { out.set(x, y, r, g, b, alpha: strength) }
                continue
            }
            for x in 0..<width {
                let a = darkness(elevation: deg(asin(max(-1, min(1, a0 + a1 * cosH[x])))))
                if a > 0.004 { out.set(x, y, r, g, b, alpha: a * strength) }
            }
        }
        return out.makeImage()
    }

    private static func rad(_ d: Double) -> Double { d * .pi / 180 }
    private static func deg(_ r: Double) -> Double { r * 180 / .pi }
    private static func wrap(_ lon: Double) -> Double {
        var l = lon.truncatingRemainder(dividingBy: 360)
        if l > 180 { l -= 360 } else if l < -180 { l += 360 }
        return l
    }
}
