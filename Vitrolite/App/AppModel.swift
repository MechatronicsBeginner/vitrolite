import Foundation
import Observation

enum AppTab: String, Hashable, Codable { case map, arrivals, plan, explore, saved }

/// Something tapped on the map.
enum MapSelection: Hashable, Identifiable {
    case station(String)
    case stop(Stop)
    case train(pattern: String, id: Int)
    case vehicle(String)
    case bikes(String)
    case nearby
    case nightBuses

    var id: String {
        switch self {
        case .station(let name): "station-" + name
        case .stop(let stop): "stop-" + stop.id
        case .train(let pattern, let id): "train-\(pattern)-\(id)"
        case .vehicle(let id): "vehicle-" + id
        case .bikes(let id): "bikes-" + id
        case .nearby: "nearby"
        case .nightBuses: "night"
        }
    }
}

struct MapLayers: Codable, Hashable {
    var trains = true, streetcars = true, buses = false, bikes = false
}

/// A request to move the map. The ID makes repeating the same move possible.
struct MapCommand: Equatable {
    enum Target: Equatable { case network, downtown, around(Coordinate, metres: Double), fit([Coordinate]) }
    let id = UUID()
    let target: Target
    static func == (a: MapCommand, b: MapCommand) -> Bool { a.id == b.id }
}

enum Feed: Hashable { case trains, vehicles, bikes, alerts }

@MainActor
@Observable
final class AppModel {
    let network: TransitNetwork
    /// Stops, route names, night buses and streetcar lines. Replaced when newer ones are downloaded, or their first day comes.
    private(set) var surface: SurfaceNetwork
    var stops: [Stop] { surface.stops }
    var routeNames: [String: String] { surface.routeNames }
    var night: NightNetwork { surface.night }
    private var surfaceFile: SurfaceFile
    /// For when nothing live answers. Replaced when a newer one is downloaded.
    private(set) var timetable: Timetable?
    private let timetables: TimetableStore
    nonisolated private static let surfaces = CityStore<SurfaceFile>("surface.json"), trips = CityStore<TripTable>("trips.json")
    private var timetableTried: Date?
    let client: TransitClient
    /// Subway and LRT only, from usual gaps between trains, for days the timetable does not cover.
    let planner: TripPlanner
    let journeys: JourneyPlanner
    let lineAlerts = LineAlerts.shared
    /// The trip being made now, if any.
    let companion = RideCompanion.shared

    // Live data
    private(set) var trackers: [String: TrainTracker] = [:]
    private(set) var vehicles: [Vehicle] = []
    private(set) var bikes: [BikeStation] = []
    /// The ones that apply now.
    private(set) var alerts: [ServiceAlert] = []
    /// With the ones that have not begun, for trips later on.
    private(set) var allAlerts: [ServiceAlert] = []
    private(set) var alertsChecked: Date?
    private(set) var problems: [Feed: String] = [:]
    private(set) var trainsLoaded = false
    /// Whether any line is running. Nil until the first answer about all of them.
    private(set) var subway: SubwayState?
    /// Subway times are coming from the TTC's second feed, which has gaps.
    private(set) var onBackup = false
    /// Lines with no live trains or times, because the TTC's stopped changing.
    private(set) var stoppedLines: Set<TransitLine> = []
    var hidesStoppedNotice = false
    private var trainsAsked: [String: Date] = [:]

    // Navigation
    /// Reopens where it was left. Launching with "-tab plan" opens that tab, which the automatic build uses for screenshots.
    var tab = UserDefaults.standard.string(forKey: "tab").flatMap(AppTab.init) ?? Store.load("lastTab") ?? .map {
        didSet { if tab != oldValue { Store.save(tab, "lastTab"); Task { await loadTrains() } } }
    }
    var selection: MapSelection? {
        didSet {
            guard selection != oldValue else { return }
            following = nil
            if case .station(let name) = selection { Habits.looked(at: name, in: network) }
        }
    }
    var following: Train.ID?
    /// The planned trip on the map.
    var shownTrip: Journey? { didSet { if shownTrip != oldValue { (arriving, arrivingFailed) = (nil, false) } } }
    /// Off to see the rest of the network around the trip.
    var showsOnlyTrip = true
    /// Buses and streetcars with the stops ahead of them, for the trip on the map. Nil until they are known.
    private(set) var arriving: [SurfaceTrip]?
    private(set) var arrivingFailed = false
    /// The ride-along screen, in the Plan tab.
    var showsRide = false
    private(set) var command = MapCommand(target: .downtown)
    private(set) var location: Coordinate?
    private(set) var locationProblem: String?
    private(set) var locationDenied = false

