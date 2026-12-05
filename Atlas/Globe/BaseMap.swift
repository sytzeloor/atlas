import CoreGraphics
import Foundation

/// Draws the printed-atlas base map (sea, graticule, sage land, coastlines, borders)
/// as an equirectangular texture from bundled Natural Earth data (public domain).
enum BaseMap {
    struct Result {
        let texture: CGImage
        /// 1440×720 land mask, 255 = land. Used to tint the temperature layer.
        let landMask: [UInt8]
        static let maskWidth = 1440, maskHeight = 720
    }

    /// A latitude/longitude box, in degrees.
    struct Region: Equatable, Sendable {
        var south, north, west, east: Double
        static let world = Region(south: -90, north: 90, west: -180, east: 180)
        /// The part inside the map's edges (patches near the date line are cut there).
        var clamped: Region {
            Region(south: max(south, -90), north: min(north, 90), west: max(west, -180), east: min(east, 180))
        }
    }

    private static let land = loadRings("land")
    private static let borders = loadRings("borders")

    /// A sharp map of one region, for close zoom. The patch is opaque and replaces the coarse
    /// world texture where it covers it.
    static func renderPatch(_ r: Region, size: Int = 2048, palette: MapPalette) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(true)
        let w = CGFloat(size), h = CGFloat(size)
        func pt(_ lon: Double, _ lat: Double) -> CGPoint {
            CGPoint(x: (lon - r.west) / (r.east - r.west) * w, y: (r.north - lat) / (r.north - r.south) * h)
        }
        func path(_ rings: [[CGPoint]], close: Bool) -> CGPath {
            let p = CGMutablePath()
            for ring in rings where ring.count > 1 {
                p.addLines(between: ring.map { pt($0.x, $0.y) })
                if close { p.closeSubpath() }
            }
            return p
        }

