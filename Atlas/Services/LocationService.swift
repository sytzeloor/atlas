import CoreLocation
import Foundation

/// Asks once for the user's location and names it.
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onPlace: ((Place) -> Void)?
    var onUnavailable: (() -> Void)?

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        handle(manager.authorizationStatus)
    }

    private func handle(_ status: CLAuthorizationStatus) {
        switch status {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            if let cached = manager.location, -cached.timestamp.timeIntervalSinceNow < 30 * 60 {
                deliver(cached)
            }
            manager.startUpdatingLocation()
        default: onUnavailable?()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in self.handle(status) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            self.manager.stopUpdatingLocation()
            self.deliver(location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // "Location unknown" is temporary; Core Location keeps trying. Only give up when denied.
        guard (error as? CLError)?.code == .denied else { return }
        Task { @MainActor in self.onUnavailable?() }
    }

    private var lastDelivered: CLLocation?

    private func deliver(_ location: CLLocation) {
        if let last = lastDelivered, last.distance(from: location) < 2_000 { return }
        lastDelivered = location
        Task { await name(location) }
    }

    /// A name for any spot: the town, or the sea it lies in. Nil when nothing is known there.
    nonisolated static func describe(latitude: Double, longitude: Double) async -> (name: String, region: String?)? {
        let location = CLLocation(latitude: latitude, longitude: longitude)
        guard let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        let name = mark.locality ?? mark.subAdministrativeArea ?? mark.ocean ?? mark.inlandWater ?? mark.administrativeArea ?? mark.country
        guard let name else { return nil }
        let region = [mark.administrativeArea, mark.country].compactMap { $0 }.first { $0 != name }
        return (name, region)
    }

    private func name(_ location: CLLocation) async {
        var name = "My location", region: String?
        if let mark = try? await CLGeocoder().reverseGeocodeLocation(location).first {
            name = mark.locality ?? mark.name ?? name
            region = mark.country
        }
        onPlace?(Place(id: Place.currentLocationID, name: name, region: region,
                       latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                       timeZoneID: TimeZone.current.identifier, isCurrentLocation: true))
    }
}
