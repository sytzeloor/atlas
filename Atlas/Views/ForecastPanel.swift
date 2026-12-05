import SwiftUI

/// The sheet: one sentence when collapsed, the full forecast when pulled up. One scrolling page, no tabs.
struct ForecastPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let place = model.selected {
                    if let f = model.forecasts[place.id] {
                        NowHeader(forecast: f)
                        Text(f.summary(in: model.units))
                            .font(.serifScaled(17))
                            .foregroundStyle(Theme.ink)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)
                        if Date().timeIntervalSince(f.fetchedAt) > 45 * 60 {
                            Label("Forecast from \(GlobeScreen.clock(f.fetchedAt, .current)). It will update when Atlas can reach the forecast service.",
                                  systemImage: "clock.arrow.circlepath")
                                .font(.ui(13)).foregroundStyle(Theme.inkSoft)
                                .padding(.top, 10)
                        }
                        if place.isPin { PinActions().padding(.top, 14) }
                        PlaceTabs().padding(.top, 14)
                        Part("Rain, next three hours") { NowcastChart(forecast: f) }
                        Part("Next 24 hours") { HourStrip(forecast: f) }
                        Part("Ten days") { DayList(forecast: f) }
                        Part("Today in detail") { DetailGrid(forecast: f) }
                        Part("Sun and moon") { AlmanacPanel(forecast: f, latitude: place.latitude) }
                        if let air = model.air[place.id], air.index(us: false) != nil || !air.pollen.isEmpty {
                            Part(air.pollen.isEmpty ? "Air" : "Air and pollen") { AirPanel(air: air) }
                        }
                        Text("Forecast by Open-Meteo.com (CC BY 4.0) using national weather services' models. Air quality from CAMS via Open-Meteo. Clouds from NASA GIBS and EUMETSAT. Rain on the globe from NASA IMERG. Place names from GeoNames (CC BY 4.0); relief from Mapzen terrain tiles (SRTM, GMTED2010, ETOPO1); street map by Apple Maps.")
                            .font(.ui(11.5))
                            .foregroundStyle(Theme.faint)
                            .padding(.top, 22)
                    } else if let message = model.failures[place.id] {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(place.name).font(.serifScaled(28, .medium))
                            Text(message).font(.ui(15)).foregroundStyle(Theme.inkSoft)
                            Button("Try again") { Task { await model.refresh(place, force: true) } }
                                .font(.ui(15, weight: .semibold))
                            PlaceTabs().padding(.top, 6)
                        }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Getting the forecast for \(place.name)").font(.serifScaled(17)).foregroundStyle(Theme.inkSoft)
                        }
                        .padding(.vertical, 24)
                        PlaceTabs()
                    }
                } else {
                    EmptyStart()
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 26)
            .padding(.bottom, 32)
            .frame(maxWidth: 620, alignment: .leading)   // keep lines readable on a wide iPad drawer
            .frame(maxWidth: .infinity)
            .foregroundStyle(Theme.ink)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            // Pull down for the latest forecast of the place on screen.
            if let place = model.selected { await model.refresh(place, force: true) }
        }
        .sheet(isPresented: $model.showPlaces) { PlacesView() }
    }
}

private struct EmptyStart: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.locationUnavailable ? "Where shall we look?" : "Finding where you are")
                .font(.serifScaled(26, .medium))
            Text(model.locationUnavailable
                 ? "Location is off for Atlas, so add a place to see its weather. You can turn location on in Settings."
                 : "Atlas starts on your location. You can also add any place in the world.")
                .font(.ui(15)).foregroundStyle(Theme.inkSoft)
            Button("Add a place") { model.showPlaces = true }
                .font(.ui(15, weight: .semibold))
                .padding(.top, 4)
        }
    }
}

private struct Part<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(Theme.rule).frame(height: 1).padding(.bottom, 6)
            Text(title).font(.serifScaled(18, .semibold))
            content
        }
        .padding(.top, 22)
    }
}

// MARK: Now