        ctx.setFillColor(rgb(palette.sea)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Graticule: every 15°, fainter every 5° once there is room for it, and every degree close in.
        let span = r.north - r.south
        let lines = [(1.0, palette.graticule * 0.35, 8.0), (5.0, palette.graticule * 0.6, 200), (15.0, palette.graticule, 1000)]
        for (step, alpha, _) in lines.filter({ span < $0.2 }) {
            ctx.setStrokeColor(rgb(palette.ink, alpha)); ctx.setLineWidth(1.4)
            var lon = (r.west / step).rounded(.down) * step
            while lon <= r.east { let x = pt(lon, 0).x; ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: h)); lon += step }
            var lat = (r.south / step).rounded(.down) * step
            while lat <= r.north { let y = pt(0, lat).y; ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: w, y: y)); lat += step }
            ctx.strokePath()
        }

        // Close in, the 1:10m coastlines, borders and lakes; the 1:50m set if they are missing.
        let detail = DetailMap.shared
        let landPath = path(detail?.land.rings(in: r) ?? land, close: true)
        ctx.addPath(landPath); ctx.setFillColor(rgb(palette.land)); ctx.fillPath(using: .evenOdd)
        let lakePath = path(detail?.lakes.rings(in: r) ?? [], close: true)
        ctx.addPath(lakePath); ctx.setFillColor(rgb(palette.sea)); ctx.fillPath(using: .evenOdd)
        ctx.addPath(path(detail?.borders.rings(in: r) ?? borders, close: false))
        ctx.setStrokeColor(rgb(palette.ink, palette.borders * 1.2)); ctx.setLineWidth(1.6); ctx.setLineJoin(.round); ctx.strokePath()
        ctx.addPath(lakePath)
        ctx.setStrokeColor(rgb(palette.coast)); ctx.setLineWidth(1.6); ctx.strokePath()
        ctx.addPath(landPath)
        ctx.setStrokeColor(rgb(palette.coast)); ctx.setLineWidth(2.2); ctx.strokePath()
        return ctx.makeImage()
    }

    static func render(width: Int = 4096, palette: MapPalette = .light) -> Result? {
        let height = width / 2

        func path(_ rings: [[CGPoint]], w: Int, h: Int, close: Bool) -> CGPath {
            let p = CGMutablePath()
            for ring in rings where ring.count > 1 {
                let pts = ring.map { CGPoint(x: ($0.x + 180) / 360 * CGFloat(w), y: (90 - $0.y) / 180 * CGFloat(h)) }
                p.addLines(between: pts)
                if close { p.closeSubpath() }
            }
            return p
        }

        // Texture. Drawn in top-left coordinates (y down), so north ends up at the top of the image.
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(true)
        let s = CGFloat(width) / 4096

        ctx.setFillColor(rgb(palette.sea)); ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        ctx.setStrokeColor(rgb(palette.ink, palette.graticule)); ctx.setLineWidth(1.6 * s)
        for lon in stride(from: -180.0, through: 180.0, by: 15) {
            let x = CGFloat((lon + 180) / 360) * CGFloat(width)
            ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: CGFloat(height)))
        }
        for lat in stride(from: -75.0, through: 75.0, by: 15) {
            let y = CGFloat((90 - lat) / 180) * CGFloat(height)
            ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: CGFloat(width), y: y))
        }
        ctx.strokePath()

        let landPath = path(land, w: width, h: height, close: true)
        ctx.addPath(landPath); ctx.setFillColor(rgb(palette.land)); ctx.fillPath(using: .evenOdd)

        ctx.addPath(path(borders, w: width, h: height, close: false))
        ctx.setStrokeColor(rgb(palette.ink, palette.borders)); ctx.setLineWidth(1.3 * s); ctx.strokePath()

        ctx.addPath(landPath)
        ctx.setStrokeColor(rgb(palette.coast)); ctx.setLineWidth(2.0 * s); ctx.setLineJoin(.round); ctx.strokePath()

        guard let texture = ctx.makeImage() else { return nil }

        // Land mask.
        let mw = Result.maskWidth, mh = Result.maskHeight
        var mask = [UInt8](repeating: 0, count: mw * mh)
        mask.withUnsafeMutableBytes { buf in
            guard let m = CGContext(data: buf.baseAddress, width: mw, height: mh, bitsPerComponent: 8, bytesPerRow: mw,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            m.translateBy(x: 0, y: CGFloat(mh)); m.scaleBy(x: 1, y: -1)
            m.addPath(path(land, w: mw, h: mh, close: true)); m.setFillColor(gray: 1, alpha: 1); m.fillPath(using: .evenOdd)
        }
        // CGContext memory rows run top to bottom for this flipped drawing, matching Raster rows.
        return Result(texture: texture, landMask: mask)
    }

    /// Land (255) and sea (0) for one region, rows from the north, drawn from the coastlines at full detail.
    static func landMask(_ r: Region, width: Int, height: Int) -> [UInt8] {
        var mask = [UInt8](repeating: 0, count: width * height)
        mask.withUnsafeMutableBytes { buf in
            guard let m = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            m.translateBy(x: 0, y: CGFloat(height)); m.scaleBy(x: 1, y: -1)
            let w = CGFloat(width), h = CGFloat(height)
            func path(_ rings: [[CGPoint]]) -> CGPath {
                let p = CGMutablePath()
                for ring in rings where ring.count > 1 {
                    p.addLines(between: ring.map { CGPoint(x: ($0.x - r.west) / (r.east - r.west) * w, y: (r.north - $0.y) / (r.north - r.south) * h) })
                    p.closeSubpath()
                }
                return p
            }
            let detail = DetailMap.shared
            m.addPath(path(detail?.land.rings(in: r) ?? land)); m.setFillColor(gray: 1, alpha: 1); m.fillPath(using: .evenOdd)
            m.addPath(path(detail?.lakes.rings(in: r) ?? [])); m.setFillColor(gray: 0, alpha: 1); m.fillPath(using: .evenOdd)
        }
        return mask
    }

    private static func rgb(_ c: (UInt8, UInt8, UInt8), _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: a)
    }

    /// Every ring or line of a GeoJSON file, as (lon, lat) points.
    private static func loadRings(_ name: String) -> [[CGPoint]] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "geojson"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = json["features"] as? [[String: Any]] else { return [] }

        func ring(_ any: Any) -> [CGPoint] {
            (any as? [[Double]] ?? []).compactMap { $0.count >= 2 ? CGPoint(x: $0[0], y: $0[1]) : nil }
        }
        var out: [[CGPoint]] = []
        for f in features {
            guard let g = f["geometry"] as? [String: Any], let type = g["type"] as? String, let coords = g["coordinates"] else { continue }
            switch type {
            case "Polygon", "MultiLineString":
                for r in coords as? [Any] ?? [] { out.append(ring(r)) }
            case "MultiPolygon":
                for poly in coords as? [Any] ?? [] { for r in poly as? [Any] ?? [] { out.append(ring(r)) } }
            case "LineString":
                out.append(ring(coords))
            default: break
            }
        }
        return out
    }
}
