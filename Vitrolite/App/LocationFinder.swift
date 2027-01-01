import CoreLocation

enum LocationError: LocalizedError {
    case denied
    var errorDescription: String? { "Location is turned off for Vitrolite. Allow it in Settings to see the stops around you." }
}

/// Finds the phone once at a time. iOS only asks for permission when the person taps something that needs it.
@MainActor
final class LocationFinder: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    /// Everyone waiting for the same answer: a plan and the place picker can both want it.
    private var waiting: [CheckedContinuation<Coordinate, Error>] = []
    /// Whether looking would show no permission question.
    var isAllowed: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func find() async throws -> Coordinate {
        try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 { proceed() }
        }
    }

    private func proceed() {
        guard !waiting.isEmpty else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(.failure(LocationError.denied))
        }
    }

    private func finish(_ result: Result<Coordinate, Error>) {
        let answered = waiting
        waiting = []
        for continuation in answered { continuation.resume(with: result) }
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
