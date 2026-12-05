// Packs GeoNames cities5000.txt (CC BY 4.0, https://download.geonames.org/export/dump/) into
// Atlas/Resources/cities.bin, the towns and cities drawn on the globe as you zoom in.
//   swift scripts/pack-cities.swift cities5000.txt Atlas/Resources/cities.bin
//
// Format: "ATC1", a UInt32 count, then per place, most important first:
// Float32 latitude, Float32 longitude, UInt32 population, UInt8 flags (1 capital, 2 regional seat),
// two ASCII bytes of country code, UInt8 name length and that many bytes of UTF-8 name. Little-endian.
import Foundation

let args = CommandLine.arguments
guard args.count == 3, let text = try? String(contentsOfFile: args[1], encoding: .utf8) else {
    print("usage: swift pack-cities.swift cities5000.txt out.bin"); exit(1)
}

struct City { let name: String; let lat: Float; let lon: Float; let pop: UInt32; let flags: UInt8; let cc: String
    var score: Double { Double(pop) * (flags & 1 != 0 ? 4 : flags & 2 != 0 ? 1.5 : 1) }
}
// Districts of a bigger city, and places that no longer are.
let skip: Set<String> = ["PPLX", "PPLH", "PPLQ", "PPLW", "PPLCH"]
var cities: [City] = []
for line in text.split(separator: "\n") {
    let f = line.split(separator: "\t", omittingEmptySubsequences: false)
    guard f.count > 14, !skip.contains(String(f[7])),
          let lat = Float(f[4]), let lon = Float(f[5]), let pop = UInt32(f[14]) else { continue }
    let code = String(f[7])
    let flags: UInt8 = code == "PPLC" ? 1 : (code == "PPLA" ? 2 : 0)
    var name = String(f[1])
    while name.utf8.count > 60 { name.removeLast() }
    cities.append(City(name: name, lat: lat, lon: lon, pop: pop, flags: flags, cc: String(f[8]).padding(toLength: 2, withPad: " ", startingAt: 0)))
}
cities.sort { $0.score > $1.score }

var out = Data("ATC1".utf8)
func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
func f32(_ v: Float) { u32(v.bitPattern) }
u32(UInt32(cities.count))
for c in cities {
    f32(c.lat); f32(c.lon); u32(c.pop); out.append(c.flags)
    out.append(contentsOf: Array(c.cc.utf8.prefix(2)))
    let n = Array(c.name.utf8)
    out.append(UInt8(n.count)); out.append(contentsOf: n)
}
try! out.write(to: URL(fileURLWithPath: args[2]))
print("\(cities.count) places, \(out.count / 1024) KB")
