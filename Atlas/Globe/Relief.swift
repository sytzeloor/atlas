import CoreGraphics
import Foundation
import ImageIO

/// Heights of the land and depths of the sea over a region, on an equirectangular grid.
struct HeightField: Sendable {
    let region: BaseMap.Region
    let width: Int, height: Int
    /// Metres above (or, negative, below) sea level, rows from the north.
    var metres: [Float]

    /// Bilinear sample at a coordinate, clamped at the edges.
    func sample(lat: Double, lon: Double) -> Float {
        let fx = min(max((lon - region.west) / (region.east - region.west) * Double(width) - 0.5, 0), Double(width - 1))
        let fy = min(max((region.north - lat) / (region.north - region.south) * Double(height) - 0.5, 0), Double(height - 1))
        let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let tx = Float(fx - Double(x0)), ty = Float(fy - Double(y0))
        let a = metres[y0 * width + x0] * (1 - tx) + metres[y0 * width + x1] * tx
        let b = metres[y1 * width + x0] * (1 - tx) + metres[y1 * width + x1] * tx
        return a * (1 - ty) + b * ty
    }

    /// The same field over another region and grid.
    func resampled(to r: BaseMap.Region, width w: Int, height h: Int) -> HeightField {
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let lat = r.north - (Double(y) + 0.5) / Double(h) * (r.north - r.south)
            for x in 0..<w {
                out[y * w + x] = sample(lat: lat, lon: r.west + (Double(x) + 0.5) / Double(w) * (r.east - r.west))
            }
        }
        return HeightField(region: r, width: w, height: h, metres: out)
    }
}

