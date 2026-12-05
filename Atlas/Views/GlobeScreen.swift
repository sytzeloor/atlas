import SwiftUI

struct GlobeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    let bottomInset: CGFloat
    /// Where the header ends, from the top of the screen; labels stay below it.
    @State private var headerBottom: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            ZStack(alignment: .bottomTrailing) {
                // The globe runs up under the header, which fades over it.
                Group {
                    GlobeView(controller: model.globe)
                        .accessibilityElement()
                        .accessibilityLabel("Globe")
                        .accessibilityHint("Double-tap a spot to zoom in on it")
                        .accessibilityZoomAction { action in
                            model.globe.zoom(by: action.direction == .zoomIn ? 1 / 2.6 : 2.6)
                        }
                    GlobeLabels(topInset: headerBottom)
                }
                .ignoresSafeArea(edges: .top)
                VStack(alignment: .leading, spacing: 8) {
                    if model.lapse != nil { LapsePlayer().transition(.opacity) }
                    if let key = LayerKey.make(model.layer, units: model.units, dark: colorScheme == .dark) {
                        LayerKeyView(key: key).allowsHitTesting(false).transition(.opacity)
                    }
                }
                .padding(.leading, 20).padding(.bottom, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                if model.globe.isZoomedIn {
                    Button { model.globe.zoomOut() } label: {
                        Image(systemName: "globe")
                            .font(.system(size: 19, weight: .light))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Theme.paper))
                    }
                    .padding(20)
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    .accessibilityLabel("Show the whole globe")
                }
            }
            .animation(.easeOut(duration: 0.2), value: model.globe.isZoomedIn)
            .animation(.easeOut(duration: 0.2), value: model.layer)
            .animation(.easeOut(duration: 0.2), value: model.lapse == nil)
            .padding(.bottom, bottomInset)

            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                LayerPicker()
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { headerBottom = $0 }
            .padding(.bottom, 34)
            .background {
                LinearGradient(stops: [.init(color: Theme.mist, location: 0), .init(color: Theme.mist.opacity(0.92), location: 0.45),
                                       .init(color: Theme.mist.opacity(0.6), location: 0.72), .init(color: Theme.mist.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            }
        }
        .background(Theme.mist.ignoresSafeArea())
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 1) {
                if let place = model.selected {
                    Group {
                        if place.isCurrentLocation {
                            Label("My location", systemImage: "location.fill").labelStyle(SmallIconLabel())
                        } else if place.isPin {
                            Label(place.region ?? "Dropped pin", systemImage: "mappin").labelStyle(SmallIconLabel())
                        } else if let tz = model.forecasts[place.id]?.timeZone ?? place.timeZone {
                            TimelineView(.everyMinute) { ctx in
                                Text("\(Self.clock(ctx.date, tz)) local time")
                            }
                        } else {
                            Text(place.region ?? " ")
                        }
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.inkSoft)
                    Text(place.name)
                        .font(.serif(34, .medium))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                } else {
                    Text("Atlas").font(.serif(34, .medium)).foregroundStyle(Theme.ink)
                }
            }
            Spacer()
            Button { model.showPlaces = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Theme.paper))
            }
            .accessibilityLabel("Add a place")
        }
    }

    static func clock(_ date: Date, _ tz: TimeZone) -> String {
        let f = DateFormatter(); f.timeZone = tz; f.dateFormat = "HH:mm"
        return f.string(from: date)
    }
}

struct SmallIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon.font(.system(size: 10)); configuration.title }
    }
}

