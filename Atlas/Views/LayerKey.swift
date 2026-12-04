import SwiftUI

/// A small scale key for the globe layer, set like the key in the corner of a printed map.
struct LayerKey: Equatable {
    struct Mark: Equatable { let position: Double; let text: String }
    /// Colours along the bar, left to right, as (r, g, b) in 0–255.
    let colors: [RGB]
    let marks: [Mark]
    /// An extra swatch after the bar (snow on the rain layer).
    let swatch: (color: RGB, text: String)?

    typealias RGB = (Double, Double, Double)

    static func == (a: LayerKey, b: LayerKey) -> Bool {
        a.marks == b.marks && a.colors.count == b.colors.count && a.swatch?.text == b.swatch?.text
    }

    /// The key for a layer, or nil when the layer explains itself (white cloud on the map).
    static func make(_ layer: GlobeLayer, units: Units, dark: Bool) -> LayerKey? {
        switch layer {
        case .clouds:
            return nil
        case .rain:
            let ramp = dark ? Ramp.rainOnDark : Ramp.rain
            return LayerKey(colors: stride(from: 0.0, through: 1, by: 0.25).map { ramp.rgb($0) },
                            marks: [.init(position: 0, text: "Light"), .init(position: 1, text: "Heavy")],
                            swatch: ((0xD3, 0xD6, 0xEE), "Snow"))
        case .temperature:
            // Three marks spread evenly along the bar: -10, 10 and 30 °C, however they are shown.
            return evenly([-10, 10, 30], ramp: .temperature, text: units.temp)
        case .wind:
            return evenly([10, 50, 90], ramp: .wind, text: units.windSpeed)
        }
    }
}

extension LayerKey {
    /// A bar from the first value to the last, with a mark at each value.
    static func evenly(_ values: [Double], ramp: Ramp, text: (Double) -> String) -> LayerKey {
        let lo = values.first!, hi = values.last!
        return LayerKey(colors: (0...8).map { ramp.rgb(lo + (hi - lo) * Double($0) / 8) },
                        marks: values.map { .init(position: ($0 - lo) / (hi - lo), text: text($0)) },
                        swatch: nil)
    }
}

struct LayerKeyView: View {
    let key: LayerKey
    private let width: CGFloat = 150

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Capsule()
                    .fill(LinearGradient(colors: key.colors.map { Color(.sRGB, red: $0.0 / 255, green: $0.1 / 255, blue: $0.2 / 255) },
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: width, height: 5)
                HStack(spacing: 0) {
                    ForEach(Array(key.marks.enumerated()), id: \.offset) { i, m in
                        if i > 0 { Spacer(minLength: 4) }
                        Text(m.text).fixedSize()
                    }
                }
                .frame(width: width, alignment: .leading)
            }
            if let s = key.swatch {
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(Color(.sRGB, red: s.color.0 / 255, green: s.color.1 / 255, blue: s.color.2 / 255))
                        .frame(width: 22, height: 5)
                    Text(s.text)
                }
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(Theme.inkSoft)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.paper.opacity(0.85)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Key: " + (key.marks.map(\.text) + [key.swatch?.text].compactMap { $0 }).joined(separator: ", "))
    }
}
