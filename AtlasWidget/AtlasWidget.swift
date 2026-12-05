import SwiftUI
import WidgetKit

@main
struct AtlasWidgets: WidgetBundle {
    var body: some Widget { AtlasWidget() }
}

struct AtlasWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AtlasWeather", provider: Provider()) { entry in
            WidgetView(entry: entry)
                .containerBackground(for: .widget) { Palette.paper }
        }
        .configurationDisplayName("Atlas")
        .description("The weather where you last looked in Atlas.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    /// nil until Atlas has been opened once.
    let content: WidgetContent?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now, content: .sample) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        if context.isPreview { return completion(Entry(date: .now, content: .sample)) }
        Task { completion(await load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            let entry = await load()
            // Fresh weather every half hour; WidgetKit may stretch this to save battery.
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }

    /// A fresh forecast for the shared place, or the app's last answer when the network is away.
    private func load() async -> Entry {
        guard let s = SharedStore.load() else { return Entry(date: .now, content: nil) }
        var forecast: Forecast?
        // A recent answer (from the app, or another widget size) is used as it is: no need to ask again.
        if SharedStore.isFresh(s), let data = s.forecast, let at = s.fetchedAt {
            forecast = try? OpenMeteo.parseForecast(data, fetchedAt: at).0
        }
        if forecast == nil, let data = try? await OpenMeteo.forecastData(latitude: s.place.latitude, longitude: s.place.longitude),
           let parsed = try? OpenMeteo.parseForecast(data).0 {
            forecast = parsed
            SharedStore.storeForecast(data, fetchedAt: parsed.fetchedAt, for: s.place)
        }
        if forecast == nil, let data = s.forecast {
            forecast = try? OpenMeteo.parseForecast(data, fetchedAt: s.fetchedAt ?? .now).0
        }
        return Entry(date: .now, content: forecast.map { WidgetContent.make($0, place: s.place, units: s.units) })
    }
}

enum Palette {
    static let paper = Color(light: 0xF6F8F9, dark: 0x111A21)
    static let ink = Color(light: 0x1F3442, dark: 0xE4EBEE)
    static let soft = Color(light: 0x5D7383, dark: 0x9FB1BD)
}

extension Color {
    init(light: Int, dark: Int) {
        self.init(uiColor: UIColor { t in
            let v = t.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
}

struct WidgetView: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let c = entry.content {
            switch family {
            case .accessoryInline:
                Label("\(c.place) \(c.temperature), \(c.condition.lowercased())", systemImage: c.symbol)
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.place).font(.headline).widgetAccentable()
                    Label("\(c.temperature) \(c.condition)", systemImage: c.symbol)
                    Text(c.highLow).foregroundStyle(.secondary)
                }
            case .systemMedium:
                HStack(alignment: .top, spacing: 16) {
                    Now(c: c)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(c.summary).font(.system(size: 13, design: .serif)).foregroundStyle(Palette.ink)
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        HStack(spacing: 6) {
                            ForEach(Array(c.hours.prefix(4).enumerated()), id: \.offset) { _, h in
                                VStack(spacing: 3) {
                                    Text(h.label).font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.soft)
                                        .lineLimit(1).minimumScaleFactor(0.8)
                                    Image(systemName: h.symbol).font(.system(size: 13, weight: .light)).frame(height: 15)
                                    Text(h.temperature).font(.system(size: 13, design: .serif))
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .foregroundStyle(Palette.ink)
                    }
                }
            default:
                Now(c: c)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Atlas").font(.system(size: 17, design: .serif))
                Text("Open Atlas once to see the weather here.").font(.system(size: 12)).foregroundStyle(Palette.soft)
            }
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// The place, the temperature in large serif figures, the sky and the day's range.
private struct Now: View {
    let c: WidgetContent
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if c.isCurrentLocation { Image(systemName: "location.fill").font(.system(size: 9)) }
                Text(c.place).font(.system(size: 14, weight: .semibold, design: .serif)).lineLimit(1)
            }
            Text(c.temperature).font(.system(size: 40, weight: .light, design: .serif)).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Label(c.condition, systemImage: c.symbol).font(.system(size: 12)).lineLimit(1)
            Text(c.staleNote ?? c.highLow).font(.system(size: 12)).foregroundStyle(Palette.soft)
        }
        .foregroundStyle(Palette.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