private struct NowHeader: View {
    let forecast: Forecast
    @Environment(AppModel.self) private var model
    var body: some View {
        let c = forecast.current
        HStack(alignment: .bottom) {
            Text(model.units.temp(c.temperature))
                .font(.serifScaled(66))
                .kerning(-1)
                .padding(.bottom, -8)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: c.condition.symbol).font(.ui(18, weight: .light))
                    Text(c.condition.name).font(.ui(16, weight: .semibold))
                }
                if let t = forecast.today {
                    Text("High \(model.units.temp(t.high)) Low \(model.units.temp(t.low))")
                        .font(.ui(14)).foregroundStyle(Theme.inkSoft)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Keep or drop a spot tapped on the globe.
private struct PinActions: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 20) {
            Button { model.keepPin() } label: {
                Label("Add to my places", systemImage: "plus")
                    .font(.ui(15, weight: .semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().stroke(Theme.ink, lineWidth: 1))
            }
            Button("Remove pin") { model.dropPin() }
                .font(.ui(15))
                .foregroundStyle(Theme.inkSoft)
        }
        .foregroundStyle(Theme.ink)
    }
}

private struct PlaceTabs: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 18) {
                ForEach(model.places) { place in
                    let on = place.id == model.selected?.id
                    Button { model.select(place) } label: {
                        (place.isPin ? Text(Image(systemName: "mappin")) + Text(" " + place.name) : Text(place.name))
                            .font(.serifScaled(16))
                            .foregroundStyle(on ? Theme.ink : Theme.faint)
                            .underline(on, color: Theme.ink)
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Button { model.showPlaces = true } label: {
                    Text("Edit").font(.ui(14, weight: .semibold)).foregroundStyle(Theme.inkSoft)
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: Rain, next three hours

private struct NowcastChart: View {
    let forecast: Forecast
    @Environment(\.colorScheme) private var colorScheme
    private let maxValue = 1.2   // mm per 15 minutes; heavier rain sits at the top
    private let light = 0.25, moderate = 0.75

    var body: some View {
        let slots = forecast.nowcast
        let dry = slots.allSatisfy { $0.precipitation < 0.02 }
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                GeometryReader { geo in
                    let h = geo.size.height
                    ForEach([(light, "Light"), (moderate, "Moderate")], id: \.1) { v, label in
                        let y = h - h * v / maxValue
                        Path { p in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width - 64, y: y)) }
                            .stroke(Theme.rule, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        Text(label).font(.ui(10.5)).foregroundStyle(Theme.faint)
                            .position(x: geo.size.width - 30, y: y)
                    }
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(slots.enumerated()), id: \.offset) { _, s in
                            let v = min(s.precipitation, maxValue)
                            RoundedRectangle(cornerRadius: 2)
                                .fill((colorScheme == .dark ? Ramp.rainOnDark : Ramp.rain).color(v / maxValue))
                                .frame(height: max(v > 0.01 ? 3 : 0, h * v / maxValue))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(width: geo.size.width - 70, height: h, alignment: .bottom)
                }
                if dry {
                    Text("Dry for the next three hours")
                        .font(.serifScaled(16)).foregroundStyle(Theme.inkSoft)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 64)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.underline).frame(height: 1) }

            HStack {
                ForEach([0, 4, 8], id: \.self) { i in
                    if i < slots.count {
                        Text(i == 0 ? "Now" : forecast.time(slots[i].time))
                            .font(.ui(11)).foregroundStyle(Theme.faint)
                        if i < 8 { Spacer() }
                    }
                }
                Spacer().frame(width: 70)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Spoken.nowcast(forecast))
    }
}

// MARK: Next 24 hours

private struct HourStrip: View {
    let forecast: Forecast
    @Environment(AppModel.self) private var model
    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(Array(forecast.strip().enumerated()), id: \.offset) { i, item in
                    switch item {
                    case .hour(let h):
                        VStack(spacing: 6) {
                            Text(i == 0 ? "Now" : forecast.time(h.time)).font(.ui(12.5)).foregroundStyle(Theme.inkSoft)
                            Image(systemName: h.condition.symbol)
                                .font(.ui(19, weight: .light))
                                .frame(height: 24)
                            Text(model.units.temp(h.temperature)).font(.serifScaled(18))
                            // Room for the temperature curve, drawn across all the hours at once.
                            Color.clear.frame(height: TemperatureCurve.rowHeight)
                                .anchorPreference(key: TemperatureCurve.Points.self, value: .bounds) {
                                    [.init(temperature: h.temperature, bounds: $0)]
                                }
                            Text(h.precipitationProbability >= 20 ? "\(h.precipitationProbability)%" : " ")
                                .font(.ui(11.5, weight: .semibold)).foregroundStyle(Theme.rain)
                        }
                        .frame(width: TypeScale.scaled(48))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Spoken.hour(h, in: forecast, units: model.units, isNow: i == 0))
                    case .sun(let t, let rising):
                        // The sun's moment, set between the hours like a note in the margin.
                        VStack(spacing: 6) {
                            Text(forecast.time(t)).font(.ui(12.5)).foregroundStyle(Theme.inkSoft)
                            Image(systemName: rising ? "sunrise" : "sunset")
                                .font(.ui(19, weight: .light))
                                .frame(height: 24)
                            Text(rising ? "Sunrise" : "Sunset").font(.serifScaled(13)).italic()
                                .foregroundStyle(Theme.inkSoft)
                                .frame(height: TypeScale.scaled(22))
                                .lineLimit(1).fixedSize()
                            Color.clear.frame(height: TemperatureCurve.rowHeight)
                            Text(" ").font(.ui(11.5, weight: .semibold))
                        }
                        .frame(minWidth: TypeScale.scaled(58))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Spoken.sun(t, rising: rising, in: forecast))
                    }
                }
            }
            .backgroundPreferenceValue(TemperatureCurve.Points.self) { points in
                GeometryReader { g in
                    let rects = points.map { g[$0.bounds] }
                    let ys = TemperatureCurve.heights(points.map(\.temperature), top: rects.first?.minY ?? 0,
                                                      height: TemperatureCurve.rowHeight)
                    let points = zip(rects, ys).map { CGPoint(x: $0.midX, y: $1) }
                    TemperatureCurve.path(through: points)
                        .stroke(Theme.inkSoft.opacity(0.5), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
                    // A dot on each hour, so the line reads as a graph and not a rule.
                    Path { p in for c in points { p.addEllipse(in: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)) } }
                        .fill(Theme.inkSoft)
                }
                .accessibilityHidden(true)
            }
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -24)
        .contentMargins(.horizontal, 24, for: .scrollContent)
    }
}