struct LayerPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // Side by side when there is room; on a phone the note about the data drops below the layers.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 16) { layers; Spacer(minLength: 12); status }
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    layers
                    ScrollView(.horizontal) { layers }.scrollIndicators(.hidden)
                }
                status
            }
        }
    }

    private var layers: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            ForEach(GlobeLayer.allCases) { layer in
                let on = model.layer == layer
                Button { model.layer = layer } label: {
                    Text(layer.title)
                        .font(.serif(16))
                        .foregroundStyle(on ? Theme.ink : Theme.faint)
                        .underline(on, color: Theme.ink)
                        .lineLimit(1)
                        .fixedSize()
                }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 10) {
            if model.layerLoading {
                ProgressView().controlSize(.mini).frame(height: 14)
            } else {
                Text(model.layerStamp).font(.system(size: 11.5)).foregroundStyle(Theme.faint).lineLimit(1).fixedSize()
            }
            if TimeLapse.supports(model.layer) && model.lapse == nil {
                if let p = model.lapseLoading {
                    ProgressView(value: p).progressViewStyle(.linear).tint(Theme.inkSoft).frame(width: 46)
                        .accessibilityLabel("Loading the last hours")
                } else {
                    Button { model.playLapse() } label: {
                        Label(model.layer == .rain ? "Play recent hours" : "Play last 3 hours", systemImage: "play.fill")
                            .labelStyle(SmallIconLabel())
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.inkSoft)
                            .lineLimit(1).fixedSize()
                    }
                    .disabled(model.layerLoading)
                }
            }
        }
    }
}

/// Place names on the globe, set like the city names on a printed map: the user's own places, and the towns and
/// cities around them, more and smaller ones the closer you zoom. Close in, each town shows its weather now.
struct GlobeLabels: View {
    @Environment(AppModel.self) private var model
    /// The top of the screen under the header, where no label goes.
    var topInset: CGFloat = 0

    private struct Item: Identifiable {
        enum Kind { case place(Place), city(Int32, City) }
        let id: String
        let kind: Kind
        let point: CGPoint
        let offset: CGSize
        let selected: Bool
        let text: String
        let weather: OpenMeteo.Now?
        let rank: Int   // 0 the user's places, 1 big cities and capitals, 2 cities, 3 towns
    }

