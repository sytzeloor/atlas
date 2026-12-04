import CoreGraphics
import Foundation
import SwiftUI

@MainActor @Observable
final class AppModel {
    let globe = GlobeController()
    @ObservationIgnored private let location = LocationService()

    /// Places the user added. The current location is kept separately and always comes first.
    var saved: [Place] = [] { didSet { persist(); syncMarkers() } }
    var current: Place? { didSet { syncMarkers() } }
    var places: [Place] { (current.map { [$0] } ?? []) + saved }

    var selectedID: UUID?
    var selected: Place? { places.first { $0.id == selectedID } ?? places.first }

    var forecasts: [UUID: Forecast] = [:]
    var failures: [UUID: String] = [:]
    var locationUnavailable = false

    var layer: GlobeLayer = .clouds { didSet { if oldValue != layer { Task { await loadLayer() } } } }
    @ObservationIgnored private var loadingLayer: GlobeLayer?
    var layerLoading = false
    var layerStamp = ""
    var showPlaces = false

    @ObservationIgnored private var layerCache: [GlobeLayer: (image: CGImage, at: Date)] = [:]
    @ObservationIgnored private var landMask: [UInt8]?
    @ObservationIgnored private var started = false
    private static let storeKey = "places.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.storeKey),
           let list = try? JSONDecoder().decode([Place].self, from: data) {
            saved = list
        }
        syncMarkers()
    }

    // MARK: Lifecycle

    func start() async {
        guard !started else { return }
        started = true

        location.onPlace = { [weak self] place in
            guard let self else { return }
            let first = self.current == nil
            self.current = place
            if first && (self.selectedID == nil || self.selectedID == place.id) { self.select(place) }
            Task { await self.refresh(place, force: true) }
        }
        location.onUnavailable = { [weak self] in
            guard let self else { return }
            self.locationUnavailable = true
            if self.selectedID == nil, let first = self.saved.first { self.select(first) }
        }
        location.start()
        if let first = saved.first, current == nil { globe.flyTo(latitude: first.latitude, longitude: first.longitude, animated: false) }

        if let base = await Task.detached(priority: .userInitiated, operation: { BaseMap.render() }).value {
            globe.setBase(base.texture)
            landMask = base.landMask
        }
        // Unstructured, so a view-lifecycle cancellation never cuts a download short.
        Task { await loadLayer() }
        for p in saved { Task { await refresh(p) } }

        // Keep things fresh while the app is open.
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(120))
                await loadLayer()
                for p in places { await refresh(p) }
            }
        }
    }

    // MARK: Places

    func select(_ place: Place) {
        selectedID = place.id
        globe.flyTo(latitude: place.latitude, longitude: place.longitude)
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
        removed.forEach { forecasts[$0] = nil }
        if let id = selectedID, removed.contains(id), let p = places.first { select(p) }
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        saved.move(fromOffsets: source, toOffset: destination)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
    }

    private func syncMarkers() {
        globe.markers = places.map { .init(id: $0.id, latitude: $0.latitude, longitude: $0.longitude) }
    }

    // MARK: Forecasts

    func refresh(_ place: Place, force: Bool = false) async {
        if !force, let f = forecasts[place.id], Date().timeIntervalSince(f.fetchedAt) < 15 * 60 { return }
        do {
            let (forecast, tzID) = try await OpenMeteo.forecast(latitude: place.latitude, longitude: place.longitude)
            forecasts[place.id] = forecast
            failures[place.id] = nil
            if place.timeZoneID != tzID, !place.isCurrentLocation, let i = saved.firstIndex(where: { $0.id == place.id }) {
                saved[i].timeZoneID = tzID
            }
        } catch {
            failures[place.id] = (error as? LocalizedError)?.errorDescription ?? "The forecast couldn't be loaded. Try again in a moment."
        }
    }

    // MARK: Globe layers

    func loadLayer() async {
        let layer = self.layer
        if let cached = layerCache[layer], Date().timeIntervalSince(cached.at) < layer.lifetime {
            globe.setOverlay(cached.image); stamp(layer, cached.at); return
        }
        if loadingLayer == layer { return }
        loadingLayer = layer
        layerLoading = true
        defer { layerLoading = false; loadingLayer = nil }
        do {
            let image: CGImage
            switch layer {
            case .clouds: image = try await Overlays.clouds()
            case .rain: image = try await Overlays.rain()
            case .temperature: image = try await Overlays.temperature(landMask: landMask)
            }
            let now = Date()
            layerCache[layer] = (image, now)
            if self.layer == layer { globe.setOverlay(image); stamp(layer, now) }
        } catch {
            if self.layer == layer { layerStamp = "Couldn't load \(layer.title.lowercased())" }
        }
    }

    private func stamp(_ layer: GlobeLayer, _ date: Date) {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        switch layer {
        case .clouds: layerStamp = "Satellite, \(f.string(from: date))"
        case .rain: layerStamp = "Satellite estimate"
        case .temperature: layerStamp = "Now"
        }
    }
}