/// A fine line through the hours' temperatures, so the day's rise and fall reads at a glance.
enum TemperatureCurve {
    static let rowHeight: CGFloat = 22

    struct Point { let temperature: Double; let bounds: Anchor<CGRect> }

    struct Points: PreferenceKey {
        static let defaultValue: [Point] = []
        static func reduce(value: inout [Point], nextValue: () -> [Point]) { value += nextValue() }
    }

    /// Where each temperature sits in a row: warmest at the top, coldest at the bottom, a flat day in the middle.
    /// A little room is left top and bottom so the line's stroke isn't cut.
    static func heights(_ temperatures: [Double], top: CGFloat, height: CGFloat) -> [CGFloat] {
        guard let lo = temperatures.min(), let hi = temperatures.max() else { return [] }
        let inset: CGFloat = 2, usable = height - 2 * inset
        // Small swings stay small: at least 3 degrees fill the row, so a day that barely changes looks flat.
        let span = max(hi - lo, 3), mid = (hi + lo) / 2
        return temperatures.map { t in top + inset + usable * CGFloat(0.5 - (t - mid) / span) }
    }

    /// A smooth line through the points, curving between them without overshooting.
    static func path(through points: [CGPoint]) -> Path {
        var p = Path()
        guard let first = points.first else { return p }
        p.move(to: first)
        for (a, b) in zip(points, points.dropFirst()) {
            let mx = (a.x + b.x) / 2
            p.addCurve(to: b, control1: CGPoint(x: mx, y: a.y), control2: CGPoint(x: mx, y: b.y))
        }
        return p
    }
}

// MARK: Ten days

private struct DayList: View {
    let forecast: Forecast
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var open: Int?

