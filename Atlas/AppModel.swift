import CoreGraphics
import Foundation
import SwiftUI
import UIKit
import WidgetKit

@MainActor @Observable
final class AppModel {
    let globe = GlobeController()
    @ObservationIgnored private let location = LocationService()

    /// Places the user added. The current location is kept separately and always comes first.
    var saved: [Place] = [] { didSet { persist(); syncMarkers() } }
    var current: Place? {
        didSet {
            syncMarkers()
            if let current, let data = try? JSONEncoder().encode(current) { defaults.set(data, forKey: Self.currentKey) }
        }
    }
    /// A spot tapped on the globe; shown last, until kept or dropped.
    var pinned: Place? { didSet { syncMarkers() } }
    var places: [Place] { (current.map { [$0] } ?? []) + saved + (pinned.map { [$0] } ?? []) }

    var selectedID: UUID? {
        didSet {
            // A dropped pin is not kept, so it is not remembered either.
            if let id = selectedID, id != Place.pinID { defaults.set(id.uuidString, forKey: Self.selectedKey) }
            if oldValue != selectedID { shareWithWidget() }
        }
    }
    var selected: Place? { places.first { $0.id == selectedID } ?? places.first }

    var forecasts: [UUID: Forecast] = [:]
    var failures: [UUID: String] = [:]
    /// Air quality and pollen, when the service has it for a place.
    var air: [UUID: AirQuality] = [:]
    var locationUnavailable = false

    var layer: GlobeLayer = .clouds {
        didSet {
            guard oldValue != layer else { return }
            defaults.set(layer.rawValue, forKey: Self.layerKey)
            globe.overlayDetailRenderer = nil   // the sharp patch belongs to the old layer
            stopLapse(reload: false)
            if started { Task { await loadLayer() } }
        }
    }
    @ObservationIgnored private var appliedOverlay: String?
    @ObservationIgnored private var loadingLayer: String?
    var layerLoading = false
    var layerStamp = ""
    /// The time-lapse on show, if any.
    var lapse: TimeLapse?
    /// How much of a time-lapse has arrived while it loads, 0–1; nil when none is loading.
    var lapseLoading: Double?
    var lapsePlaying = false
    @ObservationIgnored private var lapseTask: Task<Void, Never>?
    var showPlaces = false

    /// The weather right now in the towns on screen, by index into the globe's cities.
    var nearby: [Int32: OpenMeteo.Now] = [:]
    @ObservationIgnored private var nearbyAt: [Int32: Date] = [:]
    @ObservationIgnored private var nearbyTask: Task<Void, Never>?
    /// After the forecast service says this network has asked too much, towns wait until then before asking again.
    @ObservationIgnored private(set) var nearbyPausedUntil: Date?

    /// How temperatures, wind and rain are shown. Follows the region until the user picks.
    var units: Units = .metric {
        didSet {
            if let data = try? JSONEncoder().encode(units) { defaults.set(data, forKey: Self.unitsKey) }
            if oldValue != units { shareWithWidget() }
        }
    }
    /// Shade the night side of the globe.
    var showNight = true {
        didSet {
            defaults.set(showNight, forKey: Self.nightKey)
            if showNight { Task { await updateNight() } } else { globe.setNight(nil) }
        }
    }

    @ObservationIgnored private var layerCache: [String: (image: CGImage, at: Date)] = [:]
    /// The world overlays kept on disk between launches while current.
    @ObservationIgnored var layerStore: LayerStore = .standard
    /// Layers fed by Open-Meteo wait a while before asking again after it refused, keeping what they show.
    @ObservationIgnored private var layerPausedUntil: [GlobeLayer: Date] = [:]
    @ObservationIgnored private var landMask: [UInt8]?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var dark = false
    @ObservationIgnored private var baseCache: [Bool: CGImage] = [:]
    @ObservationIgnored private var baseRendering = false
    private static let storeKey = "places.v1"
    private static let unitsKey = "units.v1"
    private static let nightKey = "night.v1"
    private static let currentKey = "current.v1"
    private static let selectedKey = "selected.v1"
    private static let layerKey = "layer.v1"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let cache: ForecastCache
    @ObservationIgnored private var located = false
    /// While the world map is first being drawn, picking a place waits to fly there until it is ready.
    @ObservationIgnored private var holdFlight = false
    @ObservationIgnored private let shared: UserDefaults?

