import Foundation

/// Open-Meteo: free for non-commercial use, data under CC BY 4.0. https://open-meteo.com
enum OpenMeteo {
    enum Failure: LocalizedError, Equatable {
        case badResponse
        /// Open-Meteo's free allowance for this network is used up for now (HTTP 429).
        case rateLimited
        var errorDescription: String? {
            switch self {
            case .badResponse: return "The forecast service didn't answer. Check your connection and try again."
            case .rateLimited: return "The forecast service is busy with this network's requests for now. Atlas will try again later."
            }
        }
    }

    /// Throws unless the answer is a plain 200.
    static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 429 { throw Failure.rateLimited }
        guard status == 200 else { throw Failure.badResponse }
    }

    // MARK: Weather now, for many places at once

    struct Now: Equatable, Sendable {
        let temperature: Double
        let condition: WeatherCondition
    }

    /// The weather right now at each point, in one request, in the same order.
    static func now(at points: [(lat: Double, lon: Double)]) async throws -> [Now] {
        guard !points.isEmpty else { return [] }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: points.map { String(format: "%.3f", $0.lat) }.joined(separator: ",")),
            .init(name: "longitude", value: points.map { String(format: "%.3f", $0.lon) }.joined(separator: ",")),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
        ]
        let (data, response) = try await URLSession.shared.data(from: c.url!)
        try check(response)
        return try parseNow(data)
    }

    /// One place comes back as an object, several as a list.
    static func parseNow(_ data: Data) throws -> [Now] {
        struct Item: Decodable {
            struct C: Decodable { let temperature_2m: Double?; let weather_code: Int?; let is_day: Int? }
            let current: C
        }
        let items = try (try? JSONDecoder().decode([Item].self, from: data)) ?? [JSONDecoder().decode(Item.self, from: data)]
        return items.map {
            Now(temperature: $0.current.temperature_2m ?? .nan,
                condition: WeatherCondition(code: $0.current.weather_code ?? 3, isDay: ($0.current.is_day ?? 1) == 1))
        }
    }

    // MARK: Forecast

    static func forecast(latitude: Double, longitude: Double) async throws -> (Forecast, String) {
        try parseForecast(try await forecastData(latitude: latitude, longitude: longitude))
    }

    /// The raw forecast answer, so it can be kept for offline use.
    static func forecastData(latitude: Double, longitude: Double) async throws -> Data {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", latitude)),
            .init(name: "longitude", value: String(format: "%.4f", longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,is_day,wind_speed_10m,wind_direction_10m,pressure_msl,visibility,uv_index"),
            .init(name: "minutely_15", value: "precipitation"),
            .init(name: "forecast_minutely_15", value: "12"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max,precipitation_sum,wind_speed_10m_max,wind_direction_10m_dominant"),
            .init(name: "forecast_days", value: "10"),
            .init(name: "timezone", value: "auto"),
        ]
        let (data, response) = try await URLSession.shared.data(from: c.url!)
        try check(response)
        return data
    }

    /// Turn an Open-Meteo forecast response into a `Forecast`, plus the time zone identifier it is in.
    static func parseForecast(_ data: Data, fetchedAt: Date = Date()) throws -> (Forecast, String) {
        let r = try JSONDecoder().decode(Response.self, from: data)
        let tz = TimeZone(identifier: r.timezone) ?? TimeZone(secondsFromGMT: r.utc_offset_seconds) ?? .current

        let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.timeZone = tz; stamp.dateFormat = "yyyy-MM-dd'T'HH:mm"
        let dayStamp = DateFormatter(); dayStamp.locale = Locale(identifier: "en_US_POSIX"); dayStamp.timeZone = tz; dayStamp.dateFormat = "yyyy-MM-dd"

        let cur = r.current
        let current = Forecast.Current(
            temperature: cur.temperature_2m,
            apparentTemperature: cur.apparent_temperature,
            humidity: cur.relative_humidity_2m,
            condition: WeatherCondition(code: cur.weather_code, isDay: cur.is_day == 1),
            windSpeed: cur.wind_speed_10m,
            windDirection: cur.wind_direction_10m,
            pressure: cur.pressure_msl,
            visibility: cur.visibility,
            uvIndex: cur.uv_index)

        var nowcast: [Forecast.Slot] = []
        if let m = r.minutely_15 {
            for (i, t) in m.time.enumerated() {
                guard let d = stamp.date(from: t) else { continue }
                nowcast.append(.init(time: d, precipitation: m.precipitation[safe: i].flatMap { $0 } ?? 0))
            }
        }

        let h = r.hourly
        var timeline: [Forecast.Hour] = []
        for (i, t) in h.time.enumerated() {
            guard let d = stamp.date(from: t), let temp = h.temperature_2m[safe: i] ?? nil else { continue }
            timeline.append(.init(time: d, temperature: temp,
                               condition: WeatherCondition(code: (h.weather_code[safe: i] ?? nil) ?? 3, isDay: ((h.is_day[safe: i] ?? nil) ?? 1) == 1),
                               precipitationProbability: (h.precipitation_probability[safe: i] ?? nil) ?? 0))
        }

        let dd = r.daily
        var days: [Forecast.Day] = []
        for (i, t) in dd.time.enumerated() {
            guard let d = dayStamp.date(from: t),
                  let hi = dd.temperature_2m_max[safe: i] ?? nil,
                  let lo = dd.temperature_2m_min[safe: i] ?? nil else { continue }
            days.append(.init(date: d, high: hi, low: lo,
                              condition: WeatherCondition(code: (dd.weather_code[safe: i] ?? nil) ?? 3, isDay: true),
                              precipitationProbability: (dd.precipitation_probability_max[safe: i] ?? nil) ?? 0,
                              sunrise: dd.sunrise[safe: i].flatMap { stamp.date(from: $0) },
                              sunset: dd.sunset[safe: i].flatMap { stamp.date(from: $0) },
                              uvMax: dd.uv_index_max[safe: i] ?? nil,
                              precipitationSum: dd.precipitation_sum?[safe: i] ?? nil,
                              windMax: dd.wind_speed_10m_max?[safe: i] ?? nil,
                              windDirection: dd.wind_direction_10m_dominant?[safe: i] ?? nil))
        }

        // The strip starts at the current hour and runs a day ahead.
        let now = cur.time.flatMap { stamp.date(from: $0) }
        let hours = Array(timeline.filter { now == nil || $0.time > now!.addingTimeInterval(-3600) }.prefix(25))

        return (Forecast(fetchedAt: fetchedAt, timeZone: tz, current: current, nowcast: nowcast, hours: hours, days: days, timeline: timeline), r.timezone)
    }

    private struct Response: Decodable {
        let utc_offset_seconds: Int
        let timezone: String
        let current: Current
        let minutely_15: Minutely?
        let hourly: Hourly
        let daily: Daily

        struct Current: Decodable {
            let time: String?
            let temperature_2m: Double
            let apparent_temperature: Double
            let relative_humidity_2m: Double
            let weather_code: Int
            let is_day: Int
            let wind_speed_10m: Double
            let wind_direction_10m: Double
            let pressure_msl: Double
            let visibility: Double?
            let uv_index: Double?
        }
        struct Minutely: Decodable { let time: [String]; let precipitation: [Double?] }
        struct Hourly: Decodable {
            let time: [String]
            let temperature_2m: [Double?]
            let weather_code: [Int?]
            let precipitation_probability: [Int?]
            let is_day: [Int?]
        }
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let precipitation_probability_max: [Int?]
            let sunrise: [String]
            let sunset: [String]
            let uv_index_max: [Double?]
            let precipitation_sum: [Double?]?
            let wind_speed_10m_max: [Double?]?
            let wind_direction_10m_dominant: [Double?]?
        }
    }

    // MARK: Place search

    static func search(_ query: String) async throws -> [Place] {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        c.queryItems = [.init(name: "name", value: query), .init(name: "count", value: "12"),
                        .init(name: "language", value: "en"), .init(name: "format", value: "json")]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        return try parseSearch(data)
    }

    static func parseSearch(_ data: Data) throws -> [Place] {
        struct R: Decodable {
            struct Item: Decodable { let name: String; let latitude: Double; let longitude: Double; let country: String?; let admin1: String?; let timezone: String? }
            let results: [Item]?
        }
        let r = try JSONDecoder().decode(R.self, from: data)
        return (r.results ?? []).map { item in
            let region = [item.admin1, item.country].compactMap { $0 }.filter { $0 != item.name }.joined(separator: ", ")
            return Place(id: UUID(), name: item.name, region: region.isEmpty ? nil : region,
                         latitude: item.latitude, longitude: item.longitude, timeZoneID: item.timezone)
        }
    }

    // MARK: Coarse global temperature grid, for the temperature layer

    struct Grid {
        static let step = 15.0
        static let lats = Array(stride(from: -75.0, through: 75.0, by: step))
        static let lons = Array(stride(from: -180.0, to: 180.0, by: step))
        var values: [[Double]]   // [latIndex][lonIndex]

        /// Bilinear sample, wrapping in longitude and clamping in latitude.
        func sample(lat: Double, lon: Double) -> Double {
            let fy = min(max((lat - Grid.lats[0]) / Grid.step, 0), Double(Grid.lats.count - 1))
            let fx = (lon - Grid.lons[0]) / Grid.step
            let y0 = Int(fy.rounded(.down)), y1 = min(y0 + 1, Grid.lats.count - 1), ty = fy - Double(y0)
            let n = Grid.lons.count
            let x0f = fx.rounded(.down), tx = fx - x0f
            let x0 = ((Int(x0f) % n) + n) % n, x1 = (x0 + 1) % n
            let a = values[y0][x0] * (1 - tx) + values[y0][x1] * tx
            let b = values[y1][x0] * (1 - tx) + values[y1][x1] * tx
            return a * (1 - ty) + b * ty
        }
    }

    static func temperatureGrid() async throws -> Grid { try parseGrid(try await temperatureGridData()) }

    /// The raw answer for the temperature grid, so it can be kept a while.
    static func temperatureGridData() async throws -> Data {
        var lats: [String] = [], lons: [String] = []
        for la in Grid.lats { for lo in Grid.lons { lats.append(String(Int(la))); lons.append(String(Int(lo))) } }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [.init(name: "latitude", value: lats.joined(separator: ",")),
                        .init(name: "longitude", value: lons.joined(separator: ",")),
                        .init(name: "current", value: "temperature_2m")]
        var request = URLRequest(url: c.url!); request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        return data
    }

    static func parseGrid(_ data: Data) throws -> Grid {
        let count = Grid.lats.count * Grid.lons.count
        struct Item: Decodable { struct C: Decodable { let temperature_2m: Double? }; let current: C }
        let items = try JSONDecoder().decode([Item].self, from: data)
        guard items.count == count else { throw Failure.badResponse }
        var values: [[Double]] = []
        for i in 0..<Grid.lats.count {
            values.append((0..<Grid.lons.count).map { j in items[i * Grid.lons.count + j].current.temperature_2m ?? 0 })
        }
        return Grid(values: values)
    }
}