    var body: some View {
        let days = forecast.days
        let lo = days.map(\.low).min() ?? 0, hi = days.map(\.high).max() ?? 1
        VStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                VStack(spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.25)) { open = open == i ? nil : i }
                    } label: {
                        let name = Text(forecast.dayName(d, index: i)).font(.serifScaled(16))
                        let icon = Image(systemName: d.condition.symbol).font(.ui(17, weight: .light))
                        let chance = Text(d.precipitationProbability >= 20 ? "\(d.precipitationProbability)%" : "")
                            .font(.ui(12, weight: .semibold)).foregroundStyle(Theme.rain)
                        let low = Text(model.units.temp(d.low)).font(.ui(14)).foregroundStyle(Theme.faint)
                        let high = Text(model.units.temp(d.high)).font(.ui(14))
                        Group {
                        if typeSize.isAccessibilitySize {
                            // Too wide for one line: the day and its sky above, the temperatures below.
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) { name; Spacer(); icon; chance }
                                HStack(spacing: 8) { low; RangeBar(low: d.low, high: d.high, min: lo, max: hi); high }
                            }
                        } else {
                            HStack(spacing: 8) {
                                name.frame(width: TypeScale.scaled(92), alignment: .leading)
                                icon.frame(width: 24)
                                chance.frame(width: TypeScale.scaled(34), alignment: .leading)
                                low.frame(width: TypeScale.scaled(34), alignment: .trailing)
                                RangeBar(low: d.low, high: d.high, min: lo, max: hi)
                                high.frame(width: TypeScale.scaled(34), alignment: .trailing)
                            }
                        }
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Spoken.day(d, name: forecast.dayName(d, index: i), units: model.units))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(open == i ? "Hides the details" : "Shows the day hour by hour")
                    if open == i {
                        DayDetail(forecast: forecast, day: d)
                            .padding(.bottom, 12)
                            .transition(.opacity)
                    }
                }
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Theme.track).frame(height: 1) } }
            }
        }
    }
}

/// One day opened up: its hours, and rain, wind and sun in figures.
private struct DayDetail: View {
    let forecast: Forecast
    let day: Forecast.Day
    @Environment(AppModel.self) private var model