    // Remembered between launches
    var layers: MapLayers { didSet { Store.save(layers, "layers"); Task { await refreshLayers() } } }
    var savedStations: [String] { didSet { Store.save(savedStations, "stations"); SpotlightIndex.update(network) } }
    var savedStops: [Stop] { didSet { Store.save(savedStops, "stops"); SpotlightIndex.update(network) } }
    var line: TransitLine { didSet { Store.save(line, "line"); Task { await loadTrains() } } }
    var origin: TripEnd { didSet { Store.save(origin, "tripFrom") } }
    var destination: TripEnd { didSet { Store.save(destination, "tripTo") } }
    /// Addresses, kept on this phone only.
    private(set) var savedPlaces: [TripEnd] { didSet { Store.save(savedPlaces, "places"); SpotlightIndex.update(network) } }
    /// Addresses, stations and stops chosen for a trip, the newest first. Also only on this phone.
    private(set) var recentPlaces: [TripEnd] { didSet { Store.save(recentPlaces, "recentPlaces") } }
    var stepFreeOnly: Bool { didSet { Store.save(stepFreeOnly, "stepFree") } }
    /// Not remembered between launches: a line is avoided for today's reason, and a forgotten filter would quietly make every trip worse.
    /// Launching with "-avoid 1,501" sets it, for screenshots.
    var avoidedLines = AvoidedLines(chosen: Set((UserDefaults.standard.string(forKey: "avoid") ?? "").split(separator: ",").map(String.init)))
    /// Who the fares are for.
    var rider: Rider { didSet { Store.save(rider, "rider") } }
    var palette: LinePalette { didSet { Store.save(palette, "palette") } }

    private let finder = LocationFinder()
    #if DEBUG
    private let pretendNow: Date?
    #endif

    private init(network: TransitNetwork, surfaceFile: SurfaceFile, timetable: Timetable?, timetables: TimetableStore) {
        let surface = surfaceFile.network(on: Date()), stops = surface.stops
        self.network = network
        self.surfaceFile = surfaceFile
        self.surface = surface
        self.timetable = timetable
        self.timetables = timetables
        let lines = LineCheck(file: LineCheck.standardFile)
        #if DEBUG
        // "-scheduledAt 2027-01-04T08:30:00-05:00" photographs the timetable fallback: no live trains, and times from that moment.
        // "-closedAt 2027-01-05T03:00:00-05:00" photographs a closed subway: the TTC answers, and has no trains.
        // "-timetableAt" moves only the timetable to that moment, and leaves live times alone.
        func date(_ key: String) -> Date? { UserDefaults.standard.string(forKey: key).flatMap { ISO8601DateFormatter().date(from: $0) } }
        let closedAt = date("closedAt"), pretendFeeds = date("scheduledAt") ?? closedAt
        pretendNow = pretendFeeds ?? date("timetableAt")
        client = pretendFeeds == nil ? TransitClient(network: network, stops: stops, lines: lines) : TransitClient(network: network, stops: stops, lines: lines) { url in
            if closedAt != nil, url.host == "ntas.ttc.ca" {
                return try JSONEncoder().encode(url.lastPathComponent.split(separator: "|").map { ["stopCode": String($0), "nextTrains": ""] })
            }
            if url.host == "ntas.ttc.ca" || url.path.hasPrefix("/trips/subway") { throw URLError(.cannotConnectToHost) }
            return try await TransitClient.live(url)
        }
        #else
        client = TransitClient(network: network, stops: stops, lines: lines)
        #endif
        planner = TripPlanner(network: network)
        journeys = JourneyPlanner(network: network) { Self.readTrips() }
        /// `old` is where versions before address search kept a station's name.
        func end(_ key: String, _ old: String, or fallback: String) -> TripEnd {
            if let end: TripEnd = Store.load(key), end.kind != .station || network.stations[end.name] != nil { return end }
            let name: String? = Store.load(old)
            return .station(name.flatMap { network.stations[$0] == nil ? nil : $0 } ?? fallback, in: network)
        }
        layers = Store.load("layers") ?? MapLayers()
        savedStations = (Store.load("stations") ?? ["Union", "Bloor-Yonge", "St George"]).filter { network.stations[$0] != nil }
        savedStops = Stop.refresh(Store.load("stops") ?? [], from: stops)
        line = Store.load("line") ?? .one
        origin = end("tripFrom", "origin", or: "Union")
        destination = end("tripTo", "destination", or: "Aga Khan Park & Museum")
        savedPlaces = Store.load("places") ?? []
        recentPlaces = Store.load("recentPlaces") ?? []
        stepFreeOnly = Store.load("stepFree") ?? false
        rider = Store.load("rider") ?? .adult
        palette = Store.load("palette") ?? .standard
        // "-station Union" opens with that station's sheet up, also for screenshots.
        if let name = UserDefaults.standard.string(forKey: "station"), network.stations[name] != nil { selection = .station(name) }
        // "-around Union -metres 700" opens the map that close to a station, to photograph the vehicle pictures.
        if let place = UserDefaults.standard.string(forKey: "around").flatMap({ network.stations[$0] }) {
            command = MapCommand(target: .around(place, metres: max(100, UserDefaults.standard.double(forKey: "metres"))))
        }
        // "-night YES" opens with the night buses, for screenshots too.
        if UserDefaults.standard.bool(forKey: "night") { selection = .nightBuses }
        lineAlerts.onOpen = { [weak self] in
            self?.selection = nil
            self?.tab = .saved
        }
        lineAlerts.onOpenRide = { [weak self] in self?.openRide() }
        // Someone who opens the app in the middle of a trip wants that trip.
        if companion.ride != nil { (tab, showsRide) = (.plan, true) }
    }

