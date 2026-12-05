import Foundation
import simd

/// Towns and cities of 5,000 people or more, from GeoNames (CC BY 4.0), packed by `scripts/pack-cities.swift`.
/// Kept most important first, so whatever part of the world is in view, the first ones found are the ones to name.
struct City: Sendable, Equatable {
    let name: String
    let latitude: Double, longitude: Double
    let population: Int
    let isCapital: Bool
    let country: String
}

final class Cities: Sendable {
    let all: [City]
    /// Unit-sphere positions, in the same order.
    let positions: [SIMD3<Float>]
    /// Indexes into `all` by 1° cell, each list most important first.
    private let grid: [Int: [Int32]]

    init(_ cities: [City]) {
        all = cities
        positions = cities.map { GlobeController.position($0.latitude, $0.longitude) }
        var g: [Int: [Int32]] = [:]
        for (i, c) in cities.enumerated() { g[Self.cell(c.latitude, c.longitude), default: []].append(Int32(i)) }
        grid = g
    }

    private static func cell(_ lat: Double, _ lon: Double) -> Int {
        let y = min(max(Int(floor(lat)) + 90, 0), 179), x = ((Int(floor(lon)) + 180) % 360 + 360) % 360
        return y * 360 + x
    }

    static func load() -> Cities? {
        guard let url = Bundle.main.url(forResource: "cities", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return parse(data).map(Cities.init)
    }

    static func parse(_ data: Data) -> [City]? {
        guard data.count >= 8, data.prefix(4) == Data("ATC1".utf8) else { return nil }
        return data.withUnsafeBytes { buf -> [City]? in
            var o = 4
            func u32() -> UInt32 { let v = buf.loadUnaligned(fromByteOffset: o, as: UInt32.self); o += 4; return UInt32(littleEndian: v) }
            let count = Int(u32())
            var out: [City] = []
            out.reserveCapacity(count)
            for _ in 0..<count {
                guard o + 16 <= buf.count else { return nil }
                let lat = Float(bitPattern: u32()), lon = Float(bitPattern: u32()), pop = u32()
                let flags = buf[o]; o += 1
                let cc = String(decoding: UnsafeRawBufferPointer(rebasing: buf[o..<(o + 2)]), as: UTF8.self); o += 2
                let n = Int(buf[o]); o += 1
                guard o + n <= buf.count else { return nil }
                let name = String(decoding: UnsafeRawBufferPointer(rebasing: buf[o..<(o + n)]), as: UTF8.self); o += n
                out.append(City(name: name, latitude: Double(lat), longitude: Double(lon), population: Int(pop),
                                isCapital: flags & 1 != 0, country: cc))
            }
            return out
        }
    }

    /// The most important places within `radius` degrees of a centre, at most `limit` of them, most important first.
    func near(latitude: Double, longitude: Double, radius: Double, limit: Int) -> [Int32] {
        let c = GlobeController.position(latitude, longitude)
        let cosR = Float(cos(min(radius, 180) * .pi / 180))
        var out: [Int32] = []
        if radius > 10 {
            // A wide view: walk the whole list from the top, it fills quickly.
            for i in 0..<positions.count where simd_dot(positions[i], c) > cosR {
                out.append(Int32(i))
                if out.count == limit { break }
            }
            return out
        }
        let lonR = min(radius / max(cos(latitude * .pi / 180), 0.05), 180)
        var lat = floor(latitude - radius)
        while lat <= latitude + radius {
            var lon = floor(longitude - lonR)
            while lon <= longitude + lonR {
                if lat >= -90, lat < 90, let list = grid[Self.cell(lat, lon)] {
                    for i in list where simd_dot(positions[Int(i)], c) > cosR { out.append(i) }
                }
                lon += 1
            }
            lat += 1
        }
        out.sort()
        return Array(out.prefix(limit))
    }
}