    var body: some View {
        // Every third hour keeps the row calm; past hours of today are left out.
        let hours = forecast.hours(on: day).filter { $0.time > Date().addingTimeInterval(-3600) }
        let shown = hours.enumerated().filter { $0.offset % 3 == 0 }.map(\.element)
        VStack(alignment: .leading, spacing: 12) {
            if !shown.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(shown.prefix(8).enumerated()), id: \.offset) { _, h in
                        VStack(spacing: 5) {
                            Text(forecast.time(h.time)).font(.ui(11.5)).foregroundStyle(Theme.inkSoft)
                            Image(systemName: h.condition.symbol).font(.ui(16, weight: .light)).frame(height: 20)
                            Text(model.units.temp(h.temperature)).font(.serifScaled(15))
                            Text(h.precipitationProbability >= 20 ? "\(h.precipitationProbability)%" : " ")
                                .font(.ui(10.5, weight: .semibold)).foregroundStyle(Theme.rain)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            let facts = Self.facts(day, forecast: forecast, units: model.units)
            HStack(alignment: .top, spacing: 16) {
                ForEach(facts, id: \.0) { k, v in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(k).font(.ui(11.5)).foregroundStyle(Theme.faint)
                        Text(v).font(.serifScaled(15))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.top, 4)
    }

    static func facts(_ d: Forecast.Day, forecast: Forecast, units: Units) -> [(String, String)] {
        var out: [(String, String)] = []
        out.append(("Rain", d.precipitationSum.map { $0 < 0.05 ? "None" : units.rainAmount($0) } ?? "–"))
        if let w = d.windMax {
            out.append(("Wind up to", units.windSpeed(w) + (d.windDirection.map { " " + Compass.point($0) } ?? "")))
        }
        out.append(("Sun", [d.sunrise, d.sunset].compactMap { $0.map(forecast.time) }.joined(separator: "–")))
        if let uv = d.uvMax { out.append(("UV", "\(Int(uv.rounded()))")) }
        return out
    }
}

enum Compass {
    /// "N", "NE", … for a direction the wind comes from, in degrees.
    static func point(_ degrees: Double) -> String {
        let d = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int((d + 22.5) / 45) % 8]
    }
}

private struct RangeBar: View {
    let low: Double, high: Double, min: Double, max: Double
    var body: some View {
        GeometryReader { geo in
            let span = Swift.max(max - min, 1)
            let x0 = (low - min) / span * geo.size.width, x1 = (high - min) / span * geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule()
                    .fill(LinearGradient(colors: [Ramp.temperature.color(low), Ramp.temperature.color(high)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: Swift.max(x1 - x0, 6))
                    .offset(x: x0)
            }
        }
        .frame(height: 5)
    }
}

// MARK: Today in detail

private struct DetailGrid: View {
    let forecast: Forecast
    @Environment(AppModel.self) private var model
    var body: some View {
        let c = forecast.current, today = forecast.today
        let compass = Compass.point(c.windDirection)
        let items: [(String, String)] = [
            ("Feels like", model.units.temp(c.apparentTemperature)),
            ("Wind", "\(model.units.windSpeed(c.windSpeed)) \(compass)"),
            ("Humidity", "\(Int(c.humidity.rounded()))%"),
            ("UV index", "\(Int((today?.uvMax ?? c.uvIndex ?? 0).rounded())) max"),
            ("Rain today", today?.precipitationSum.map(model.units.rainAmount) ?? "–"),
            ("Wind up to", today?.windMax.map(model.units.windSpeed) ?? "–"),
            ("Pressure", "\(Int(c.pressure.rounded())) hPa"),
            ("Visibility", c.visibility.map(model.units.distance) ?? "–"),
        ]
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 20), GridItem(.flexible())], spacing: 0) {
            ForEach(items, id: \.0) { k, v in
                VStack(alignment: .leading, spacing: 1) {
                    Text(k).font(.ui(12.5)).foregroundStyle(Theme.faint)
                    HStack(spacing: 6) {
                        Text(v).font(.serifScaled(20))
                        if k == "Wind" {
                            // Which way the air is going: the wind is named for where it comes from.
                            Image(systemName: "arrow.down")
                                .font(.ui(13, weight: .semibold))
                                .foregroundStyle(Theme.inkSoft)
                                .rotationEffect(.degrees(c.windDirection))
                                .accessibilityHidden(true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.track).frame(height: 1) }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: Sun and moon

private struct AlmanacPanel: View {
    let forecast: Forecast
    let latitude: Double
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let now = Date()
        let today = forecast.today
        let hours = Almanac.dayLength(latitude: latitude, on: today?.sunrise ?? now)
        let phase = Almanac.phase(at: now)
        let lit = Almanac.illumination(at: now)
        let full = Almanac.nextFullMoon(after: now), new = Almanac.nextNewMoon(after: now)
        let (soon, soonName) = full < new ? (full, "Full moon") : (new, "New moon")
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                                                  : AnyLayout(HStackLayout(alignment: .top, spacing: 20))
        layout {
            VStack(alignment: .leading, spacing: 3) {
                Text("Daylight").font(.ui(12.5)).foregroundStyle(Theme.faint)
                Text(Almanac.duration(hours: hours)).font(.serifScaled(20))
                if let change = Almanac.change(latitude: latitude, on: today?.sunrise ?? now) {
                    Text(change).font(.ui(13)).foregroundStyle(Theme.inkSoft)
                }
                if let rise = today?.sunrise, let set = today?.sunset {
                    Text("\(forecast.time(rise)) to \(forecast.time(set))").font(.ui(13)).foregroundStyle(Theme.inkSoft)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(alignment: .top, spacing: 12) {
                MoonView(illumination: lit, waxing: Almanac.isWaxing(at: now), southern: latitude < 0)
                    .frame(width: 40, height: 40)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(phase.rawValue).font(.serifScaled(18))
                    Text("\(Int((lit * 100).rounded()))% lit").font(.ui(13)).foregroundStyle(Theme.inkSoft)
                    Text("\(soonName) \(forecast.weekday(soon))").font(.ui(13)).foregroundStyle(Theme.inkSoft)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
}

/// The moon as an engraver would draw it: the lit part in paper white, the rest in shadow.
struct MoonView: View {
    let illumination: Double
    let waxing: Bool
    /// Seen from the southern hemisphere the moon is lit from the other side.
    var southern = false

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            ctx.fill(disc, with: .color(Theme.ink.opacity(0.78)))
            ctx.fill(Self.litPath(center: c, radius: r, illumination: illumination, rightSide: waxing != southern),
                     with: .color(Color(red: 0.96, green: 0.95, blue: 0.90)))
            ctx.stroke(disc, with: .color(Theme.ink.opacity(0.5)), lineWidth: 0.75)
        }
    }

    /// The lit region: a half disc on the sunward side, plus or minus the half-ellipse of the terminator.
    static func litPath(center c: CGPoint, radius r: CGFloat, illumination k: Double, rightSide: Bool) -> Path {
        var p = Path()
        let side: CGFloat = rightSide ? 1 : -1
        // The terminator's half-width: r at new and full, 0 at the quarters.
        let w = r * CGFloat(abs(1 - 2 * k))
        let steps = 48
        // Limb: from top to bottom along the lit side.
        for i in 0...steps {
            let t = Double(i) / Double(steps) * .pi
            let pt = CGPoint(x: c.x + side * r * CGFloat(sin(t)), y: c.y - r * CGFloat(cos(t)))
            i == 0 ? p.move(to: pt) : p.addLine(to: pt)
        }
        // Terminator: from bottom back to top; bulging toward the dark side when more than half is lit.
        let bulge: CGFloat = k > 0.5 ? -side : side
        for i in 0...steps {
            let t = Double(i) / Double(steps) * .pi
            p.addLine(to: CGPoint(x: c.x + bulge * w * CGFloat(sin(t)), y: c.y + r * CGFloat(cos(t))))
        }
        p.closeSubpath()
        return p
    }
}

// MARK: Air

private struct AirPanel: View {
    let air: AirQuality
    @Environment(AppModel.self) private var model

    var body: some View {
        let us = model.units.temperature == .fahrenheit
        VStack(alignment: .leading, spacing: 14) {
            if let idx = air.index(us: us) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(idx.level).font(.serifScaled(22, .medium))
                        Spacer()
                        Text("\(us && air.usAQI != nil ? "US" : "European") index \(idx.value)")
                            .font(.ui(13)).foregroundStyle(Theme.inkSoft)
                    }
                    AirBar(fraction: idx.fraction)
                }
                .accessibilityElement(children: .combine)
                let parts: [(String, Double?)] = [("PM2.5", air.pm25), ("PM10", air.pm10), ("Ozone", air.ozone), ("NO\u{2082}", air.nitrogenDioxide)]
                HStack(alignment: .top, spacing: 16) {
                    ForEach(parts.filter { $0.1 != nil }, id: \.0) { k, v in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(k).font(.ui(11.5)).foregroundStyle(Theme.faint)
                            Text("\(Int((v ?? 0).rounded()))").font(.serifScaled(17))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .accessibilityElement(children: .combine)
                Text("Micrograms per cubic metre of air.").font(.ui(11.5)).foregroundStyle(Theme.faint)
            }
            if !air.pollen.isEmpty {
                VStack(spacing: 0) {
                    ForEach(air.pollen) { p in
                        HStack {
                            Text(p.kind).font(.serifScaled(16))
                            Spacer()
                            Text(p.level).font(.ui(14, weight: .semibold))
                                .foregroundStyle(p.grains >= 50 ? Theme.ink : Theme.inkSoft)
                        }
                        .padding(.vertical, 7)
                        .overlay(alignment: .top) { Rectangle().fill(Theme.track).frame(height: 1) }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// Good to bad, from sage green to deep plum, with a mark where the air is now.
private struct AirBar: View {
    let fraction: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(colors: [
                    Color(red: 0.55, green: 0.72, blue: 0.55), Color(red: 0.86, green: 0.80, blue: 0.42),
                    Color(red: 0.88, green: 0.58, blue: 0.36), Color(red: 0.78, green: 0.32, blue: 0.32),
                    Color(red: 0.48, green: 0.24, blue: 0.42),
                ], startPoint: .leading, endPoint: .trailing))
                .frame(height: 5)
                Circle().fill(Theme.paper).frame(width: 13, height: 13)
                    .overlay(Circle().stroke(Theme.ink, lineWidth: 2))
                    .offset(x: max(0, min(geo.size.width - 13, fraction * geo.size.width - 6.5)))
            }
            .frame(height: 13)
        }
        .frame(height: 13)
    }
}
