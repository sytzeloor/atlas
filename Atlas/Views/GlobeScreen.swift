import SwiftUI

struct GlobeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    let bottomInset: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 8)
            LayerPicker()
                .padding(.horizontal, 24)
                .padding(.top, 10)
            ZStack(alignment: .bottomTrailing) {
                GlobeView(controller: model.globe)
                    .accessibilityElement()
                    .accessibilityLabel("Globe")
                    .accessibilityHint("Double-tap a spot to zoom in on it")
                    .accessibilityZoomAction { action in
                        model.globe.zoom(by: action.direction == .zoomIn ? 1 / 2.6 : 2.6)
                    }
                GlobeLabels()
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

/// Place names on the globe, set like the city names on a printed map.
struct GlobeLabels: View {
    @Environment(AppModel.self) private var model

    private struct Item: Identifiable { let id: UUID; let place: Place; let point: CGPoint; let offset: CGSize; let selected: Bool; let text: String }
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
        ZStack(alignment: .topLeading) {
            ForEach(layout(size: geo.size)) { item in
                Button { model.select(item.place) } label: {
                    ZStack {
                        if item.place.isPin {
                            // A dropped pin: a hollow mark, unlike the solid dots of saved places.
                            Image(systemName: "mappin")
                                .font(.system(size: item.selected ? 17 : 14, weight: .medium))
                                .foregroundStyle(Theme.ink)
                                .shadow(color: Theme.paper, radius: 1.5)
                                .offset(y: -7)
                        } else {
                            Circle().fill(Theme.ink).frame(width: item.selected ? 9 : 6, height: item.selected ? 9 : 6)
                            if item.selected { Circle().stroke(Theme.ink, lineWidth: 1).frame(width: 18, height: 18) }
                        }
                    }
                    .frame(width: 24, height: 24)
                    .overlay(alignment: .center) {
                        Text(item.text)
                            .font(.serif(item.selected ? 15 : 13, item.selected ? .semibold : .medium))
                            .foregroundStyle(Theme.ink)
                            .shadow(color: Theme.paper, radius: 0.5).shadow(color: Theme.paper, radius: 1.5).shadow(color: Theme.paper, radius: 2.5)
                            .fixedSize()
                            .offset(item.offset)
                    }
                }
                .buttonStyle(.plain)
                .position(item.point)
                .accessibilityLabel(item.text)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Put each label to the right of its dot, or somewhere free if that spot is taken.
    private func layout(size: CGSize) -> [Item] {
        let width = size.width
        let selected = model.selected?.id
        let ordered = model.places.sorted { ($0.id == selected ? 0 : 1) < ($1.id == selected ? 0 : 1) }
        var boxes: [CGRect] = []
        var items: [Item] = []
        for place in ordered {
            // Only places whose dot is on screen; a label without its dot would point nowhere.
            guard let point = model.globe.projected[place.id],
                  point.x >= 0, point.x <= size.width, point.y >= 0, point.y <= size.height else { continue }
            let isSel = place.id == selected
            let temp = model.forecasts[place.id].map { " " + model.units.temp($0.current.temperature) } ?? ""
            let text = place.name + temp
            let w = CGFloat(text.count) * (isSel ? 8.4 : 7.0), h: CGFloat = 16
            let candidates = [CGSize(width: 10 + w / 2, height: 0), CGSize(width: -10 - w / 2, height: 0),
                              CGSize(width: 0, height: -16), CGSize(width: 0, height: 16)]
            var chosen = candidates[0]
            for c in candidates {
                let r = CGRect(x: point.x + c.width - w / 2 - 4, y: point.y + c.height - h / 2, width: w + 8, height: h)
                let onScreen = r.minX >= 4 && r.maxX <= width - 4
                if onScreen && !boxes.contains(where: { $0.intersects(r) }) { chosen = c; break }
            }
            boxes.append(CGRect(x: point.x + chosen.width - w / 2 - 4, y: point.y + chosen.height - h / 2, width: w + 8, height: h))
            items.append(Item(id: place.id, place: place, point: point, offset: chosen, selected: isSel, text: text))
        }
        return items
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
