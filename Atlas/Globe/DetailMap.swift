import CoreGraphics
import Foundation

/// Natural Earth 1:10m land, borders and lakes (public domain) for close-zoom patches.
/// Packed by `scripts/pack-coastlines.py` into `coast10m.bin`: "ATL1", a layer count, then per layer a
/// ring count and per ring a point count and that many little-endian Float32 (lon, lat) pairs.
struct DetailMap: Sendable {
    struct Layer: Sendable {
        let rings: [[CGPoint]]
        /// Each ring's bounding box in degrees, to skip what is off the patch.
        let boxes: [CGRect]

        init(_ rings: [[CGPoint]]) {
            self.rings = rings
            boxes = rings.map { ring in
                var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
                for p in ring { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
                return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
        }

        /// The rings that reach into a region.
        func rings(in r: BaseMap.Region) -> [[CGPoint]] {
            let box = CGRect(x: r.west, y: r.south, width: r.east - r.west, height: r.north - r.south)
            return zip(rings, boxes).compactMap { $1.intersects(box) ? $0 : nil }
        }
    }

    let land: Layer, borders: Layer, lakes: Layer

    /// Loaded on first use, off the main thread (patches are drawn in the background).
    static let shared: DetailMap? = {
        guard let url = Bundle.main.url(forResource: "coast10m", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return parse(data)
    }()

    static func parse(_ data: Data) -> DetailMap? {
        var offset = 0
        func u32() -> Int? {
            guard offset + 4 <= data.count else { return nil }
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
            offset += 4
            return Int(UInt32(littleEndian: v))
        }
        guard data.count >= 8, data.prefix(4) == Data("ATL1".utf8) else { return nil }
        offset = 4
        guard let layerCount = u32(), layerCount >= 3 else { return nil }
        var layers: [Layer] = []
        for _ in 0..<layerCount {
            guard let ringCount = u32() else { return nil }
            var rings: [[CGPoint]] = []
            rings.reserveCapacity(ringCount)
            for _ in 0..<ringCount {
                guard let n = u32(), offset + n * 8 <= data.count else { return nil }
                let ring: [CGPoint] = data.withUnsafeBytes { buf in
                    (0..<n).map { i in
                        let lon = Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: offset + i * 8, as: UInt32.self)))
                        let lat = Float(bitPattern: UInt32(littleEndian: buf.loadUnaligned(fromByteOffset: offset + i * 8 + 4, as: UInt32.self)))
                        return CGPoint(x: CGFloat(lon), y: CGFloat(lat))
                    }
                }
                offset += n * 8
                rings.append(ring)
            }
            layers.append(Layer(rings))
        }
        return DetailMap(land: layers[0], borders: layers[1], lakes: layers[2])
    }
}
