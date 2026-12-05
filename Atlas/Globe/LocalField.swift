import Foundation

/// Current temperature and wind on a fine grid over the area in view, for close zoom. The world
/// layers come from 10–15° grids: far too coarse to show a coast, a valley or a front up close.
struct LocalField: Sendable {
    let region: BaseMap.Region
    let rows: Int, cols: Int
    /// [row from the south][column from the west]
    var temperature: [[Double]]
    /// Eastward and northward wind, km/h.
    var u: [[Double]], v: [[Double]]

    /// Points along each side. 11 × 11 is one Open-Meteo request, and fine enough that the
    /// model's own detail (a few km) shows across the closest view.
    static let side = 11

    /// Grid points row by row from the south-west corner, corners included.
    static func points(_ r: BaseMap.Region, rows: Int = side, cols: Int = side) -> [(lat: Double, lon: Double)] {
        var out: [(Double, Double)] = []
        for i in 0..<rows {
            let lat = r.south + (r.north - r.south) * Double(i) / Double(rows - 1)
            for j in 0..<cols { out.append((lat, r.west + (r.east - r.west) * Double(j) / Double(cols - 1))) }
        }
        return out
    }

    /// Bilinear sample, clamped at the edges.
    func sample(_ m: [[Double]], lat: Double, lon: Double) -> Double {
        let fy = min(max((lat - region.south) / (region.north - region.south) * Double(rows - 1), 0), Double(rows - 1))
        let fx = min(max((lon - region.west) / (region.east - region.west) * Double(cols - 1), 0), Double(cols - 1))
        let y0 = Int(fy), x0 = Int(fx)
        let y1 = min(y0 + 1, rows - 1), x1 = min(x0 + 1, cols - 1)
        let ty = fy - Double(y0), tx = fx - Double(x0)
        let a = m[y0][x0] * (1 - tx) + m[y0][x1] * tx
        let b = m[y1][x0] * (1 - tx) + m[y1][x1] * tx
        return a * (1 - ty) + b * ty
    }

    func temperature(lat: Double, lon: Double) -> Double { sample(temperature, lat: lat, lon: lon) }
    func wind(lat: Double, lon: Double) -> (u: Double, v: Double) { (sample(u, lat: lat, lon: lon), sample(v, lat: lat, lon: lon)) }

    static func parse(_ data: Data, region: BaseMap.Region, rows: Int = side, cols: Int = side) throws -> LocalField {
        struct Item: Decodable {
            struct C: Decodable { let temperature_2m: Double?; let wind_speed_10m: Double?; let wind_direction_10m: Double? }
            let current: C
        }
        let items = try JSONDecoder().decode([Item].self, from: data)
        guard items.count == rows * cols else { throw OpenMeteo.Failure.badResponse }
        var t: [[Double]] = [], u: [[Double]] = [], v: [[Double]] = []
        for i in 0..<rows {
            var tr: [Double] = [], ur: [Double] = [], vr: [Double] = []
            for j in 0..<cols {
                let c = items[i * cols + j].current
                let w = OpenMeteo.WindGrid.components(speed: c.wind_speed_10m ?? 0, from: c.wind_direction_10m ?? 0)
                tr.append(c.temperature_2m ?? 0); ur.append(w.u); vr.append(w.v)
            }
            t.append(tr); u.append(ur); v.append(vr)
        }
        return LocalField(region: region, rows: rows, cols: cols, temperature: t, u: u, v: v)
    }

    static func url(_ r: BaseMap.Region, rows: Int = side, cols: Int = side) -> URL {
        let pts = points(r, rows: rows, cols: cols)
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [.init(name: "latitude", value: pts.map { String(format: "%.3f", $0.lat) }.joined(separator: ",")),
                        .init(name: "longitude", value: pts.map { String(format: "%.3f", $0.lon) }.joined(separator: ",")),
                        .init(name: "current", value: "temperature_2m,wind_speed_10m,wind_direction_10m")]
        return c.url!
    }

    /// How much wider than asked a field is fetched, so panning a little way stays inside it.
    static let margin = 1.5

    /// A field covering a region, shared between the temperature and wind layers for ten minutes. It is fetched
    /// a little wider than asked, and any kept field that covers the region at about its scale serves again:
    /// Open-Meteo counts each of the grid's 121 points against its daily allowance.
    static func load(_ r: BaseMap.Region, now: Date = .now) async throws -> LocalField {
        if let hit = await Cache.shared.field(for: r, now: now) { return hit }
        let wide = r.widened(by: margin)
        var request = URLRequest(url: url(wide)); request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        try OpenMeteo.check(response)
        let field = try parse(data, region: wide)
        await Cache.shared.store(field, now: now)
        return field
    }

    actor Cache {
        static let shared = Cache()
        static let lifetime: TimeInterval = 10 * 60
        private var entries: [(field: LocalField, at: Date)] = []

        /// A fresh field that covers the region and is no more than about twice as wide, so its grid
        /// is still fine enough there.
        func field(for r: BaseMap.Region, now: Date = .now) -> LocalField? {
            entries.first { e in
                now.timeIntervalSince(e.at) < Self.lifetime && e.field.region.covers(r)
                    && (e.field.region.north - e.field.region.south) <= (r.north - r.south) * 2.3 + 1e-9
            }?.field
        }

        func store(_ f: LocalField, now: Date = .now) {
            entries.removeAll { $0.field.region == f.region }
            entries.insert((f, now), at: 0)
            if entries.count > 6 { entries.removeLast() }
        }
    }
}