    static func load() async throws -> AppModel {
        let files = try await files()
        let model = AppModel(network: files.network, surfaceFile: files.surface, timetable: files.timetable, timetables: files.timetables)
        Assistant.app = model
        SpotlightIndex.update(model.network)
        return model
    }

    /// The newest timetable for planning: the one in the app, or a later download.
    nonisolated static func readTrips() -> TripTable? {
        let bundled = Bundle.main.url(forResource: "trips", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
        return trips.load(bundled: bundled, now: Date())
    }

    /// Everything read from files. Siri's answers need it too, without the rest of the app.
    nonisolated static func files() async throws -> (network: TransitNetwork, surface: SurfaceFile, timetable: Timetable?, timetables: TimetableStore) {
        try await Task.detached(priority: .userInitiated) {
            func file(_ name: String) throws -> Data {
                guard let url = Bundle.main.url(forResource: name, withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
                return try Data(contentsOf: url)
            }
            let network = try TransitNetwork(json: file("network"))
            let timetables = TimetableStore(network: network, file: TimetableStore.standardFile)
            let bundled = try file("surface")
            return (network, try surfaces.load(bundled: bundled, now: Date()) ?? SurfaceFile(checking: bundled, now: Date()),
                    timetables.load(bundled: try? file("timetable"), now: Date()), timetables) // the app still works without a timetable
        }.value
    }

    // MARK: Live feeds

    func runFeeds() async {
        async let trains: Void = every(seconds: 20) { await self.loadTrains() }
        async let vehicles: Void = every(seconds: 15) { await self.loadVehicles() }
        async let others: Void = every(seconds: 60) { await self.loadAlerts(); await self.loadBikes() }
        async let ride: Void = every(seconds: 20) { await self.companion.check(with: self.client) }
        async let timetable: Void = every(seconds: 600) { await self.updateTimetable() }
        _ = await (trains, vehicles, others, ride, timetable)
    }

    private func every(seconds: Double, _ work: @MainActor @Sendable () async -> Void) async {
        while !Task.isCancelled {
            await work()
            try? await Task.sleep(for: .seconds(seconds))
        }
    }

    /// Runs one download and records whether it worked. Being cancelled is not a failure.
    private func attempt(_ feed: Feed, _ work: () async throws -> Void) async {
        do {
            try await work()
            problems[feed] = nil
        } catch {
            if !Task.isCancelled { problems[feed] = error.localizedDescription }
        }
    }

    /// Only the trains on screen, and never the same ones twice within 15 seconds.
    private func loadTrains() async {
        let shown = switch tab {
        case .map: watchesTrains ? network.patterns : []
        case .arrivals: network.patterns(on: line)
        default: [Pattern]()
        }
        let start = Date()
        let due = shown.filter { start.timeIntervalSince(trainsAsked[$0.id] ?? .distantPast) > 15 }
        guard !due.isEmpty else { return }
        for pattern in due {
            // Back after a break: old positions would be wrong, so show none until new ones arrive.
            if start.timeIntervalSince(trainsAsked[pattern.id] ?? start) > 90 { trackers[pattern.id] = nil }
            trainsAsked[pattern.id] = start
        }
        await attempt(.trains) {
            let positions = try await client.trainPositions(on: due)
            onBackup = await client.showsBackupTimes
            stoppedLines = await client.stoppedLines()
            let now = Date()
            for pattern in due {
                // Left out because its times stopped changing: remove its trains at once, without coasting.
                guard !stoppedLines.contains(pattern.line) else { trackers[pattern.id] = nil; continue }
                trackers[pattern.id, default: TrainTracker()].update(pattern: pattern, measured: positions[pattern.id] ?? [], now: now)
            }
            trainsLoaded = trainsAsked.count == network.patterns.count
        }
        // A stopped line says nothing either way, and the backup's gaps are no proof that the subway is closed.
        let working = network.patterns.filter { !stoppedLines.contains($0.line) }, watched = working.isEmpty ? network.patterns : working
        let silent = problems[.trains] != nil || working.isEmpty || onBackup && allTrains.isEmpty
        let live: [[Int]?] = problems[.trains] == nil && !allTrains.isEmpty ? [[0]] : silent ? [nil] : [[]]
        subway = !trainsLoaded && problems[.trains] == nil ? nil
            : SubwayState(live: live, hours: live == [[0]] ? nil : timetable?.hours(watched.map { ($0.id, nil) }, at: now))
    }

    private func loadVehicles() async {
        let trip = shownTrip, forTrip = focus?.watched(at: now).contains { $0.ride.line == nil } ?? false
        guard layers.streetcars || layers.buses || forTrip else { return }
        await attempt(.vehicles) { vehicles = try await client.vehicles() }
        guard forTrip else { return }
        let found = try? await client.surfaceTrips()
        guard !Task.isCancelled, trip == shownTrip else { return }
        (arriving, arrivingFailed) = (found, found == nil)
    }

    // MARK: The trip on the map

    /// Set while the map shows one trip and little else.
    var focus: TripFocus? { showsOnlyTrip ? shownTrip.map(TripFocus.init) : nil }

    /// Whether the map needs trains: for the layer, or for a ride of the trip it is focused on.
    var watchesTrains: Bool { focus?.watched(at: now).contains { $0.ride.line != nil } ?? layers.trains }

    var mapTrains: [Train] {
        guard let focus else { return layers.trains ? allTrains : [] }
        return TripFocus.trains(for: focus.watched(at: now), among: allTrains, in: network, clock: Date())
    }

    var mapVehicles: [Vehicle] {
        guard let focus else { return vehicles }
        let wanted = TripFocus.vehicles(for: focus.watched(at: now), among: arriving ?? [], clock: Date())
        return vehicles.filter { wanted.contains($0.id) }
    }

    /// Why the trip has no live buses or streetcars on the map, when it should.
    var tripVehiclesMissing: Bool {
        guard let watched = focus?.watched(at: now), watched.contains(where: { $0.ride.line == nil }) else { return false }
        return arrivingFailed || problems[.vehicles] != nil
    }

    func fitTrip() { if let shownTrip { move(to: .fit(shownTrip.places)) } }

    private func loadBikes() async {
        guard layers.bikes else { return }
        await attempt(.bikes) { bikes = try await client.bikes() }
    }

    private func loadAlerts() async {
        await attempt(.alerts) {
            allAlerts = try await client.allAlerts()
            alerts = allAlerts.filter { $0.isActive(at: Date()) }
            alertsChecked = Date()
            lineAlerts.listed(alerts)
        }
    }

    /// Alerts on the lines and routes someone chose, at any hour: the hours are only for notifications.
    var chosenLineAlerts: [ServiceAlert] { lineAlerts.watch.isOn ? lineAlerts.watch.matching(alerts, on: network) : [] }
    var unseenLineAlerts: [ServiceAlert] { lineAlerts.memory.unseen(in: chosenLineAlerts) }

    /// Fetches the newest timetable now and then. If that fails the app keeps the one it has, which says itself when it has run out.
    private func updateTimetable() async {
        let now = Date()
        await showSurface(on: now)
        guard TimetableStore.isDue(lastGood: Store.load("timetableChecked"), lastTry: timetableTried, now: now) else { return }
        timetableTried = now
        let (client, timetables, current, known) = (client, timetables, timetable, surfaceFile.version)
        // Away from the main thread, because checking every trip takes a moment.
        let work = Task.detached(priority: .utility) { try timetables.adopt(try await client.cityFile("timetable.json"), over: current, now: now) }
        guard let newest = try? await work.value else { return }
        timetable = newest
        // The other two are bigger and come from the same City file, so they are only fetched when that one changed.
        if let version = newest.version, version > known {
            let more = Task.detached(priority: .utility) {
                // For planning: saved, not kept in memory. GitHub can serve old copies for a few minutes, and then this tries again later.
                guard try Self.trips.adopt(try await client.cityFile("trips.json"), now: now).version >= version else { throw CityFileProblem.dates }
                return try Self.surfaces.adopt(try await client.cityFile("surface.json"), now: now)
            }
            guard let file = try? await more.value else { return }
            await journeys.reset()
            surfaceFile = file
            await showSurface(on: now)
            guard file.version >= version else { return }
        }
        Store.save(now, "timetableChecked")
    }

    /// The stops for today, which change on the first day of a new timetable.
    private func showSurface(on now: Date) async {
        let today = surfaceFile.network(on: now)
        guard today.version != surface.version else { return }
        surface = today
        savedStops = Stop.refresh(savedStops, from: today.stops)
        await client.use(today.stops)
        await journeys.reset()
    }

    /// For a step-free plan, which should not rest on an old answer.
    func refreshAlerts() async {
        if problems[.alerts] != nil || Date().timeIntervalSince(alertsChecked ?? .distantPast) > 90 { await loadAlerts() }
    }

    var elevatorOutages: [String: [ServiceAlert]] { network.elevatorOutages(in: alerts) }

    /// Set while the alerts feed is failing. Outages from the last good answer still count until it recovers.
    var elevatorProblem: String? {
        guard problems[.alerts] != nil else { return nil }
        return "Elevator outages could not be checked" + (alertsChecked.map { " since \(Clock.text($0))" } ?? "") + ". Check ttc.ca before you go."
    }

    private func refreshLayers() async {
        await loadTrains()
        if layers.bikes, bikes.isEmpty { await loadBikes() }
        if layers.streetcars || layers.buses, vehicles.isEmpty { await loadVehicles() }
    }

    func trains(on pattern: Pattern) -> [Train] { trackers[pattern.id]?.trains ?? [] }
    var allTrains: [Train] { network.patterns.flatMap(trains) }

    /// The time for anything read from the timetable.
    var now: Date {
        #if DEBUG
        pretendNow ?? Date()
        #else
        Date()
        #endif
    }

    /// The first train of each line that is closed now, by the timetable.
    var openings: [TransitLine: Date] {
        var found: [TransitLine: Date] = [:]
        for line in TransitLine.allCases {
            if case .closed(let opening)? = timetable?.hours(network.patterns(on: line).map { ($0.id, nil) }, at: now) { found[line] = opening }
        }
        return found
    }

    /// Whether trains run at these places now.
    func state<Key: Hashable>(_ answers: [Key: [Int]?], _ place: (Key) -> (pattern: String, index: Int)?) -> SubwayState {
        SubwayState(live: answers.values, hours: timetable?.hours(answers.keys.compactMap(place).map { ($0.pattern, $0.index) }, at: now))
    }

    /// The timetable's next trains by key, for when nothing live answers or the subway is closed. Otherwise nil.
    func scheduled<Key: Hashable>(insteadOf answers: [Key: [Int]?], _ state: SubwayState, _ place: (Key) -> (pattern: String, index: Int)?) -> [Key: [Date]]? {
        guard Timetable.standsIn(for: answers.values) || state.opening != nil else { return nil }
        var times: [Key: [Date]] = [:]
        for key in answers.keys {
            if let place = place(key) { times[key] = timetable?.departures(place.pattern, at: place.index, after: now) }
        }
        return times
    }

    // MARK: Actions

    func move(to target: MapCommand.Target) { command = MapCommand(target: target) }

    func showOnMap(_ selection: MapSelection) {
        shownTrip = nil
        tab = .map
        self.selection = selection
        switch selection {
        case .station(let name): if let place = network.stations[name] { move(to: .around(place, metres: 1400)) }
        case .stop(let stop): move(to: .around(stop.coordinate, metres: 500))
        default: break
        }
    }

    func showOnMap(_ trip: Journey) {
        selection = nil
        shownTrip = trip
        showsOnlyTrip = true
        tab = .map
        fitTrip()
        // "-tripLeg YES" moves on to its first walk, for screenshots.
        if UserDefaults.standard.bool(forKey: "tripLeg"), case .walk(let walk)? = trip.steps.first { move(to: .fit(walk.path)) }
        Task {
            async let trains: Void = loadTrains()
            await loadVehicles()
            await trains
        }
    }

    func plan(from: String? = nil, to: String? = nil) {
        plan(from: from.map { .station($0, in: network) }, to: to.map { .station($0, in: network) })
    }

    func plan(from: TripEnd?, to: TripEnd?) {
        if let from { origin = from }
        if let to { destination = to }
        selection = nil
        tab = .plan
    }

    func startRide(_ trip: Journey) {
        companion.start(trip)
        if destination.name == trip.to { Habits.started(to: destination, in: network) }
        openRide()
    }

    func openRide() {
        guard companion.ride != nil else { return }
        selection = nil
        tab = .plan
        showsRide = true
    }

    func endRide() {
        showsRide = false
        companion.end()
    }

    func toggle(place: TripEnd) {
        if let i = savedPlaces.firstIndex(of: place) { savedPlaces.remove(at: i) } else { savedPlaces.append(place) }
    }

    func remember(place: TripEnd) {
        guard place.kind != .here else { return }
        recentPlaces = Array(([place] + recentPlaces.filter { ($0.kind, $0.name, $0.code) != (place.kind, place.name, place.code) }).prefix(8))
    }

    func isSaved(_ end: TripEnd) -> Bool {
        switch end.kind {
        case .station: savedStations.contains(end.name)
        case .stop: savedStops.contains { $0.code == end.code }
        case .address: savedPlaces.contains(end)
        case .here: false
        }
    }

    /// Where the phone is. Nil if finding out would put up iOS's permission question and `asking` is false.
    func here(asking: Bool) async throws -> Coordinate? {
        guard asking || finder.isAllowed else { return nil }
        let here = try await finder.find()
        location = here
        return here
    }

    /// The same end with its position: "here" is looked up, and a stop or station may have moved since it was chosen.
    func located(_ end: TripEnd) async throws -> TripEnd {
        switch end.kind {
        case .here:
            let here = try await finder.find()
            location = here
            return TripEnd(kind: .here, name: end.name, coordinate: here)
        case .station: return .station(end.name, in: network)
        case .stop: return stops.first { $0.code == end.code }.map(TripEnd.stop) ?? end
        case .address: return end
        }
    }

    /// For a trip that leaves now: what is coming near its start.
    func liveTimes(near start: TripEnd) async -> LiveTimes {
        await client.liveTimes(around: start)
    }

    func toggle(station: String) {
        if let i = savedStations.firstIndex(of: station) { savedStations.remove(at: i) } else { savedStations.append(station) }
    }

    func toggle(stop: Stop) {
        if let i = savedStops.firstIndex(where: { $0.id == stop.id }) { savedStops.remove(at: i) } else { savedStops.append(stop) }
    }

    func isSaved(_ stop: Stop) -> Bool { savedStops.contains { $0.id == stop.id } }

    /// Opens the night page, with the buses and streetcars themselves on the map.
    func showNightBuses() {
        layers.buses = true
        layers.streetcars = true
        shownTrip = nil
        tab = .map
        selection = .nightBuses
    }

    func findNearby() async {
        locationProblem = nil
        locationDenied = false
        shownTrip = nil
        selection = .nearby
        do {
            let here = try await finder.find()
            location = here
            if Self.isInToronto(here) { move(to: .around(here, metres: 700)) }
        } catch {
            locationProblem = error.localizedDescription
            locationDenied = error is LocationError
        }
    }

    nonisolated static func isInToronto(_ place: Coordinate) -> Bool { place.distance(to: Coordinate(lat: 43.7, lon: -79.4)) < 45_000 }

    func nearestStops(to place: Coordinate, count: Int = 6) -> [(stop: Stop, metres: Double)] {
        Array(stops.map { (stop: $0, metres: $0.coordinate.distance(to: place)) }.sorted { $0.metres < $1.metres }.prefix(count))
    }

    func nearestStations(to place: Coordinate, count: Int = 2) -> [(name: String, metres: Double)] {
        Array(network.stations.map { (name: $0.key, metres: $0.value.distance(to: place)) }.sorted { $0.metres < $1.metres }.prefix(count))
    }
}

/// Small Codable wrapper around UserDefaults.
enum Store {
    static func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
    static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}