extension OpenMeteo {
    /// Wind on a 10° grid: eastward (u) and northward (v) components in km/h.
    struct WindGrid {
        static let step = 10.0
        static let lats = Array(stride(from: -80.0, through: 80.0, by: step))
        static let lons = Array(stride(from: -180.0, to: 180.0, by: step))
        var u: [[Double]], v: [[Double]]

        /// Bilinear sample of both components, wrapping in longitude and clamping in latitude.
        func sample(lat: Double, lon: Double) -> (u: Double, v: Double) {
            let fy = min(max((lat - Self.lats[0]) / Self.step, 0), Double(Self.lats.count - 1))
            let fx = (lon - Self.lons[0]) / Self.step
            let y0 = Int(fy.rounded(.down)), y1 = min(y0 + 1, Self.lats.count - 1), ty = fy - Double(y0)
            let n = Self.lons.count
            let x0f = fx.rounded(.down), tx = fx - x0f
            let x0 = ((Int(x0f) % n) + n) % n, x1 = (x0 + 1) % n
            func blend(_ m: [[Double]]) -> Double {
                let a = m[y0][x0] * (1 - tx) + m[y0][x1] * tx
                let b = m[y1][x0] * (1 - tx) + m[y1][x1] * tx
                return a * (1 - ty) + b * ty
            }
            return (blend(u), blend(v))
        }

