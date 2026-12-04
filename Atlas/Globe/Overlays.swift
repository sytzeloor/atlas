import CoreGraphics
import Foundation

enum GlobeLayer: String, CaseIterable, Identifiable {
    case clouds, rain, temperature
    var id: String { rawValue }
    var title: String {
        switch self {
        case .clouds: return "Clouds"
        case .rain: return "Rain"
        case .temperature: return "Temperature"
        }
    }
    /// How long a fetched layer stays fresh.
    var lifetime: TimeInterval {
        switch self {
        case .clouds: return 10 * 60
        case .rain: return 30 * 60
        case .temperature: return 60 * 60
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
enum Overlays {
    static let width = 2048, height = 1024

    private static func wms(_ base: String, layers: String, size: (Int, Int), region r: BaseMap.Region = .world) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = [
            .init(name: "SERVICE", value: "WMS"), .init(name: "REQUEST", value: "GetMap"), .init(name: "VERSION", value: "1.1.1"),
            .init(name: "LAYERS", value: layers), .init(name: "STYLES", value: ""), .init(name: "SRS", value: "EPSG:4326"),
            .init(name: "BBOX", value: "\(r.west),\(r.south),\(r.east),\(r.north)"), .init(name: "WIDTH", value: "\(size.0)"), .init(name: "HEIGHT", value: "\(size.1)"),
            .init(name: "FORMAT", value: "image/png"), .init(name: "TRANSPARENT", value: "TRUE"),
        ]
        return c.url!
    }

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
    static func clouds(dark: Bool = false, region: BaseMap.Region = .world, size: (Int, Int) = (width, height)) async throws -> CGImage {
        let (width, height) = size
        async let gibsData = fetch(wms("https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi",
                                       layers: "GOES-East_ABI_Band13_Clean_Infrared,GOES-West_ABI_Band13_Clean_Infrared,Himawari_AHI_Band13_Clean_Infrared",
                                       size: size, region: region))
        async let eumData = fetch(wms("https://view.eumetsat.int/geoserver/wms", layers: "msg_fes:ir108", size: size, region: region))
        let g = try await gibsData
        let e = try? await eumData   // Europe and Africa are optional; the rest still works without them.

        return try await Task.detached(priority: .userInitiated) {
            guard let gibs = Raster(data: g, width: width, height: height, region: region) else { throw OpenMeteo.Failure.badResponse }
            let eum = e.flatMap { Raster(data: $0, width: width, height: height, region: region) }
            var out = Raster(width: width, height: height, region: region)
            for y in 0..<height {
                let lat = out.latitude(y)
                // Cold ground near the poles looks like cloud in infrared; fade it.
                let polar = abs(lat) > 60 ? max(0.25, 1 - (abs(lat) - 60) / 25) : 1
                for x in 0..<width {
                    let lon = out.longitude(x)
                    // Meteosat inside ±60°, GIBS outside ±72°, cross-faded in between so there is no seam.
                    var eumA: Double?
                    if let eum, abs(lon) < 72, abs(lat) < 78 {
                        let p = eum.pixel(x, y)
                        if p.a > 0.5 { eumA = smoothstep(0.28, 0.60, (p.r + p.g + p.b) / 765) }
                    }
                    let eumWeight = eumA == nil ? 0 : 1 - smoothstep(60, 72, abs(lon))
                    var gibsA = 0.0
                    if eumWeight < 1 {
                        let p = gibs.pixel(x, y)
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
                    var a = (eumA ?? 0) * eumWeight + gibsA * (1 - eumWeight)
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

    // MARK: Rain

    /// Rain for the whole world, or for one region at close zoom.
    static func rain(dark: Bool = false, region: BaseMap.Region = .world, size: (Int, Int) = (width, height)) async throws -> CGImage {
        let (width, height) = size
        let data = try await fetch(wms("https://gibs.earthdata.nasa.gov/wms/epsg4326/best/wms.cgi",
                                       layers: "IMERG_Precipitation_Rate_30min", size: size, region: region))
        return try await Task.detached(priority: .userInitiated) {
            guard let src = Raster(data: data, width: width, height: height, region: region) else { throw OpenMeteo.Failure.badResponse }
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

    static func temperature(landMask: [UInt8]?) async throws -> CGImage {
        let grid = try await OpenMeteo.temperatureGrid()
        return try await Task.detached(priority: .userInitiated) {
            let w = BaseMap.Result.maskWidth, h = BaseMap.Result.maskHeight
            var out = Raster(width: w, height: h)
            for y in 0..<h {
                for x in 0..<w {
                    let lat = out.latitude(y), lon = out.longitude(x)
                    let c = Ramp.temperature.rgb(grid.sample(lat: lat, lon: lon))
                    let onLand = (landMask?[y * w + x] ?? 0) > 127
                    out.set(x, y, c.0, c.1, c.2, alpha: onLand ? 0.62 : 0.30)
                }
            }
            guard let image = out.makeImage() else { throw OpenMeteo.Failure.badResponse }
            return image
        }.value
    }
}
