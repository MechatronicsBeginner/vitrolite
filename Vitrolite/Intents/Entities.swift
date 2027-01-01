import AppIntents
import CoreSpotlight

/// A station, or a bus or streetcar stop.
struct StopEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Stop or Station"
    static var defaultQuery = StopEntityQuery()

    /// "station:Pape" or "stop:15150".
    let id: String
    let place: TripEnd
    /// "Lines 1 and 2", or "Stop 15150".
    let detail: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(place.name)", subtitle: "\(detail)") }

    init?(_ place: TripEnd, in network: TransitNetwork) {
        guard place.kind == .station || place.kind == .stop, let key = place.key else { return nil }
        id = key
        self.place = place
        detail = place.detail(in: network)
    }
}

struct StopEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [StopEntity] {
        let data = try await Assistant.data()
        return identifiers.compactMap { TripEnd(key: $0, network: data.network, stops: data.stops) }.compactMap { StopEntity($0, in: data.network) }
    }
    func entities(matching string: String) async throws -> [StopEntity] {
        let data = try await Assistant.data()
        return TripEnd.search(string, network: data.network, stops: data.stops).compactMap { StopEntity($0, in: data.network) }
    }
    /// Saved ones first. Siri's ready-made phrases only know the places listed here.
    func suggestedEntities() async throws -> [StopEntity] {
        let data = try await Assistant.data()
        return Kept.stops(data.network).compactMap { StopEntity($0, in: data.network) }
    }
}

/// Anywhere a trip can end: a station, a stop, or an address.
struct DestinationEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Destination"
    static var defaultQuery = DestinationQuery()

    let id: String
    let place: TripEnd
    let detail: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(place.name)", subtitle: "\(detail)") }

    init?(_ place: TripEnd, in network: TransitNetwork) {
        guard let key = place.key else { return nil }
        id = key
        self.place = place
        detail = place.detail(in: network)
    }
}

struct DestinationQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [DestinationEntity] {
        let data = try await Assistant.data()
        return identifiers.compactMap { TripEnd(key: $0, network: data.network, stops: data.stops) }.compactMap { DestinationEntity($0, in: data.network) }
    }
    func entities(matching string: String) async throws -> [DestinationEntity] {
        let data = try await Assistant.data(), wanted = string.lowercased()
        let own = Kept.places.filter { $0.name.lowercased().contains(wanted) }
        let listed = own + TripEnd.search(string, network: data.network, stops: data.stops)
        // Apple Maps is only asked about words that are no place of the app's own.
        let found = listed.isEmpty ? await within(4) { await PlaceSearch.addresses(string) } ?? [] : listed
        return found.compactMap { DestinationEntity($0, in: data.network) }
    }
    func suggestedEntities() async throws -> [DestinationEntity] {
        let data = try await Assistant.data()
        return (Kept.places + Kept.stops(data.network)).compactMap { DestinationEntity($0, in: data.network) }
    }
}

/// A subway or LRT line, or a bus or streetcar route.
struct LineEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Line or Route"
    static var defaultQuery = LineQuery()

    let route: RouteChoice
    var id: String { route.id }
    var displayRepresentation: DisplayRepresentation {
        route.line == nil ? DisplayRepresentation(title: "\(route.title)") : DisplayRepresentation(title: "Line \(route.route)", subtitle: "\(route.name)")
    }
}

struct LineQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [LineEntity] {
        let names = try await Assistant.data().routeNames
        return identifiers.compactMap { RouteChoice(id: $0, names: names) }.map(LineEntity.init)
    }
    func entities(matching string: String) async throws -> [LineEntity] {
        RouteChoice.search(string, names: try await Assistant.data().routeNames).map(LineEntity.init)
    }
    func suggestedEntities() async throws -> [LineEntity] {
        RouteChoice.usual(try await Assistant.data().routeNames).map(LineEntity.init)
    }
}

/// What the person saved in the app, read from its settings because the app itself may not be open.
enum Kept {
    /// Saved addresses, then recent places.
    static var places: [TripEnd] {
        let saved: [TripEnd] = Store.load("places") ?? [], recent: [TripEnd] = Store.load("recentPlaces") ?? []
        return saved + recent.filter { $0.kind == .address && !saved.contains($0) }
    }
    /// Saved stations and stops, then every other station.
    static func stops(_ network: TransitNetwork) -> [TripEnd] {
        let stations: [String] = Store.load("stations") ?? [], stops: [Stop] = Store.load("stops") ?? []
        return stations.filter { network.stations[$0] != nil }.map { .station($0, in: network) } + stops.map(TripEnd.stop)
            + network.stationNames.filter { !stations.contains($0) }.map { .station($0, in: network) }
    }
}

private extension TripEnd {
    func detail(in network: TransitNetwork) -> String {
        switch kind {
        case .station: ServiceAlert.names(of: network.lines(at: name))
        case .stop: "Stop \(code ?? "")"
        case .address, .here: "Address"
        }
    }
}

// MARK: Spotlight

extension StopEntity: IndexedEntity {}
extension DestinationEntity: IndexedEntity {}

/// Makes stations, saved stops and saved addresses findable from the Home Screen. The index stays on the phone.
@MainActor
enum SpotlightIndex {
    private static var last: Task<Void, Never>?

    /// Called when the app opens and when something is saved or removed.
    static func update(_ network: TransitNetwork) {
        AppShortcuts.updateAppShortcutParameters()
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let stops = Kept.stops(network).compactMap { StopEntity($0, in: network) }
        let saved: [TripEnd] = Store.load("places") ?? [], places = saved.compactMap { DestinationEntity($0, in: network) }
        // An index may only be changed by one task at a time.
        last = Task { [last] in
            await last?.value
            await write(stops, places)
        }
    }

    private static func write(_ stops: [StopEntity], _ places: [DestinationEntity]) async {
        let now = Set((stops.map(\.id) + places.map(\.id))), before: Set<String> = Store.load("indexed") ?? []
        guard now != before else { return }
        let index = CSSearchableIndex(name: "places"), gone = Array(before.subtracting(now))
        do {
            // Removed first, so that an address someone took out of the app never stays behind.
            if !gone.isEmpty {
                try await index.deleteAppEntities(identifiedBy: gone, ofType: StopEntity.self)
                try await index.deleteAppEntities(identifiedBy: gone, ofType: DestinationEntity.self)
            }
            try await index.indexAppEntities(stops)
            if !places.isEmpty { try await index.indexAppEntities(places) }
            Store.save(now, "indexed")
        } catch {} // Tried again when the app next opens, because "indexed" still has the old list.
    }
}
