import CoreGraphics
import Foundation

enum GlobeLayer: String, CaseIterable, Identifiable {
    case clouds, rain, temperature, wind
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clouds: return "Clouds"
        case .rain: return "Rain"
        case .temperature: return "Temperature"
        case .wind: return "Wind"
        }
    }
    /// How long a fetched layer stays fresh.
    var lifetime: TimeInterval {
        switch self {
        case .clouds: return 10 * 60
        case .rain: return 30 * 60
        case .temperature, .wind: return 60 * 60
        }
    }
}

/// Builds transparent equirectangular overlay textures for the globe.
///
/// Clouds: geostationary infrared, every 10 minutes, day and night.
///   NASA GIBS (GOES-East, GOES-West, Himawari) for the Americas, Pacific and Asia,
///   EUMETSAT Meteosat 0° for Europe and Africa.
/// Rain: NASA GIBS IMERG 30-minute precipitation estimate (a few hours behind real time).
/// Temperature: Open-Meteo, a 15° grid of current temperatures, interpolated.
/// Wind: Open-Meteo, a 10° grid of current wind, drawn as a speed wash with streaks along the flow.
enum Overlays {
    static let width = 2048, height = 1024

    static func wms(_ base: String, layers: String, size: (Int, Int), region r: BaseMap.Region = .world, time: Date? = nil) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = [
            .init(name: "SERVICE", value: "WMS"), .init(name: "REQUEST", value: "GetMap"), .init(name: "VERSION", value: "1.1.1"),
            .init(name: "LAYERS", value: layers), .init(name: "STYLES", value: ""), .init(name: "SRS", value: "EPSG:4326"),
            .init(name: "BBOX", value: "\(r.west),\(r.south),\(r.east),\(r.north)"), .init(name: "WIDTH", value: "\(size.0)"), .init(name: "HEIGHT", value: "\(size.1)"),
            .init(name: "FORMAT", value: "image/png"), .init(name: "TRANSPARENT", value: "TRUE"),
        ]
        if let time { c.queryItems!.append(.init(name: "TIME", value: timeFormat.string(from: time))) }
        return c.url!
    }

    static let timeFormat: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()

    /// Remembers Meteosat's newest scan time for a few minutes, so close-zoom patches don't each ask.
    actor MeteosatClock {
        static let shared = MeteosatClock()
        private var value: (time: Date, at: Date)?
        func cached(now: Date = .now) -> Date? {
            guard let value, now.timeIntervalSince(value.at) < 5 * 60 else { return nil }
            return value.time
        }
        func store(_ time: Date, now: Date = .now) { value = (time, now) }
    }

    /// Raised when a past frame came back without data (IMERG before it has caught up).
    struct EmptyFrame: Error {}

    private static func fetch(_ url: URL, attempts: Int = 3) async throws -> Data {
        var lastError: Error = OpenMeteo.Failure.badResponse
        for attempt in 0..<attempts {
            do {
                var request = URLRequest(url: url); request.timeoutInterval = 25
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw OpenMeteo.Failure.badResponse }
                return data
            } catch {
                lastError = error
                if Task.isCancelled { break }
                try? await Task.sleep(for: .seconds(Double(attempt + 1)))
            }
        }
        throw lastError
    }

    // MARK: Clouds

    /// Pixel size for a close-zoom patch: about 2 km per pixel at the closest zoom, the satellites' own resolution.
    static let patchSize = (1024, 1024)

    /// Clouds for the whole world, or for one region at close zoom.
    static let meteosatURL = "https://view.eumetsat.int/geoserver/wms"

    /// When the newest Meteosat scan was taken; it trails real time by over an hour.
    ///
    /// Meteosat must always be asked for by time: without one, EUMETSAT's server answers with a
    /// stale picture that does not match the other satellites.
    static func meteosatLatest() async -> Date? {
        if let cached = await MeteosatClock.shared.cached() { return cached }
        guard let data = try? await fetch(URL(string: "https://view.eumetsat.int/geoserver/msg_fes/ir108/wms?SERVICE=WMS&REQUEST=GetCapabilities&VERSION=1.3.0")!),
              let xml = String(data: data, encoding: .utf8),
              let latest = latestTime(inCapabilities: xml) else { return nil }
        await MeteosatClock.shared.store(latest)
        return latest
    }

    /// The Meteosat time to ask for: the newest scan, or a guess at it from its usual delay.
    static func meteosatTime(for time: Date?, now: Date = .now) async -> Date {
        if let time { return time }
        if let latest = await meteosatLatest() { return latest }
        return TimeLapse.floor(now.addingTimeInterval(-90 * 60), to: 15 * 60)
    }

    /// The default of the time dimension in a WMS capabilities document.
    static func latestTime(inCapabilities xml: String) -> Date? {
        guard let dim = xml.range(of: #"<Dimension[^>]*name="time"[^>]*>"#, options: .regularExpression),
              let def = xml[dim].range(of: #"default="[^"]+""#, options: .regularExpression) else { return nil }
        let value = xml[def].dropFirst(9).dropLast()
        let f = ISO8601DateFormatter()
        f.formatOptions = value.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f.date(from: String(value))
    }

    static func clouds(dark: Bool = false, region: BaseMap.Region = .world, size: (Int, Int) = (width, height),
                       time: Date? = nil) async throws -> CGImage {
        let (width, height) = size
        async let gibsData = fetch(wms("https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi",
                                       layers: "GOES-East_ABI_Band13_Clean_Infrared,GOES-West_ABI_Band13_Clean_Infrared,Himawari_AHI_Band13_Clean_Infrared",
                                       size: size, region: region, time: time))
        let eumTime = await meteosatTime(for: time)
        async let eumData = fetch(wms(meteosatURL, layers: "msg_fes:ir108", size: size, region: region, time: eumTime))
        let g = try await gibsData
        let e = try? await eumData   // Europe and Africa are optional; the rest still works without them.

        return try await Task.detached(priority: .userInitiated) {
            guard let gibs = Raster(data: g, width: width, height: height, region: region) else { throw OpenMeteo.Failure.badResponse }
            let eum = e.flatMap { Raster(data: $0, width: width, height: height, region: region) }
            var out = Raster(width: width, height: height, region: region)
            // Cloud cover before polar fading, or nil where no satellite sees.
            var cover = [Double?](repeating: nil, count: width * height)
            for y in 0..<height {
                let lat = out.latitude(y)
                for x in 0..<width {
                    let lon = out.longitude(x)
                    // Meteosat inside ±60°, GIBS outside ±72°, cross-faded in between so there is no seam.
                    // Past 72° Meteosat still fills the gaps the other satellites leave in the far north.
                    var eumA: Double?
                    if let eum, abs(lon) < 100, abs(lat) < 78 {
                        let p = eum.pixel(x, y)
                        // Taper toward the edge of the disc's useful view, so clouds thin out instead of stopping at a line.
                        if p.a > 0.5 { eumA = smoothstep(0.30, 0.70, (p.r + p.g + p.b) / 765) * (1 - smoothstep(68, 78, abs(lat))) }
                    }
                    let eumWeight = eumA == nil ? 0 : 1 - smoothstep(60, 72, abs(lon))
                    var gibsA = 0.0
                    if eumWeight < 1 {
                        let p = gibs.pixel(x, y)
                        if p.a <= 0.5 && eumA == nil { continue }   // no satellite sees here
                        if p.a > 0.5 {
                            let mx = max(p.r, p.g, p.b), mn = min(p.r, p.g, p.b)
                            if mx - mn > 45 {
                                // GIBS colours cold scenes. Blues are cold, but frozen winter ground is that
                                // cold too, so blues count as partial cloud and fade toward the poles.
                                // Green through red are the coldest, highest cloud tops.
                                let h = Overlays.hue(p.r, p.g, p.b)
                                if h > 165 && h < 290 {
                                    gibsA = 0.55 * (abs(lat) > 45 ? max(0.15, 1 - (abs(lat) - 45) / 25) : 1)
                                } else {
                                    gibsA = 1
                                }
                            } else {
                                // Grey: brighter is colder, so more likely cloud.
                                gibsA = smoothstep(0.55, 0.78, (p.r + p.g + p.b) / 765)
                            }
                        } else if let eumA {
                            gibsA = eumA   // GIBS has no data here; keep Meteosat.
                        }
                    }
                    cover[y * width + x] = (eumA ?? 0) * eumWeight + gibsA * (1 - eumWeight)
                }
            }
            // Between the satellites' views, far north and south, there are wedges no one sees.
            // Bridge them from the cloud on either side so they don't show as bare ground.
            let maxGap = Int(Double(width) * 45 / (region.east - region.west))   // pixels in 45° of longitude
            Overlays.bridgeGaps(&cover, width: width, height: height, wraps: region == .world, maxGap: maxGap)
            for y in 0..<height {
                let lat = out.latitude(y)
                // Cold ground near the poles looks like cloud in infrared; fade it.
                let polar = abs(lat) > 60 ? max(0.25, 1 - (abs(lat) - 60) / 25) : 1
                for x in 0..<width {
                    guard var a = cover[y * width + x] else { continue }
                    a *= polar
                    // On the dark globe thin haze and coverage edges show as grey veils: keep only real cloud.
                    if dark { a = smoothstep(0.45, 1.0, a) }
                    if a > 0.02 {
                        let shade = 253 - a * 14
                        out.set(x, y, shade, shade + 1, shade + 2, alpha: a * 0.9)
                    }
                }
            }
            guard let image = out.makeImage() else { throw OpenMeteo.Failure.badResponse }
            return image
        }.value
    }

    /// Fills each row's runs of missing values that have data on both sides, easing from one side to
    /// the other. Runs longer than `maxGap`, runs that touch the edge of a row that doesn't wrap, and
    /// rows with no data stay empty.
    static func bridgeGaps(_ values: inout [Double?], width: Int, height: Int, wraps: Bool, maxGap: Int = .max) {
        for y in 0..<height {
            let row = y * width
            guard let anchor = (0..<width).first(where: { values[row + $0] != nil }) else { continue }
            // Walk the row once, starting just after a known value so a wrapped run is seen whole.
            let span = wraps ? width : width - anchor
            var last = anchor, offset = 1
            while offset < span {
                let x = (anchor + offset) % width
                if values[row + x] != nil { last = x; offset += 1; continue }
                // A gap starts at x; find where it ends.
                var length = 0
                while offset + length < span, values[row + (anchor + offset + length) % width] == nil { length += 1 }
                if length <= maxGap, offset + length < span || wraps {
                    let next = (anchor + offset + length) % width
                    let a = values[row + last]!, b = values[row + next]!
                    for i in 0..<length {
                        let t = Double(i + 1) / Double(length + 1)
                        values[row + (anchor + offset + i) % width] = a + (b - a) * (t * t * (3 - 2 * t))
                    }
                }
                offset += length
            }
        }
    }

    // MARK: Rain

    /// Rain for the whole world, or for one region at close zoom.
    static func rain(dark: Bool = false, region: BaseMap.Region = .world, size: (Int, Int) = (width, height), time: Date? = nil) async throws -> CGImage {
        let (width, height) = size
        let data = try await fetch(wms("https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi",
                                       layers: "IMERG_Precipitation_Rate_30min", size: size, region: region, time: time))
        return try await Task.detached(priority: .userInitiated) {
            guard let src = Raster(data: data, width: width, height: height, region: region) else { throw OpenMeteo.Failure.badResponse }
            // Somewhere on earth it is always raining; a frame with none has not been made yet.
            if time != nil, region == .world, !src.hasData { throw EmptyFrame() }
            var out = Raster(width: width, height: height, region: region)
            for y in 0..<height {
                for x in 0..<width {
                    let p = src.pixel(x, y)
                    guard p.a > 0.2 else { continue }
                    let h = Overlays.hue(p.r, p.g, p.b)
                    if h > 165 && h < 300 {
                        // IMERG draws frozen precipitation in blues: show it as pale lavender snow.
                        out.set(x, y, 0xD3, 0xD6, 0xEE, alpha: 0.85 * p.a)
                    } else {
                        // Green (light) through yellow to red (heavy).
                        let intensity = min(max(1 - (h > 300 ? 0 : h) / 135, 0.08), 1)
                        let c = (dark ? Ramp.rainOnDark : Ramp.rain).rgb(intensity)
                        out.set(x, y, c.0, c.1, c.2, alpha: (dark ? 0.7 + 0.25 * intensity : 0.55 + 0.35 * intensity) * p.a)
                    }
                }
            }
            guard let image = out.makeImage() else { throw OpenMeteo.Failure.badResponse }
            return image
        }.value
    }

    fileprivate static func hue(_ r: Double, _ g: Double, _ b: Double) -> Double {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        guard d > 0 else { return 0 }
        var h: Double
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }

    // MARK: Temperature

    /// How old a kept grid may be and still stand in when Open-Meteo can't be reached.
    static let staleGridLimit: TimeInterval = 24 * 3600

    /// The world temperature layer, and when its grid was fetched (older when Open-Meteo is unreachable).
    static func temperature(landMask: [UInt8]?, cache: GridCache = .standard) async throws -> (image: CGImage, at: Date) {
        let (grid, at) = try await cache.dated("temperature", maxAge: GlobeLayer.temperature.lifetime, staleUpTo: staleGridLimit,
                                               fetch: OpenMeteo.temperatureGridData, parse: OpenMeteo.parseGrid)
        let image: CGImage = try await Task.detached(priority: .userInitiated) {
            let w = BaseMap.Result.maskWidth, h = BaseMap.Result.maskHeight
            var out = Raster(width: w, height: h)
            // The grid stops at ±75°. Beyond it, ease toward the average of the last row,
            // or every meridian would carry its own value up to the pole and draw a pinwheel.
            let north = grid.values.last ?? [], south = grid.values.first ?? []
            let northMean = north.reduce(0, +) / Double(max(north.count, 1))
            let southMean = south.reduce(0, +) / Double(max(south.count, 1))
            for y in 0..<h {
                for x in 0..<w {
                    let lat = out.latitude(y), lon = out.longitude(x)
                    let k = smoothstep(70, 88, abs(lat))
                    let t = grid.sample(lat: lat, lon: lon) * (1 - k) + (lat > 0 ? northMean : southMean) * k
                    let c = Ramp.temperature.rgb(t)
                    let onLand = (landMask?[y * w + x] ?? 0) > 127
                    out.set(x, y, c.0, c.1, c.2, alpha: onLand ? 0.62 : 0.30)
                }
            }
            guard let image = out.makeImage() else { throw OpenMeteo.Failure.badResponse }
            return image
        }.value
        return (image, at)
    }

    /// Close-zoom temperature from a local field, tinted like the world layer and masked by the
    /// coastline drawn at the patch's own scale. `region` is the area drawn; by default all the field covers.
    static func temperaturePatch(_ f: LocalField, region: BaseMap.Region? = nil, size: Int = 512) -> CGImage? {
        let r = region ?? f.region
        var out = Raster(width: size, height: size, region: r)
        let mask = BaseMap.landMask(r, width: size, height: size)
        for y in 0..<size {
            let lat = out.latitude(y)
            for x in 0..<size {
                let c = Ramp.temperature.rgb(f.temperature(lat: lat, lon: out.longitude(x)))
                out.set(x, y, c.0, c.1, c.2, alpha: mask[y * size + x] > 127 ? 0.62 : 0.30)
            }
        }
        return out.makeImage()
    }

    // MARK: Wind

    /// The world wind layer, and when its grid was fetched (older when Open-Meteo is unreachable).
    static func wind(dark: Bool, cache: GridCache = .standard) async throws -> (image: CGImage, at: Date) {
        let (grid, at) = try await cache.dated("wind", maxAge: GlobeLayer.wind.lifetime, staleUpTo: staleGridLimit,
                                               fetch: OpenMeteo.windGridData, parse: OpenMeteo.parseWindGrid)
        let image: CGImage = try await Task.detached(priority: .userInitiated) {
            guard let image = windImage(grid, dark: dark) else { throw OpenMeteo.Failure.badResponse }
            return image
        }.value
        return (image, at)
    }

    /// The wind field as a texture: colour for speed, and short streaks that follow the flow,
    /// fading in from the tail so they read as moving toward their bright end.
    static func windImage(_ grid: OpenMeteo.WindGrid, dark: Bool, width: Int = 2048) -> CGImage? {
        windImage(sample: grid.sample, region: .world, width: width, height: width / 2, dark: dark,
                  seeds: streakSeeds(), degreesPerKmh: 0.011)
    }

    /// Close-zoom wind from a local field. Streaks are spaced and sized to the region, so they look
    /// the same on screen as the world layer's do from afar.
    static func windPatch(_ f: LocalField, region: BaseMap.Region? = nil, dark: Bool, size: Int = 1024) -> CGImage? {
        let r = region ?? f.region
        let spacing = (r.north - r.south) / 16
        return windImage(sample: f.wind, region: r, width: size, height: size, dark: dark,
                         seeds: streakSeeds(in: r, spacing: spacing), degreesPerKmh: 0.011 * spacing / 3)
    }

    static func windImage(sample: (Double, Double) -> (u: Double, v: Double), region r: BaseMap.Region,
                          width: Int, height: Int, dark: Bool,
                          seeds: [(lat: Double, lon: Double)], degreesPerKmh: Double) -> CGImage? {
        var wash = Raster(width: width, height: height, region: r)
        for y in 0..<height {
            let lat = wash.latitude(y)
            for x in 0..<width {
                let w = sample(lat, wash.longitude(x))
                let speed = (w.u * w.u + w.v * w.v).squareRoot()
                let c = Ramp.wind.rgb(speed)
                // The grid stops at 80°: fade out before the meridians meet, or the pole shows a pinwheel.
                let polar = 1 - smoothstep(70, 82, abs(lat))
                // Calm air stays clear, so the map reads through; colour gathers where the wind picks up.
                let a = (dark ? 0.5 : 0.55) * smoothstep(10, 60, speed) * polar
                if a > 0.004 { wash.set(x, y, c.0, c.1, c.2, alpha: a) }
            }
        }
        guard let washImage = wash.makeImage(),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(washImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let w = Double(width), h = Double(height)
        func point(_ lat: Double, _ lon: Double) -> CGPoint {
            CGPoint(x: (lon - r.west) / (r.east - r.west) * w, y: (lat - r.south) / (r.north - r.south) * h)
        }
        let ink: (CGFloat, CGFloat, CGFloat) = dark ? (0.89, 0.92, 0.93) : (0.12, 0.20, 0.26)
        ctx.setLineCap(.round)
        ctx.setLineWidth(1.5 * w / 2048 * (r == .world ? 1 : 1.6))
        for seed in seeds {
            let path = streamline(sample, from: seed, degreesPerKmh: degreesPerKmh)
            guard path.count > 1 else { continue }
            for k in 1..<path.count {
                let a = point(path[k - 1].lat, path[k - 1].lon), b = point(path[k].lat, path[k].lon)
                guard abs(a.x - b.x) < w / 2 else { continue }   // crossing the date line
                let t = Double(k) / Double(path.count - 1)
                ctx.setStrokeColor(red: ink.0, green: ink.1, blue: ink.2, alpha: (dark ? 0.62 : 0.5) * t)
                ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            }
        }
        return ctx.makeImage()
    }

    /// Streak starts over a region, `spacing` degrees apart (wider in longitude toward the poles),
    /// nudged by a fixed pseudo-random offset so they don't line up.
    static func streakSeeds(in r: BaseMap.Region, spacing: Double) -> [(lat: Double, lon: Double)] {
        var state: UInt64 = 0x2545F4914F6CDD1D
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        var out: [(Double, Double)] = []
        for lat in stride(from: r.south + spacing / 2, to: r.north, by: spacing) {
            let step = spacing / max(cos(lat * .pi / 180), 0.25)
            for lon in stride(from: r.west + step / 2, to: r.east, by: step) {
                out.append((lat + (next() - 0.5) * spacing * 0.85, lon + (next() - 0.5) * step * 0.9))
            }
        }
        return out
    }

    /// Where streaks start: every 3°, nudged by a fixed pseudo-random offset so they don't line up.
    static func streakSeeds() -> [(lat: Double, lon: Double)] {
        var state: UInt64 = 0x9E3779B97F4A7C15
        func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
        var out: [(Double, Double)] = []
        for lat in stride(from: -75.0, through: 75.0, by: 3) {
            // Fewer seeds toward the poles, where meridians crowd together.
            let step = 3 / max(cos(lat * .pi / 180), 0.25)
            for lon in stride(from: -180.0, to: 180.0, by: step) {
                out.append((lat + (next() - 0.5) * 2.6, lon + (next() - 0.5) * step * 0.9))
            }
        }
        return out
    }

    /// Follow the wind from a point. The streak's length grows with the wind speed; calm air draws nothing.
    static func streamline(_ grid: OpenMeteo.WindGrid, from start: (lat: Double, lon: Double), steps: Int = 12) -> [(lat: Double, lon: Double)] {
        streamline(grid.sample, from: start, steps: steps, degreesPerKmh: 0.011)
    }

    /// `degreesPerKmh`: how far each step goes for each km/h of wind.
    static func streamline(_ sample: (Double, Double) -> (u: Double, v: Double), from start: (lat: Double, lon: Double),
                           steps: Int = 12, degreesPerKmh k: Double) -> [(lat: Double, lon: Double)] {
        var p = start, out = [start]
        for _ in 0..<steps {
            let w = sample(p.lat, p.lon)
            let speed = (w.u * w.u + w.v * w.v).squareRoot()
            guard speed >= 3 else { break }
            p.lat += w.v * k
            p.lon += w.u * k / max(cos(p.lat * .pi / 180), 0.2)
            if p.lon > 180 { p.lon -= 360 } else if p.lon < -180 { p.lon += 360 }
            guard abs(p.lat) < 78 else { break }
            out.append(p)
        }
        return out
    }
}
