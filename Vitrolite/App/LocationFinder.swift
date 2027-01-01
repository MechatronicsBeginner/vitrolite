import CoreLocation

enum LocationError: LocalizedError {
    case denied
    var errorDescription: String? { "Location is turned off for Vitrolite. You can allow it in Settings, under Privacy & Security, Location Services." }
}

/// Asks for the phone's location once, only when the person taps the location button.
@MainActor
final class LocationFinder: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<Coordinate, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func find() async throws -> Coordinate {
        finish(.failure(CancellationError()))
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            proceed()
        }
    }

    private func proceed() {
        guard waiting != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(.failure(LocationError.denied))
        }
    }

    private func finish(_ result: Result<Coordinate, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    // CLLocationManager calls back on the thread that created it, which is the main thread.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { proceed() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let place = locations.last?.coordinate else { return }
        let found = Coordinate(lat: place.latitude, lon: place.longitude)
        MainActor.assumeIsolated { finish(.success(found)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(error)) }
    }
}