/// Shaded relief: mountains lit from the north-west, and seas that deepen in colour away from the coast.
/// The world comes from a bundled grid (`scripts/pack-relief.swift`); close in, from the open Terrarium
/// terrain tiles (Mapzen, on AWS Open Data: SRTM, GMTED2010, ETOPO1).
enum Relief {
    /// The bundled world grid, 2048 × 1024. Loaded on first use, off the main thread.
    static let world: HeightField? = {
        guard let url = Bundle.main.url(forResource: "relief", withExtension: "png"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let w = img.width, h = img.height
        var bytes = [UInt8](repeating: 0, count: w * h)
        bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return HeightField(region: .world, width: w, height: h, metres: easedAtPoles(bytes.map(decode), width: w, height: h))
    }()

    /// The terrain tiles stop at 85°, so the bundled grid repeats that row up to the pole and each meridian
    /// carries its own height there: a pinwheel on the globe. Ease those rows toward their average instead.
    static func easedAtPoles(_ metres: [Float], width w: Int, height h: Int, from start: Double = 81, to end: Double = 87) -> [Float] {
        var out = metres
        for y in 0..<h {
            let lat = abs(90 - (Double(y) + 0.5) / Double(h) * 180)
            let k = Float(smoothstep(start, end, lat))
            guard k > 0 else { continue }
            let row = y * w
            var sum: Float = 0
            for x in 0..<w { sum += metres[row + x] }
            let mean = sum / Float(w)
            for x in 0..<w { out[row + x] = metres[row + x] * (1 - k) + mean * k }
        }
        return out
    }

    /// The bundled grid's bytes: 0–127 sea, deepest first; 128–255 land, highest last, in square-root steps.
    static func decode(_ b: UInt8) -> Float {
        if b < 128 { let t = Float(127 - Int(b)) / 127; return -t * t * 11000 }
        let t = Float(Int(b) - 128) / 127
        return t * t * 8800
    }

    // MARK: Terrain tiles

    static let tileURL = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium"

    /// Heights for a region about `width` pixels wide: from terrain tiles fine enough for it, or the world
    /// grid when that is as good (or the tiles can't be had).
    static func field(for r: BaseMap.Region, width: Int, height: Int) async -> HeightField? {
        let w = min(width, 1024), h = max(16, min(height * w / max(width, 1), 1024))
        let z = tileZoom(for: r, pixels: w)
        if z > 3, let f = await tiles(r, zoom: z, width: w, height: h) { return f }
        return world?.resampled(to: r, width: w, height: h)
    }

    /// The tile zoom that gives about one height per pixel, held to a few dozen tiles.
    static func tileZoom(for r: BaseMap.Region, pixels: Int) -> Int {
        let lonSpan = max(r.east - r.west, 0.01)
        var z = Int(log2(Double(pixels) / 256 * 360 / lonSpan).rounded(.down))
        z = min(max(z, 0), 12)
        while z > 0 && tileRange(r, zoom: z).count > 30 { z -= 1 }
        return z
    }

    static func tileRange(_ r: BaseMap.Region, zoom z: Int) -> (xs: ClosedRange<Int>, ys: ClosedRange<Int>, count: Int) {
        let n = 1 << z
        func tx(_ lon: Double) -> Int { min(max(Int(floor((lon + 180) / 360 * Double(n))), 0), n - 1) }
        func ty(_ lat: Double) -> Int { min(max(Int(floor(mercatorY(lat) * Double(n))), 0), n - 1) }
        let xs = tx(r.west)...tx(r.east), ys = ty(r.north)...ty(r.south)
        return (xs, ys, xs.count * ys.count)
    }

    /// Web Mercator y from 0 (north edge) to 1 (south edge).
    static func mercatorY(_ lat: Double) -> Double {
        let l = min(max(lat, -85.05), 85.05) * .pi / 180
        return (1 - log(tan(l) + 1 / cos(l)) / .pi) / 2
    }

    /// Decoded tiles, so panning about close in reuses the heights it already has instead of fetching and
    /// decoding the same tiles again. Each tile is 256 KB of heights; NSCache lets them go under memory pressure.
    final class TileCache: @unchecked Sendable {
        static let shared = TileCache()
        private final class Box { let heights: [Float]; init(_ h: [Float]) { heights = h } }
        private let cache: NSCache<NSString, Box> = {
            let c = NSCache<NSString, Box>()
            c.totalCostLimit = 48 << 20
            return c
        }()
        func heights(_ key: String) -> [Float]? { cache.object(forKey: key as NSString)?.heights }
        func store(_ heights: [Float], for key: String) {
            cache.setObject(Box(heights), forKey: key as NSString, cost: heights.count * MemoryLayout<Float>.size)
        }
    }

    private static func tiles(_ r: BaseMap.Region, zoom z: Int, width w: Int, height h: Int) async -> HeightField? {
        let range = tileRange(r, zoom: z)
        let decoded: [String: [Float]] = await withTaskGroup(of: (String, [Float]?).self) { group in
            for x in range.xs { for y in range.ys {
                group.addTask {
                    let key = "\(z)/\(x)/\(y)"
                    if let kept = TileCache.shared.heights(key) { return ("\(x)/\(y)", kept) }
                    guard let url = URL(string: "\(tileURL)/\(key).png"),
                          let (data, resp) = try? await URLSession.shared.data(from: url),
                          (resp as? HTTPURLResponse)?.statusCode == 200,
                          let heights = decodeTile(data) else { return ("\(x)/\(y)", nil) }
                    TileCache.shared.store(heights, for: key)
                    return ("\(x)/\(y)", heights)
                }
            } }
            var out: [String: [Float]] = [:]
            for await (k, v) in group { if let v { out[k] = v } }
            return out
        }
        guard decoded.count == range.count else { return nil }
        let n = Double(1 << z), side = 256
        var out = [Float](repeating: 0, count: w * h)
        func at(_ px: Int, _ py: Int) -> Float {
            let tx = px / side, ty = py / side
            guard let t = decoded["\(tx)/\(ty)"] else { return 0 }
            return t[(py % side) * side + (px % side)]
        }
        let minX = range.xs.lowerBound * side, maxX = (range.xs.upperBound + 1) * side - 1
        let minY = range.ys.lowerBound * side, maxY = (range.ys.upperBound + 1) * side - 1
        for y in 0..<h {
            let lat = r.north - (Double(y) + 0.5) / Double(h) * (r.north - r.south)
            let my = min(max(mercatorY(lat) * n * Double(side) - 0.5, Double(minY)), Double(maxY - 1))
            let y0 = Int(my), fy = Float(my - Double(y0))
            for x in 0..<w {
                let lon = r.west + (Double(x) + 0.5) / Double(w) * (r.east - r.west)
                let mx = min(max((lon + 180) / 360 * n * Double(side) - 0.5, Double(minX)), Double(maxX - 1))
                let x0 = Int(mx), fx = Float(mx - Double(x0))
                let a = at(x0, y0) * (1 - fx) + at(x0 + 1, y0) * fx
                let b = at(x0, y0 + 1) * (1 - fx) + at(x0 + 1, y0 + 1) * fx
                out[y * w + x] = a * (1 - fy) + b * fy
            }
        }
        return HeightField(region: r, width: w, height: h, metres: out)
    }

    /// A Terrarium tile: height = red × 256 + green + blue / 256 − 32768 metres.
    static func decodeTile(_ data: Data) -> [Float]? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == 256, img.height == 256 else { return nil }
        var px = [UInt8](repeating: 0, count: 256 * 256 * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: buf.baseAddress, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 1024,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 256, height: 256))
            return true
        }
        guard ok else { return nil }
        var out = [Float](repeating: 0, count: 256 * 256)
        for i in 0..<out.count {
            let r = Float(px[i * 4]), g = Float(px[i * 4 + 1]), b = Float(px[i * 4 + 2])
            out[i] = r * 256 + g + b / 256 - 32768
        }
        return out
    }

    // MARK: Shading

    /// How much brighter (positive) or darker (negative) each cell is for light from the north-west.
    /// Relief is exaggerated more the wider each cell is, so mountains still read from far away.
    static func hillshade(_ f: HeightField, sea: Bool) -> [Float] {
        let w = f.width, h = f.height
        let latSpan = f.region.north - f.region.south, lonSpan = f.region.east - f.region.west
        let dyM = latSpan / Double(h) * 110_540
        let ex = Float(min(max(dyM.squareRoot() / 4, 1.6), 40)) * (sea ? 0.35 : 1)
        // Light from the north-west, 45° up.
        let lx: Float = -0.5, ly: Float = 0.5, lz: Float = 0.7071
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let lat = f.region.north - (Double(y) + 0.5) / Double(h) * latSpan
            // Toward the poles the columns crowd together; past about 70° treat them as no narrower than a
            // third of a row, or tiny differences across a column become steep slopes and the pole a starburst.
            let dxM = Float(max(lonSpan / Double(w) * 111_320 * cos(lat * .pi / 180), dyM / 3, 1))
            let ym = max(y - 1, 0), yp = min(y + 1, h - 1)
            for x in 0..<w {
                let xm = max(x - 1, 0), xp = min(x + 1, w - 1)
                var a = f.metres[y * w + xm], b = f.metres[y * w + xp]
                var c = f.metres[ym * w + x], d = f.metres[yp * w + x]
                if !sea { a = max(a, 0); b = max(b, 0); c = max(c, 0); d = max(d, 0) }
                let dzdx = (b - a) / (Float(xp - xm) * dxM) * ex
                let dzdy = (c - d) / (Float(yp - ym) * Float(dyM)) * ex   // northward
                let len = (dzdx * dzdx + dzdy * dzdy + 1).squareRoot()
                out[y * w + x] = (-dzdx * lx - dzdy * ly + lz) / len - lz
            }
        }
        return out
    }

    /// Coloured, shaded relief for land and for sea; the base map clips each to its own side of the coast.
    static func images(_ f: HeightField, palette: MapPalette) -> (land: CGImage, sea: CGImage)? {
        guard let land = colour(f, ramp: palette.landRamp, sea: false, strength: palette.landShade),
              let sea = colour(f, ramp: palette.seaRamp, sea: true, strength: palette.seaShade) else { return nil }
        return (land, sea)
    }

    private static func colour(_ f: HeightField, ramp: Ramp, sea: Bool, strength: Float) -> CGImage? {
        let shade = hillshade(f, sea: sea)
        var px = [UInt8](repeating: 255, count: f.width * f.height * 4)
        // The ramp is looked up in steps, much faster than per cell.
        let table: [(Double, Double, Double)] = (0...512).map { ramp.rgb(Double($0) * (sea ? 20 : 12)) }
        let step: Float = sea ? 20 : 12
        for i in 0..<(f.width * f.height) {
            let m = sea ? max(-f.metres[i], 0) : max(f.metres[i], 0)
            let c = table[min(Int(m / step), 512)]
            let k = Double(1 + shade[i] * strength)
            px[i * 4] = UInt8(min(max(c.0 * k, 0), 255))
            px[i * 4 + 1] = UInt8(min(max(c.1 * k, 0), 255))
            px[i * 4 + 2] = UInt8(min(max(c.2 * k, 0), 255))
        }
        return px.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: f.width, height: f.height, bitsPerComponent: 8, bytesPerRow: f.width * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }

    /// Mid-grey where the land is flat, lighter and darker on its slopes: laid over a street map with
    /// soft light, it brings out hills without changing the map's own colours. Sea stays neutral.
    static func softLight(_ f: HeightField, strength: Float) -> CGImage? {
        let shade = hillshade(f, sea: false)
        var px = [UInt8](repeating: 128, count: f.width * f.height)
        for i in 0..<px.count where f.metres[i] > 0 {
            px[i] = UInt8(min(max(128 + shade[i] * strength * 255, 0), 255))
        }
        return px.withUnsafeMutableBytes { buf in
            CGContext(data: buf.baseAddress, width: f.width, height: f.height, bitsPerComponent: 8, bytesPerRow: f.width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
    }
}