    /// `shared` is the App Group the home screen widget reads; nil keeps the widget out of it (tests).
    init(defaults: UserDefaults = .standard, locale: Locale = .current, cache: ForecastCache = .standard, shared: UserDefaults? = nil) {
        self.defaults = defaults
        self.cache = cache
        self.shared = shared
        if let data = defaults.data(forKey: Self.unitsKey), let u = try? JSONDecoder().decode(Units.self, from: data) {
            units = u
        } else {
            units = .forLocale(locale)
        }
        if defaults.object(forKey: Self.nightKey) != nil { showNight = defaults.bool(forKey: Self.nightKey) }
        globe.onTap = { [weak self] lat, lon in self?.inspect(latitude: lat, longitude: lon) }
        globe.detailTag = Self.detailTag(dark: dark)
        globe.detailRenderer = { [weak self] region, width, height, scale in
            let dark = self?.dark == true
            let palette: MapPalette = dark ? .dark : .light
            // Close in, Apple Maps (towns, roads, woods); farther out, the drawn atlas map. Both with shaded relief.
            if region.north - region.south < AppleMap.belowSpan {
                let relief = await Relief.field(for: region, width: width / 3, height: height / 3)
                if let image = await AppleMap.render(region, width: width, height: height, scale: scale, dark: dark, relief: relief) {
                    return (image, true)
                }
            }
            let relief = await Relief.field(for: region, width: width / 2, height: height / 2)
            return await Task.detached(priority: .userInitiated) {
                BaseMap.renderPatch(region, width: width, height: height, palette: palette, relief: relief).map { ($0, false) }
            }.value
        }
        if let data = defaults.data(forKey: Self.storeKey),
           let list = try? JSONDecoder().decode([Place].self, from: data) {
            saved = list
        }
        restore()
        syncMarkers()
    }

    /// Open where the user left off: the last location, place and layer, with the last forecasts.
    private func restore() {
        if let data = defaults.data(forKey: Self.currentKey), let place = try? JSONDecoder().decode(Place.self, from: data) {
            current = place
        }
        if let raw = defaults.string(forKey: Self.layerKey), let l = GlobeLayer(rawValue: raw) { layer = l }
        if let raw = defaults.string(forKey: Self.selectedKey), let id = UUID(uuidString: raw), places.contains(where: { $0.id == id }) {
            selectedID = id
        }
        for p in places {
            guard let stored = cache.load(p.id), let (f, _) = try? OpenMeteo.parseForecast(stored.data, fetchedAt: stored.fetchedAt) else { continue }
            forecasts[p.id] = f
        }
    }

    // MARK: Lifecycle

