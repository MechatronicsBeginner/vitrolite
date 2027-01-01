import MapKit
import Observation

/// Suggests addresses and places as someone types, from Apple Maps. Apple gets the typed words, never the phone's location.
@MainActor
@Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    struct Suggestion: Identifiable { let id: Int, title: String, subtitle: String, completion: MKLocalSearchCompletion }
    enum Problem: LocalizedError {
        case notFound, outside
        var errorDescription: String? { self == .outside ? "That place is outside Toronto." : "Apple Maps could not place that address." }
    }

    private(set) var suggestions: [Suggestion] = []
    private(set) var problem: String?
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        completer.region = MKCoordinateRegion(center: Coordinate(lat: 43.72, lon: -79.38).clLocation, latitudinalMeters: 40_000, longitudinalMeters: 50_000)
    }

    func look(for text: String) {
        problem = nil
        if text.trimmingCharacters(in: .whitespaces).count < 3 {
            completer.cancel()
            suggestions = []
        } else { completer.queryFragment = text }
    }

    /// Suggestions have no position, so the chosen one is looked up.
    func place(_ suggestion: Suggestion) async throws -> TripEnd {
        let found = try await MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion.completion)).start()
        guard let spot = found.mapItems.first?.placemark.coordinate else { throw Problem.notFound }
        let here = Coordinate(lat: spot.latitude, lon: spot.longitude)
        guard AppModel.isInToronto(here) else { throw Problem.outside }
        return TripEnd(kind: .address, name: suggestion.title, coordinate: here)
    }

    /// For Siri, which has whole words and no list to pick from while typing.
    static func addresses(_ text: String) async -> [TripEnd] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        request.region = MKCoordinateRegion(center: Coordinate(lat: 43.72, lon: -79.38).clLocation, latitudinalMeters: 40_000, longitudinalMeters: 50_000)
        guard let found = try? await MKLocalSearch(request: request).start() else { return [] }
        return found.mapItems.prefix(5).compactMap { item in
            let spot = item.placemark.coordinate, here = Coordinate(lat: spot.latitude, lon: spot.longitude)
            return AppModel.isInToronto(here) ? TripEnd(kind: .address, name: item.name ?? text, coordinate: here) : nil
        }
    }

    // The completer calls back on the main thread.
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            suggestions = self.completer.results.prefix(10).enumerated().map { Suggestion(id: $0.offset, title: $0.element.title, subtitle: $0.element.subtitle, completion: $0.element) }
            problem = nil
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        MainActor.assumeIsolated {
            suggestions = []
            problem = "Addresses could not be searched. Stations and stops still can."
        }
    }
}
