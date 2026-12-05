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
        Formatters.date("HH:mm", timeZone: tz).string(from: date)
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

/// The weather now on the globe, as small chips centred on each spot: the user's own places in ink, so they
/// stand out, and the towns around them on paper, more and smaller ones the closer you zoom. No names: the
/// header says where you are, and up close the street map names its towns itself.
struct GlobeLabels: View {
    @Environment(AppModel.self) private var model
    /// The top of the screen under the header, where no chip goes.
    var topInset: CGFloat = 0

    private struct Item: Identifiable {
        enum Kind { case place(Place), city(City) }
        let id: String
        let kind: Kind
        let point: CGPoint
        let selected: Bool
        let weather: OpenMeteo.Now?
    }

    var body: some View {
        GeometryReader { geo in
            let (items, wanted) = layout(size: geo.size)
            ZStack(alignment: .topLeading) {
                ForEach(items) { item in
                    Button { tap(item) } label: { chip(item) }
                        .buttonStyle(.plain)
                        .position(item.point)
                        .accessibilityLabel(spoken(item))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: wanted) { _, shown in model.wantNearby(shown) }
        }
    }

    private func tap(_ item: Item) {
        switch item.kind {
        case .place(let p): model.select(p)
        case .city(let c): model.inspect(city: c)
        }
    }

    private func spoken(_ item: Item) -> String {
        let name: String
        switch item.kind {
        case .place(let p): name = p.name
        case .city(let c): name = c.name
        }
        guard let w = item.weather else { return name }
        return "\(name), \(w.condition.name), \(model.units.temp(w.temperature))"
    }

    @ViewBuilder private func chip(_ item: Item) -> some View {
        let mine: Bool = { if case .place = item.kind { return true } else { return false } }()
        let pin: Bool = { if case .place(let p) = item.kind { return p.isPin } else { return false } }()
        let size: CGFloat = item.selected ? 13 : mine ? 12 : 11.5
        HStack(spacing: 3) {
            if pin { Image(systemName: "mappin").font(.system(size: size - 1, weight: .semibold)) }
            if let w = item.weather {
                Image(systemName: w.condition.symbol).font(.system(size: size - 0.5)).symbolRenderingMode(.hierarchical)
                Text(model.units.temp(w.temperature)).font(.system(size: size, weight: .semibold).monospacedDigit())
            } else if case .place(let p) = item.kind, model.failures[p.id] != nil {
                // The forecast couldn't be had: a quiet dash rather than a spinner that never stops.
                Text("–").font(.system(size: size, weight: .semibold))
            } else if !pin {
                ProgressView().controlSize(.mini).tint(Theme.paper)
            }
        }
        .foregroundStyle(mine ? Theme.paper : Theme.ink)
        .padding(.horizontal, item.selected ? 8 : 6).padding(.vertical, item.selected ? 4 : 2.5)
        .background(Capsule().fill(mine ? Theme.ink : Theme.paper.opacity(0.88)))
        .overlay(Capsule().stroke(mine ? Theme.paper.opacity(0.6) : Theme.rule, lineWidth: mine ? 1 : 0.5))
        .shadow(color: .black.opacity(mine ? 0.18 : 0), radius: 3, y: 1)
        .fixedSize()
    }

    /// The user's places go first, then towns in order of size, each only where it has room.
    private func layout(size: CGSize) -> (items: [Item], wanted: [Int32]) {
        let selected = model.selected?.id
        let ordered = model.places.sorted { ($0.id == selected ? 0 : 1) < ($1.id == selected ? 0 : 1) }
        let screen = CGRect(x: 0, y: topInset, width: size.width, height: max(size.height - topInset, 0))
        var boxes: [CGRect] = []
        var items: [Item] = []
        var wanted: [Int32] = []

        for p in ordered {
            guard let point = model.globe.projected[p.id], screen.contains(point) else { continue }
            let isSel = p.id == selected
            let weather = model.forecasts[p.id].map { OpenMeteo.Now(temperature: $0.current.temperature, condition: $0.current.condition) }
            let box = CGRect(x: point.x - 34, y: point.y - 12, width: 68, height: 24)
            // Your own places always show; only another of your places can be hidden, by the selected one.
            if !isSel, boxes.contains(where: { $0.intersects(box) }) { continue }
            boxes.append(box)
            items.append(Item(id: p.id.uuidString, kind: .place(p), point: point, selected: isSel, weather: weather))
        }

        guard let cities = model.globe.cities else { return (items, []) }
        let placeNames = Set(model.places.map(\.name))
        let limit = size.width > 600 ? 28 : 18
        var shown = 0
        for cp in model.globe.cityPoints where shown < limit {
            let city = cities.all[Int(cp.index)]
            // The user's own place stands for the town it is in.
            if placeNames.contains(city.name) { continue }
            let box = CGRect(x: cp.point.x - 30, y: cp.point.y - 10, width: 60, height: 20)
            guard screen.contains(box), !boxes.contains(where: { $0.intersects(box) }) else { continue }
            // A town still loading keeps its place, so the chips don't shuffle as the weather comes in.
            boxes.append(box)
            shown += 1
            wanted.append(cp.index)
            guard let weather = model.nearby[cp.index] else { continue }
            items.append(Item(id: "c\(cp.index)", kind: .city(city), point: cp.point, selected: false, weather: weather))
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