    func start() async {
        guard !started else { return }
        started = true

        location.onPlace = { [weak self] place in
            guard let self else { return }
            let first = !self.located
            self.located = true
            self.current = place
            if first && (self.selectedID == nil || self.selectedID == place.id) { self.select(place) }
            Task { await self.refresh(place, force: true) }
        }
        location.onUnavailable = { [weak self] in
            guard let self else { return }
            self.locationUnavailable = true
            if self.selectedID == nil, let first = self.saved.first { self.select(first) }
        }
        holdFlight = true
        location.start()
        // Open on the whole globe, turned a little way off, then fly in to where the user is.
        if let place = selected {
            globe.flyTo(latitude: max(min(place.latitude, 45), -45) * 0.6, longitude: place.longitude - 45,
                        distance: GlobeController.homeDistance, animated: false)
        }
        Task { [weak self] in
            let cities = await Task.detached(priority: .utility) { Cities.load() }.value
            self?.globe.cities = cities
        }

        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trimMemory() }
        }

        await updateBase()
        // The appearance may have started the drawing first; wait for it (but not forever).
        for _ in 0..<80 where baseCache[dark] == nil { try? await Task.sleep(for: .milliseconds(100)) }
        holdFlight = false
        if let place = selected {
            try? await Task.sleep(for: .milliseconds(250))
            globe.flyTo(latitude: place.latitude, longitude: place.longitude, distance: GlobeController.placeDistance, duration: 2.6)
        }
        await updateNight()
        // Unstructured, so a view-lifecycle cancellation never cuts a download short.
        Task { await loadLayer() }
        for p in saved { Task { await refresh(p) } }

        // Keep things fresh while the app is open.
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                await updateNight()
                await loadLayer()
                for p in places { await refresh(p) }
            }
        }
    }

    /// Back in the foreground after a while away: bring the night side, the layer and the forecasts up to date
    /// at once, rather than at the next turn of the refresh loop. Each only fetches what has gone stale.
    func becameActive() {
        guard started else { return }
        Task {
            await updateNight()
            await loadLayer()
            for p in places { await refresh(p) }
        }
    }

    /// Let go of everything that can be fetched or drawn again: other layers, the other appearance's world
    /// map (kept on disk), and the weather of towns long out of view.
    func trimMemory() {
        let key = "\(layer)-\(dark)"
        layerCache = layerCache.filter { $0.key == key }
        baseCache = baseCache.filter { $0.key == dark }
        let cutoff = Date().addingTimeInterval(-20 * 60)
        for (i, at) in nearbyAt where at < cutoff { nearbyAt[i] = nil; nearby[i] = nil }
    }

    // MARK: Appearance

    /// The name the close-up map is kept under between launches: one per appearance and map style.
    static func detailTag(dark: Bool) -> String { "\(dark ? "dark" : "light")-v\(BaseMap.Result.version)" }

    /// Follow light or dark mode: the globe gets its own base map for each.
    func setAppearance(dark: Bool) {
        guard dark != self.dark || baseCache.isEmpty else { return }
        self.dark = dark
        globe.detailTag = Self.detailTag(dark: dark)
        stopLapse(reload: false)   // its frames were drawn for the other palette
        if started { Task { await loadLayer() } }
        if baseCache[dark] == nil { globe.setSea(dark ? MapPalette.dark.sea : MapPalette.light.sea) }
        Task { await updateBase() }
        if started { Task { await updateNight() } }
    }

    /// Shade the night side of the globe, as it is right now.
    func updateNight(at date: Date = .now) async {
        guard showNight else { globe.setNight(nil); return }
        let dark = self.dark
        let image = await Task.detached(priority: .utility) { Sun.nightTexture(at: date, dark: dark) }.value
        globe.setNight(image)
    }

    private func updateBase() async {
        let want = dark
        if let image = baseCache[want] { globe.setBase(image); return }
        guard !baseRendering else { return }
        baseRendering = true
        let palette: MapPalette = want ? .dark : .light
        // Drawing the world with its relief takes a moment; it is kept on disk for the next launch.
        let result = await Task.detached(priority: .userInitiated) { () -> BaseMap.Result? in
            if let kept = BaseMap.Result.load(dark: want) { return kept }
            let drawn = BaseMap.render(palette: palette)
            drawn?.save(dark: want)
            return drawn
        }.value
        baseRendering = false
        guard let result else { return }
        // The other appearance's map is on disk; holding both would keep two 32 MB textures for a rare switch.
        baseCache = [want: result.texture]
        if landMask == nil { landMask = result.landMask }
        await updateBase()   // apply it, or catch up with a switch made while drawing
    }

    // MARK: Places

    func select(_ place: Place) {
        selectedID = place.id
        // Up over the globe and down again on the new place, unless already on the way there.
        if !holdFlight && !globe.isHeading(toLatitude: place.latitude, longitude: place.longitude) {
            globe.flyTo(latitude: place.latitude, longitude: place.longitude, distance: GlobeController.placeDistance)
        }
        if forecasts[place.id] == nil { Task { await refresh(place) } }
    }

    func add(_ place: Place) {
        if let existing = saved.first(where: { abs($0.latitude - place.latitude) < 0.01 && abs($0.longitude - place.longitude) < 0.01 }) {
            select(existing); return
        }
        saved.append(place)
        select(place)
        Task { await refresh(place, force: true) }
    }

    func remove(atOffsets offsets: IndexSet) {
        let removed = offsets.map { saved[$0].id }
        saved.remove(atOffsets: offsets)
        removed.forEach { forecasts[$0] = nil; air[$0] = nil; cache.remove($0) }
        if let id = selectedID, removed.contains(id), let p = places.first { select(p) }
    }

    /// Show the weather for any spot on the globe.
    func inspect(latitude: Double, longitude: Double, nameIt: Bool = true) {
        let pin = Place(id: Place.pinID, name: Place.coordinateName(latitude: latitude, longitude: longitude), region: nil,
                        latitude: latitude, longitude: longitude, timeZoneID: nil)
        forecasts[Place.pinID] = nil
        failures[Place.pinID] = nil
        pinned = pin
        selectedID = Place.pinID
        Task { await refresh(pin, force: true) }
        guard nameIt else { return }
        Task {
            guard let found = await LocationService.describe(latitude: latitude, longitude: longitude),
                  pinned?.latitude == latitude, pinned?.longitude == longitude else { return }
            pinned?.name = found.name
            pinned?.region = found.region
        }
    }

    /// Show the weather for a town named on the globe.
    func inspect(city: City) {
        inspect(latitude: city.latitude, longitude: city.longitude, nameIt: false)
        pinned?.name = city.name
        Task {
            guard let found = await LocationService.describe(latitude: city.latitude, longitude: city.longitude),
                  pinned?.latitude == city.latitude, pinned?.longitude == city.longitude else { return }
            pinned?.region = found.region
        }
    }

    /// Keep the pinned spot as one of the user's places.
    func keepPin() {
        guard var place = pinned else { return }
        let forecast = forecasts[Place.pinID], airNow = air[Place.pinID]
        pinned = nil
        forecasts[Place.pinID] = nil
        air[Place.pinID] = nil
        place.id = UUID()
        if let forecast { forecasts[place.id] = forecast }
        if let airNow { air[place.id] = airNow }
        add(place)
    }

    func dropPin() {
        pinned = nil
        forecasts[Place.pinID] = nil
        failures[Place.pinID] = nil
        air[Place.pinID] = nil
        if selectedID == Place.pinID, let first = places.first { select(first) } else if selectedID == Place.pinID { selectedID = nil }
    }

    /// The place before or after the one on screen, round the list, as with ⌘[ and ⌘].
    func selectAdjacent(_ step: Int) {
        let list = places
        guard !list.isEmpty else { return }
        let i = list.firstIndex { $0.id == selected?.id } ?? 0
        select(list[((i + step) % list.count + list.count) % list.count])
    }

    /// Fetch the place on screen again now, as with pull to refresh.
    func refreshSelected() {
        guard let place = selected else { return }
        Task { await refresh(place, force: true) }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        saved.move(fromOffsets: source, toOffset: destination)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.storeKey) }
    }

    private func syncMarkers() {
        globe.markers = places.map { .init(id: $0.id, latitude: $0.latitude, longitude: $0.longitude) }
    }

    // MARK: Forecasts

    func refresh(_ place: Place, force: Bool = false) async {
        if !force, let f = forecasts[place.id], Date().timeIntervalSince(f.fetchedAt) < 15 * 60 { return }
        // Air quality is a bonus: fetched alongside, never holding up the forecast.
        Task { [weak self] in
            guard let a = try? await AirQualityService.fetch(latitude: place.latitude, longitude: place.longitude),
                  let self, self.places.contains(where: { $0.id == place.id && $0.latitude == place.latitude && $0.longitude == place.longitude })
            else { return }
            self.air[place.id] = a
        }
        do {
            let data = try await OpenMeteo.forecastData(latitude: place.latitude, longitude: place.longitude)
            let (forecast, tzID) = try OpenMeteo.parseForecast(data)
            forecasts[place.id] = forecast
            if !place.isPin { cache.save(data, for: place.id) }
            failures[place.id] = nil
            if place.id == selected?.id { shareWithWidget() }
            if place.timeZoneID != tzID, !place.isCurrentLocation, let i = saved.firstIndex(where: { $0.id == place.id }) {
                saved[i].timeZoneID = tzID
            }
        } catch {
            failures[place.id] = (error as? LocalizedError)?.errorDescription ?? "The forecast couldn't be loaded. Try again in a moment."
        }
    }

    // MARK: Weather in nearby towns

    /// The towns now named on screen; once things settle, fetch the weather for those not known lately.
    func wantNearby(_ indexes: [Int32]) {
        nearbyTask?.cancel()
        guard let cities = globe.cities else { return }
        let now = Date()
        if let until = nearbyPausedUntil, now < until { return }
        let missing = indexes.filter { i in nearbyAt[i].map { now.timeIntervalSince($0) > 20 * 60 } ?? true }
        guard !missing.isEmpty else { return }
        nearbyTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self else { return }
            let batch = Array(missing.prefix(60))
            let points = batch.map { (lat: cities.all[Int($0)].latitude, lon: cities.all[Int($0)].longitude) }
            for i in batch { self.nearbyAt[i] = Date() }   // don't ask again while this is under way
            let found: [OpenMeteo.Now]
            do {
                found = try await OpenMeteo.now(at: points)
            } catch {
                for i in batch { self.nearbyAt[i] = nil }
                // Every town asked for counts against the daily allowance: stop asking for a while.
                if (error as? OpenMeteo.Failure) == .rateLimited { self.nearbyPausedUntil = Date().addingTimeInterval(15 * 60) }
                return
            }
            guard found.count == batch.count else {
                for i in batch { self.nearbyAt[i] = nil }
                return
            }
            for (i, w) in zip(batch, found) where !w.temperature.isNaN { self.nearby[i] = w }
        }
    }

    // MARK: Widget

    /// Hand the place on screen to the home screen widget, with its latest forecast.
    /// A dropped pin is passing, so the widget keeps the place before it.
    func shareWithWidget() {
        guard let shared, let place = selected else { return }
        if place.isPin {
            // Keep the widget's place, but in the units the reader now uses.
            guard var kept = SharedStore.load(from: shared), kept.units != units else { return }
            kept.units = units
            SharedStore.save(kept, to: shared)
        } else {
            let last = cache.load(place.id)
            SharedStore.save(.init(place: place, units: units, forecast: last?.data, fetchedAt: last?.fetchedAt), to: shared)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Time-lapse

    /// Fetch the last few hours of the current layer and play them on the globe.
    func playLapse() {
        guard TimeLapse.supports(layer), lapseLoading == nil else { return }
        if lapse != nil { lapsePlaying = true; runLapse(); return }
        let layer = self.layer, dark = self.dark
        lapseLoading = 0
        lapseTask?.cancel()
        lapseTask = Task { [weak self] in
            let loop = await TimeLapse.load(layer, dark: dark) { p in self?.lapseLoading = p }
            guard let self, !Task.isCancelled, self.layer == layer else { return }
            self.lapseLoading = nil
            guard let loop else { self.layerStamp = "Couldn't load the last hours"; return }
            self.globe.overlayDetailRenderer = nil   // the close-up patch would hide the loop
            self.appliedOverlay = nil
            self.lapse = loop
            self.lapsePlaying = true
            self.globe.setOverlayFrame(loop.frame.image)
            self.runLapse()
        }
    }

    private func runLapse() {
        lapseTask?.cancel()
        lapseTask = Task { [weak self] in
            while let self, self.lapsePlaying, var loop = self.lapse, !Task.isCancelled {
                // Linger on the newest frame so the eye can find where things are now.
                try? await Task.sleep(for: .milliseconds(loop.isLast ? 1400 : 450))
                guard !Task.isCancelled, self.lapsePlaying, self.lapse != nil else { return }
                loop.advance()
                self.lapse = loop
                self.globe.setOverlayFrame(loop.frame.image)
            }
        }
    }

    func pauseLapse() {
        lapsePlaying = false
        lapseTask?.cancel()
    }

    /// Show one frame of the loop, paused.
    func seekLapse(_ fraction: Double) {
        guard var loop = lapse else { return }
        pauseLapse()
        loop.seek(fraction)
        lapse = loop
        globe.setOverlayFrame(loop.frame.image)
    }

    /// Back to the live layer.
    func stopLapse(reload: Bool = true) {
        lapseTask?.cancel(); lapseTask = nil
        let had = lapse != nil || lapseLoading != nil
        lapse = nil; lapseLoading = nil; lapsePlaying = false
        if had && reload && started { Task { await loadLayer() } }
    }

    // MARK: Globe layers

    func loadLayer() async {
        guard lapse == nil else { return }
        let layer = self.layer, dark = self.dark
        let key = "\(layer)-\(dark)"
        let paused = layerPausedUntil[layer].map { Date() < $0 } ?? false
        if let cached = layerCache[key], paused || Date().timeIntervalSince(cached.at) < layer.lifetime {
            globe.setOverlay(cached.image); stamp(layer, cached.at); applied(key, cached.at); return
        }
        if paused {
            // Nothing of this layer to show: clear the last one's picture rather than leave it under this name.
            globe.setOverlay(nil); layerStamp = "Open-Meteo is busy, trying later"; return
        }
        if loadingLayer == key { return }
        loadingLayer = key
        layerLoading = true
        defer { layerLoading = false; loadingLayer = nil }
        // Kept from a moment ago, perhaps before the app was closed: show it at once.
        let store = layerStore
        if let kept = await Task.detached(priority: .userInitiated, operation: { store.load(key, maxAge: layer.lifetime) }).value {
            layerCache[key] = (kept.image, kept.madeAt)
            if self.layer == layer && self.dark == dark && lapse == nil {
                globe.setOverlay(kept.image); stamp(layer, kept.madeAt); applied(key, kept.madeAt)
            }
            return
        }
        do {
            // Each layer with when its data is from: the grids may be older ones standing in.
            let made: (image: CGImage, at: Date)
            switch layer {
            case .clouds: made = (try await Overlays.clouds(dark: dark), Date())
            case .rain: made = (try await Overlays.rain(dark: dark), Date())
            case .temperature: made = try await Overlays.temperature(landMask: landMask)
            case .wind: made = try await Overlays.wind(dark: dark)
            }
            let image = made.image, at = made.at, now = Date()
            // An older grid standing in: Open-Meteo refused just now, so give it a rest.
            if now.timeIntervalSince(at) > layer.lifetime { layerPausedUntil[layer] = now.addingTimeInterval(15 * 60) }
            // Old textures of other layers are fetched again anyway once stale; don't keep 8 MB each around.
            layerCache = layerCache.filter { k, v in
                guard let l = GlobeLayer.allCases.first(where: { k.hasPrefix("\($0)-") }) else { return false }
                return now.timeIntervalSince(v.at) < l.lifetime
            }
            layerCache[key] = (image, at)
            Task.detached(priority: .utility) { store.save(image, as: key, madeAt: at) }
            if self.layer == layer && self.dark == dark && lapse == nil { globe.setOverlay(image); stamp(layer, at); applied(key, at) }
        } catch {
            if (error as? OpenMeteo.Failure) == .rateLimited { layerPausedUntil[layer] = Date().addingTimeInterval(15 * 60) }
            guard self.layer == layer else { return }
            if layerCache[key] == nil && lapse == nil { globe.setOverlay(nil) }
            layerStamp = (error as? OpenMeteo.Failure) == .rateLimited
                ? "Open-Meteo is busy, trying later" : "Couldn't load \(layer.title.lowercased())"
        }
    }

    /// A new world overlay is showing: point close zoom at matching sharp data, fetched again for this moment.
    private func applied(_ key: String, _ at: Date) {
        let id = "\(key)@\(at.timeIntervalSince1970)"
        guard id != appliedOverlay else { return }
        appliedOverlay = id
        let layer = self.layer, dark = self.dark, size = Overlays.patchSize
        switch layer {
        case .clouds:
            globe.overlayDetailRenderer = { region in try? await Overlays.clouds(dark: dark, region: region, size: size) }
        case .rain:
            // Rain comes in 0.1° cells: fetch at that grid and let the GPU smooth between cells, instead of hard squares.
            globe.overlayDetailRenderer = { region in
                let w = min(max(Int((region.east - region.west) / 0.1), 32), size.0)
                let h = min(max(Int((region.north - region.south) / 0.1), 32), size.1)
                return try? await Overlays.rain(dark: dark, region: region, size: (w, h))
            }
        case .temperature:
            // The world layer comes from a 15° grid; up close, fetch a fine grid for the area in view.
            globe.overlayDetailRenderer = { region in
                guard let field = try? await LocalField.load(region) else { return nil }
                // The field may be one kept from nearby, wider than the patch: draw just the patch's region.
                return await Task.detached(priority: .userInitiated) { Overlays.temperaturePatch(field, region: region) }.value
            }
        case .wind:
            globe.overlayDetailRenderer = { region in
                guard let field = try? await LocalField.load(region) else { return nil }
                return await Task.detached(priority: .userInitiated) { Overlays.windPatch(field, region: region, dark: dark) }.value
            }
        }
    }

    /// Older than the grids' own refresh: data kept from earlier.
    static func isOld(_ date: Date, now: Date = .now) -> Bool { now.timeIntervalSince(date) > 75 * 60 }

    private func stamp(_ layer: GlobeLayer, _ date: Date) {
        let f = Formatters.date("HH:mm", timeZone: .current)
        switch layer {
        case .clouds: layerStamp = "Satellite, \(f.string(from: date))"
        case .rain: layerStamp = "Satellite estimate"
        // Grids older than a refresh are ones kept from earlier, standing in while Open-Meteo can't be reached.
        case .temperature: layerStamp = Self.isOld(date) ? "As of \(f.string(from: date))" : "Now"
        case .wind: layerStamp = Self.isOld(date) ? "Wind at 10 m, as of \(f.string(from: date))" : "Wind at 10 m, now"
        }
    }
}