        /// Components from a speed and the direction the wind blows from, in degrees.
        static func components(speed: Double, from direction: Double) -> (u: Double, v: Double) {
            let r = direction * .pi / 180
            return (-speed * sin(r), -speed * cos(r))
        }
    }

    static func windGrid() async throws -> WindGrid { try parseWindGrid(try await windGridData()) }

    /// The raw answer for the wind grid, so it can be kept a while.
    static func windGridData() async throws -> Data {
        var lats: [String] = [], lons: [String] = []
        for la in WindGrid.lats { for lo in WindGrid.lons { lats.append(String(Int(la))); lons.append(String(Int(lo))) } }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [.init(name: "latitude", value: lats.joined(separator: ",")),
                        .init(name: "longitude", value: lons.joined(separator: ",")),
                        .init(name: "current", value: "wind_speed_10m,wind_direction_10m")]
        var request = URLRequest(url: c.url!); request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        try check(response)
        return data
    }

    static func parseWindGrid(_ data: Data) throws -> WindGrid {
        struct Item: Decodable { struct C: Decodable { let wind_speed_10m: Double?; let wind_direction_10m: Double? }; let current: C }
        let items = try JSONDecoder().decode([Item].self, from: data)
        let rows = WindGrid.lats.count, cols = WindGrid.lons.count
        guard items.count == rows * cols else { throw Failure.badResponse }
        var u: [[Double]] = [], v: [[Double]] = []
        for i in 0..<rows {
            var ur: [Double] = [], vr: [Double] = []
            for j in 0..<cols {
                let c = items[i * cols + j].current
                let w = WindGrid.components(speed: c.wind_speed_10m ?? 0, from: c.wind_direction_10m ?? 0)
                ur.append(w.u); vr.append(w.v)
            }
            u.append(ur); v.append(vr)
        }
        return WindGrid(u: u, v: v)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