    var body: some View {
        GeometryReader { geo in
            let (items, wanted) = layout(size: geo.size)
            ZStack(alignment: .topLeading) {
                ForEach(items) { item in
                    Button { tap(item) } label: { label(item) }
                        .buttonStyle(.plain)
                        .position(item.point)
                        .accessibilityLabel(spoken(item))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: wanted) { _, shown in model.wantNearby(shown) }
        }
    }

    private var close: Bool { model.globe.viewKilometres <= AppModel.nearbyBelowKilometres }

    private func tap(_ item: Item) {
        switch item.kind {
        case .place(let p): model.select(p)
        case .city(_, let c): model.inspect(city: c)
        }
    }

    private func spoken(_ item: Item) -> String {
        var name = item.text
        if case .city(_, let c) = item.kind { name = c.name }
        guard let w = item.weather else { return name }
        return "\(name), \(w.condition.name), \(model.units.temp(w.temperature))"
    }

    @ViewBuilder private func label(_ item: Item) -> some View {
        if case .city = item.kind, item.text.isEmpty, let w = item.weather {
            // Over the street map, which names the town itself: just its weather, beside the town's dot.
            HStack(spacing: 3) {
                chip(w)
                Circle().fill(Theme.ink.opacity(0.75)).frame(width: 5, height: 5)
            }
            .offset(item.offset)
        } else {
            atlasLabel(item)
        }
    }

    private func chip(_ w: OpenMeteo.Now) -> some View {
            HStack(spacing: 3) {
                Image(systemName: w.condition.symbol).font(.system(size: 11)).symbolRenderingMode(.hierarchical)
                Text(model.units.temp(w.temperature)).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 6).padding(.vertical, 2.5)
            .background(Capsule().fill(Theme.paper.opacity(0.88)))
            .overlay(Capsule().stroke(Theme.rule, lineWidth: 0.5))
            .fixedSize()
            .frame(width: 50, alignment: .trailing)
    }

    @ViewBuilder private func atlasLabel(_ item: Item) -> some View {
        ZStack {
            switch item.kind {
            case .place(let place) where place.isPin:
                // A dropped pin: a hollow mark, unlike the solid dots of saved places.
                Image(systemName: "mappin")
                    .font(.system(size: item.selected ? 17 : 14, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .shadow(color: Theme.paper, radius: 1.5)
                    .offset(y: -7)
            case .place:
                Circle().fill(Theme.ink).frame(width: item.selected ? 9 : 6, height: item.selected ? 9 : 6)
                if item.selected { Circle().stroke(Theme.ink, lineWidth: 1).frame(width: 18, height: 18) }
            case .city:
                Circle().fill(Theme.ink.opacity(0.7)).frame(width: item.rank == 3 ? 3 : 4, height: item.rank == 3 ? 3 : 4)
            }
        }
        .frame(width: 24, height: 24)
        .overlay(alignment: .center) {
            HStack(spacing: 3) {
                Text(item.text).font(font(item))
                if let w = item.weather {
                    Image(systemName: w.condition.symbol)
                        .font(.system(size: item.rank == 0 ? 13 : 11.5, weight: .regular))
                        .symbolRenderingMode(.hierarchical)
                    Text(model.units.temp(w.temperature))
                        .font(.system(size: item.rank == 0 ? 13.5 : 12, weight: .medium).monospacedDigit())
                }
            }
            .foregroundStyle(item.rank >= 3 ? Theme.inkSoft : Theme.ink)
            .shadow(color: Theme.paper, radius: 0.5).shadow(color: Theme.paper, radius: 1.5).shadow(color: Theme.paper, radius: 2.5)
            .fixedSize()
            .offset(item.offset)
        }
    }

    private func font(_ item: Item) -> Font {
        switch item.rank {
        case 0: return .serif(item.selected ? 15 : 13, item.selected ? .semibold : .medium)
        case 1: return .serif(13, .medium)
        case 2: return .serif(12)
        default: return .serif(11)
        }
    }

    /// Estimated width of a label, to keep labels from overlapping.
    private static func width(_ text: String, rank: Int, weather: Bool, selected: Bool) -> CGFloat {
        let perChar: CGFloat = rank == 0 ? (selected ? 8.4 : 7.0) : rank == 1 ? 7.0 : rank == 2 ? 6.4 : 5.9
        return CGFloat(text.count) * perChar + (weather ? 44 : 0)
    }

    /// Put each label to the right of its dot, or somewhere free if that spot is taken. The user's places
    /// go first, then towns in order of size, each only where it has room.
    private func layout(size: CGSize) -> (items: [Item], wanted: [Int32]) {
        let selected = model.selected?.id
        let ordered = model.places.sorted { ($0.id == selected ? 0 : 1) < ($1.id == selected ? 0 : 1) }
        let screen = CGRect(x: 0, y: topInset, width: size.width, height: max(size.height - topInset, 0))
        let showWeather = close
        let street = model.globe.showsStreetMap
        var boxes: [CGRect] = []
        var items: [Item] = []
        var placePoints: [CGPoint] = []
        var wanted: [Int32] = []

        func place(_ point: CGPoint, w: CGFloat, h: CGFloat, strict: Bool) -> CGSize? {
            let candidates = [CGSize(width: 9 + w / 2, height: 0), CGSize(width: -9 - w / 2, height: 0),
                              CGSize(width: 0, height: -14), CGSize(width: 0, height: 14)]
            for c in candidates {
                let r = CGRect(x: point.x + c.width - w / 2 - 4, y: point.y + c.height - h / 2, width: w + 8, height: h)
                let onScreen = r.minX >= 4 && r.maxX <= size.width - 4 && r.minY >= topInset && r.maxY <= size.height
                // A town's own dot counts too, so names never sit on another town.
                if onScreen && !boxes.contains(where: { $0.intersects(r) }) { boxes.append(r); return c }
            }
            if strict { return nil }
            let c = candidates[0]
            boxes.append(CGRect(x: point.x + c.width - w / 2 - 4, y: point.y + c.height - h / 2, width: w + 8, height: h))
            return c
        }

        for p in ordered {
            // Only places whose dot is on screen; a label without its dot would point nowhere.
            guard let point = model.globe.projected[p.id], screen.contains(point) else { continue }
            let isSel = p.id == selected
            let forecast = model.forecasts[p.id]
            let weather = forecast.map { OpenMeteo.Now(temperature: $0.current.temperature, condition: $0.current.condition) }
            let w = Self.width(p.name, rank: 0, weather: true, selected: isSel)
            let offset = place(point, w: w, h: 16, strict: false) ?? .zero
            boxes.append(CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10))
            placePoints.append(point)
            items.append(Item(id: p.id.uuidString, kind: .place(p), point: point, offset: offset, selected: isSel,
                              text: forecast == nil || !showWeather ? p.name + (forecast.map { " " + model.units.temp($0.current.temperature) } ?? "") : p.name,
                              weather: showWeather ? weather : nil, rank: 0))
        }

        guard let cities = model.globe.cities else { return (items, []) }
        let placeNames = Set(model.places.map(\.name))
        let limit = size.width > 600 ? 40 : 26
        var shown = 0
        for cp in model.globe.cityPoints where shown < limit {
            guard screen.insetBy(dx: 6, dy: 6).contains(cp.point) else { continue }
            let city = cities.all[Int(cp.index)]
            // The user's own place stands for the town it is in.
            if placeNames.contains(city.name) || placePoints.contains(where: { hypot($0.x - cp.point.x, $0.y - cp.point.y) < 18 }) { continue }
            let rank = city.isCapital || city.population >= 1_000_000 ? 1 : city.population >= 80_000 ? 2 : 3
            let weather = showWeather ? model.nearby[cp.index] : nil
            if street {
                // Only a weather chip, just left of the town's own dot: the street map names it on the right.
                // A town still loading keeps its place.
                guard shown < 18 else { break }
                let chip = CGRect(x: cp.point.x - 56, y: cp.point.y - 9, width: 50, height: 18)
                guard screen.contains(chip), !boxes.contains(where: { $0.intersects(chip) }) else { continue }
                boxes.append(chip)
                shown += 1
                wanted.append(cp.index)
                guard weather != nil else { continue }
                items.append(Item(id: "c\(cp.index)", kind: .city(cp.index, city), point: cp.point, offset: CGSize(width: -26.5, height: 0),
                                  selected: false, text: "", weather: weather, rank: rank))
                continue
            }
            let w = Self.width(city.name, rank: rank, weather: weather != nil, selected: false)
            let dot = CGRect(x: cp.point.x - 4, y: cp.point.y - 4, width: 8, height: 8)
            guard !boxes.contains(where: { $0.intersects(dot) }) else { continue }
            guard let offset = place(cp.point, w: w, h: rank == 1 ? 16 : 14, strict: true) else { continue }
            boxes.append(dot)
            shown += 1
            wanted.append(cp.index)
            items.append(Item(id: "c\(cp.index)", kind: .city(cp.index, city), point: cp.point, offset: offset, selected: false,
                              text: city.name, weather: weather, rank: rank))
        }
        return (items, wanted)
    }
}

/// Plays and scrubs a time-lapse, under the globe like the date line under a printed weather chart.
struct LapsePlayer: View {
    @Environment(AppModel.self) private var model
    private let track: CGFloat = 150

    var body: some View {
        if let lapse = model.lapse {
            HStack(spacing: 10) {
                Button { model.lapsePlaying ? model.pauseLapse() : model.playLapse() } label: {
                    Image(systemName: model.lapsePlaying ? "pause.fill" : "play.fill").font(.system(size: 12))
                        .frame(width: 26, height: 26)
                }
                .accessibilityLabel(model.lapsePlaying ? "Pause" : "Play")
                VStack(alignment: .leading, spacing: 3) {
                    ZStack(alignment: .leading) {
                        HStack(spacing: 0) {
                            ForEach(0..<lapse.frames.count, id: \.self) { i in
                                if i > 0 { Spacer(minLength: 0) }
                                Rectangle().fill(Theme.faint).frame(width: 1, height: i == lapse.index ? 0 : 5)
                            }
                        }
                        Circle().fill(Theme.ink).frame(width: 9, height: 9)
                            .offset(x: lapse.progress * (track - 9))
                    }
                    .frame(width: track, height: 10)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                        model.seekLapse(min(max(g.location.x / track, 0), 1))
                    })
                    Text(lapse.label()).font(.system(size: 10.5).monospacedDigit())
                }
                Button { model.stopLapse() } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .medium)).frame(width: 26, height: 26)
                }
                .accessibilityLabel("Back to now")
            }
            .foregroundStyle(Theme.inkSoft)
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8).fill(Theme.paper.opacity(0.85)))
            .accessibilityElement(children: .contain)
            .accessibilityValue(lapse.label())
            .accessibilityAdjustableAction { dir in
                var i = lapse.index + (dir == .increment ? 1 : -1)
                i = min(max(i, 0), lapse.frames.count - 1)
                model.seekLapse(Double(i) / Double(max(lapse.frames.count - 1, 1)))
            }
        }
    }
}
