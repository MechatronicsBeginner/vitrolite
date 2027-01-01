import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct BikeStation: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let coordinate: Coordinate
    let bikes: Int, ebikes: Int, docks: Int
    var available: Int { bikes + ebikes }
}

enum TransitError: LocalizedError {
    case server(String, Int), refused, noAnswer, stopNumbersUnclear, stopNotCovered
    var errorDescription: String? {
        switch self {
        case .server(let host, let code): "\(host) answered with error \(code)."
        case .refused: "The TTC is refusing requests for the moment."
        case .noAnswer: "The TTC subway feed is not answering."
        case .stopNumbersUnclear: "The TTC is changing its stop numbers, and the app cannot tell which ones its live times use. Wrong times would be worse than none."
        case .stopNotCovered: "The TTC's live times do not include this stop."
        }
    }
}

/// Remembers answers for a short while, and lets simultaneous callers share one request.
actor ShortCache<Value: Sendable> {
    private struct Entry { let id: UUID, made: Date, task: Task<Value, Error> }
    private var entries: [String: Entry] = [:]
    private let life: TimeInterval
    init(life: TimeInterval) { self.life = life }

    func value(_ key: String, load: @escaping @Sendable () async throws -> Value) async throws -> Value {
        if let entry = entries[key], Date().timeIntervalSince(entry.made) < life { return try await entry.task.value }
        let entry = Entry(id: UUID(), made: Date(), task: Task { try await load() })
        entries[key] = entry
        do { return try await entry.task.value } catch {
            if entries[key]?.id == entry.id { entries[key] = nil } // never remember a failure
            throw error
        }
    }
}

/// Like ShortCache, but asks for many keys in one request. Keys with no answer are left out.
actor BatchCache<Value: Sendable> {
    private struct Entry { let made: Date, batch: Task<[String: Value], Error> }
    private var entries: [String: Entry] = [:]
    private let life: TimeInterval, size: Int
    init(life: TimeInterval, size: Int) { self.life = life; self.size = size }

    func values(_ keys: [String], load: @escaping @Sendable ([String]) async throws -> [String: Value]) async -> [String: Result<Value, Error>] {
        let now = Date()
        let needed = keys.filter { now.timeIntervalSince(entries[$0]?.made ?? .distantPast) >= life }
        for start in stride(from: 0, to: needed.count, by: size) {
            let part = Array(needed[start..<min(start + size, needed.count)])
            let entry = Entry(made: now, batch: Task { try await load(part) })
            for key in part { entries[key] = entry }
        }
        let asked = keys.compactMap { key in entries[key].map { (key, $0.batch) } }
        var found: [String: Result<Value, Error>] = [:]
        for (key, batch) in asked {
            do { if let value = try await batch.value[key] { found[key] = .success(value) } } catch {
                found[key] = .failure(error)
                if entries[key]?.batch == batch { entries[key] = nil } // never remember a failure
            }
        }
        return found
    }
}

/// Makes every caller wait out a refusal, so the app backs off instead of asking harder.
actor Cooldown {
    private var until = Date.distantPast
    private let length: TimeInterval
    init(length: TimeInterval) { self.length = length }

    func refused() { until = Date().addingTimeInterval(length) }
    func wait() async throws {
        let left = until.timeIntervalSinceNow
        if left > 0 { try await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
    }
}

/// The stops can be replaced while the app runs, when the City publishes a new list.
private actor StopBook {
    /// The list, and a count of changes, so that an answer read with the last list is not reused.
    private(set) var current: (numbers: StopNumbers, edition: Int)
    init(_ stops: [Stop]) { current = (StopNumbers(stops), 0) }
    func replace(with stops: [Stop]) { current = (StopNumbers(stops), current.edition + 1) }
}

/// Everything the app asks the TTC and Bike Share Toronto for, and the city files from our own repo.
final class TransitClient: Sendable {
    typealias Fetch = @Sendable (URL) async throws -> Data

    private let network: TransitNetwork
    private let stopBook: StopBook
    private let fetch: Fetch
    private let platforms = BatchCache<[Int]>(life: 15, size: 40)
    private let trips = ShortCache<StopTimes>(life: 25)
    private let bikeInfo = ShortCache<Data>(life: 3600)
    private let cooldown: Cooldown
    private let status: SubwaySourceStatus
    private let backup: SubwayBackup
    private let lines: LineCheck
    private let lineOf: [String: TransitLine]

    /// - Parameters:
    ///   - stops: bus and streetcar stops. Without them there are no arrivals.
    ///   - lines: knows which lines have live times that stopped changing.
    ///   - cooldown: seconds to wait after the TTC refuses a request.
    ///   - rest: seconds to go straight to the backup after the usual subway source fails.
    ///   - retry: seconds between tries when the backup answers with no trains.
    init(network: TransitNetwork, stops: [Stop], lines: LineCheck, cooldown: TimeInterval = 15, rest: TimeInterval = 30, retry: TimeInterval = 2,
         fetch: @escaping Fetch = TransitClient.live) {
        self.cooldown = Cooldown(length: cooldown)
        status = SubwaySourceStatus(rest: rest)
        backup = SubwayBackup(pause: retry) { try await fetch(Self.feedAddress("trips/subway")) }
        self.network = network
        self.lines = lines
        lineOf = Dictionary(network.patterns.flatMap { p in p.platforms.map { ($0, p.line) } }, uniquingKeysWith: { a, _ in a })
        stopBook = StopBook(stops)
        self.fetch = fetch
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["User-Agent": "Vitrolite/1.0 (iOS; personal project)"]
        return URLSession(configuration: config)
    }()
    static let live: Fetch = { url in
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw TransitError.server(url.host ?? "The server", http.statusCode) }
        return data
    }

    // MARK: Subway and LRT

    /// True while some of the times on screen may have come from the backup, which has gaps.
    var showsBackupTimes: Bool { get async { await status.showsBackup } }

    /// Lines whose live times stopped changing. Their trains and times are never shown, whichever source they come from.
    func stoppedLines() async -> Set<TransitLine> {
        await lines.stopped { [fetch] in
            try await fetch(URL(string: "https://raw.githubusercontent.com/MechatronicsBeginner/vitrolite/live-lines/live-lines.json")!)
        }
    }

    /// Minutes to the next trains by platform, from the first live source that answers. To add a source, try it here.
    /// It must leave out a platform it knows nothing about: an empty list means "no trains".
    private func load(platforms ids: [String]) async throws -> [String: [Int]] {
        var problem: (any Error)?
        if await !status.mainIsResting {
            do { return try await mainTimes(ids) } catch {
                problem = error
                await status.mainFailed()
            }
        }
        if let times = try? await backup.minutes(at: ids) {
            await status.backupAnswered()
            return times
        }
        // Nothing else is left, so the usual source gets another chance: after the pause it asked for, or at once if it was skipped.
        if let problem, !Self.isRefusal(problem) { throw problem }
        do {
            try await cooldown.wait()
            return try await mainTimes(ids)
        } catch { throw Self.isRefusal(error) ? TransitError.refused : error }
    }

    /// The usual source. One request covers up to 40 platforms, and a platform the TTC leaves out of its answer is missing here too.
    private func mainTimes(_ ids: [String]) async throws -> [String: [Int]] {
        struct Entry: Decodable { let stopCode: String; let nextTrains: String? }
        let data: Data
        do { data = try await fetch(URL(string: "https://ntas.ttc.ca/api/ntas/get-next-train-time/" + ids.joined(separator: "%7C"))!) } catch {
            if Self.isRefusal(error) { await cooldown.refused() }
            throw error
        }
        let rows = try JSONDecoder().decode([Entry].self, from: data)
        if rows.isEmpty { throw TransitError.noAnswer }
        var said: [TransitLine: [String: String]] = [:]
        for row in rows { if let line = lineOf[row.stopCode] { said[line, default: [:]][row.stopCode] = row.nextTrains ?? "" } }
        await lines.saw(said)
        return Dictionary(rows.map { ($0.stopCode, $0.nextTrains.map(TrainEstimator.parse) ?? []) }, uniquingKeysWith: { a, _ in a })
    }

    private static func isRefusal(_ error: any Error) -> Bool {
        if case TransitError.server(_, let code) = error { code == 403 || code == 429 } else { false }
    }

    /// Next trains at a station by pattern ID. A nil value means that platform did not answer.
    func departures(at station: String) async -> [String: [Int]?] {
        let jobs = network.patterns.compactMap { p in p.boardingIndex(station).map { (p, $0) } }
        return Dictionary(uniqueKeysWithValues: await ask(jobs).map { ($0.pattern.id, $0.next) })
    }

    /// Next trains at every boarding platform of one direction, in station order.
    func board(_ pattern: Pattern) async -> [[Int]?] {
        var rows = [[Int]?](repeating: nil, count: pattern.stations.count)
        for answer in await ask(pattern.stations.indices.dropLast().map { (pattern, $0) }) { rows[answer.index] = answer.next }
        return rows
    }

    /// Estimated train positions, by pattern ID, for the directions asked about. Lines whose times stopped changing are left out.
    func trainPositions(on patterns: [Pattern]) async throws -> [String: [Double]] {
        let all = await ask(patterns.flatMap { p in TrainEstimator.sample(count: p.stations.count).map { (p, $0) } })
        let stopped = await stoppedLines(), answers = all.filter { !stopped.contains($0.pattern.line) }
        // With most platforms silent, trains would vanish from the map as if they were not running.
        let failures = answers.compactMap(\.failure)
        guard failures.count * 2 <= answers.count else { throw failures.first { $0 is TransitError } ?? TransitError.noAnswer }
        return Dictionary(grouping: answers, by: \.pattern.id).mapValues { group in
            TrainEstimator.locate(minutes: group[0].pattern.minutes, readings: group.compactMap { a in a.next.map { (a.index, $0) } })
        }
    }

    private struct Answer: Sendable { let pattern: Pattern, index: Int, next: [Int]?, failure: (any Error)? }

    private func ask(_ jobs: [(Pattern, Int)]) async -> [Answer] {
        // Stopped lines are asked about too, because that is how the phone sees them move again.
        let found = await platforms.values(jobs.map { $0.platforms[$1] }) { [self] in try await load(platforms: $0) }
        let stopped = await stoppedLines()
        return jobs.map { pattern, index in
            if stopped.contains(pattern.line) { return Answer(pattern: pattern, index: index, next: nil, failure: TransitError.noAnswer) }
            return switch found[pattern.platforms[index]] {
            case .success(let next)?: Answer(pattern: pattern, index: index, next: next, failure: nil)
            case .failure(let error)?: Answer(pattern: pattern, index: index, next: nil, failure: error)
            case nil: Answer(pattern: pattern, index: index, next: nil, failure: TransitError.noAnswer)
            }
        }
    }

    // MARK: Streetcars, buses, alerts

    func vehicles(now: Date = Date()) async throws -> [Vehicle] {
        try GTFSRealtime.vehicles(try await feed("vehicles/position")).filter {
            now.timeIntervalSince($0.seen) < 300 && (43...44.5).contains($0.coordinate.lat)
        }
    }

    func alerts(now: Date = Date()) async throws -> [ServiceAlert] { try await Self.alerts(now: now, fetch: fetch) }

    /// Every alert, with the ones that have not begun.
    func allAlerts() async throws -> [ServiceAlert] { try GTFSRealtime.allAlerts(try await fetch(Self.feedAddress("alerts/all"))) }

    /// Needs no station or stop data, because in the background iOS gives the app only moments.
    static func alerts(now: Date = Date(), fetch: Fetch = live) async throws -> [ServiceAlert] {
        try GTFSRealtime.alerts(try await fetch(feedAddress("alerts/all")), now: now)
    }

    func use(_ stops: [Stop]) async { await stopBook.replace(with: stops) }

    private func surfaceTimes() async throws -> (StopNumbers, StopTimes) {
        let (stopNumbers, edition) = await stopBook.current
        return (stopNumbers, try await trips.value("trips \(edition)") { [self] in stopNumbers.read(try GTFSRealtime.surfaceTrips(try await feed("trips/update"))) })
    }

    /// Every bus and streetcar on its way, with the stops ahead of it as pole numbers.
    func surfaceTrips() async throws -> [SurfaceTrip] {
        let times = try await surfaceTimes().1
        guard times.ids != nil else { throw TransitError.stopNumbersUnclear }
        return times.trips
    }

    /// What is coming, for the first ride of a planned trip that can start at any of these stations. Nil for a source that did not answer.
    func liveTimes(near stations: [String]) async -> (trips: [SurfaceTrip]?, trains: [String: [Int]]?) {
        async let surface = surfaceTimes()
        let jobs = network.patterns.flatMap { p in stations.compactMap { p.boardingIndex($0) }.map { (p, $0) } }
        var trains: [String: [Int]] = [:]
        for answer in await ask(jobs) { if let next = answer.next { trains[answer.pattern.platforms[answer.index]] = next } }
        let buses = try? await surface.1
        return (buses?.ids == nil ? nil : buses?.trips, trains.isEmpty && !jobs.isEmpty ? nil : trains)
    }

    /// For a trip that leaves now: what is coming near its start.
    func liveTimes(around start: TripEnd) async -> LiveTimes {
        guard let here = start.coordinate else { return LiveTimes() }
        let live = await liveTimes(near: network.stations.filter { $0.value.distance(to: here) <= JourneyPlanner.reach }.map(\.key))
        return LiveTimes(trips: live.trips ?? [], trains: live.trains ?? [:], silent: live.trips == nil || live.trains == nil)
    }

    /// What the TTC predicts for a trip someone is making. Platforms that did not answer, or whose line stopped changing, are left out.
    func sightings(for ride: RideAlong, now: Date = Date()) async -> (trains: [String: [Int]], vehicles: [SurfaceTrip]?) {
        let wanted = Set(ride.platforms(at: now))
        let jobs = network.patterns.flatMap { p in p.platforms.indices.filter { wanted.contains(p.platforms[$0]) }.map { (p, $0) } }
        var trains: [String: [Int]] = [:]
        if !jobs.isEmpty { for answer in await ask(jobs) { if let next = answer.next { trains[answer.pattern.platforms[answer.index]] = next } } }
        guard ride.needsVehicles(at: now), let (_, times) = try? await surfaceTimes(), times.ids != nil else { return (trains, nil) }
        return (trains, times.trips)
    }

    func arrivals(at stop: Stop, now: Date = Date()) async throws -> [Arrival] {
        let (stopNumbers, all) = try await surfaceTimes()
        guard let ids = all.ids else { throw TransitError.stopNumbersUnclear }
        guard stopNumbers.knows(stop, in: ids), let id = stop.feedID(ids) else { throw TransitError.stopNotCovered }
        return (all.byStop[id] ?? []).filter { $0.time > now.addingTimeInterval(-30) }
    }

    /// Live minutes to the next night buses, by option. One with no time anywhere near is left out.
    func arrivals(of options: [NightOption], now: Date = Date()) async throws -> [NightOption.ID: NightTimes] {
        var byStop: [Stop: [Arrival]] = [:]
        for stop in Set(options.flatMap(\.stops).map(\.stop)) {
            do { byStop[stop] = try await arrivals(at: stop, now: now) } catch TransitError.stopNotCovered { continue }
        }
        var found: [NightOption.ID: NightTimes] = [:]
        for option in options { found[option.id] = option.live(now: now) { byStop[$0] ?? [] } }
        return found
    }

    private func feed(_ path: String) async throws -> Data { try await fetch(Self.feedAddress(path)) }
    private static func feedAddress(_ path: String) -> URL { URL(string: "https://gtfsrt.ttc.ca/\(path)?format=binary")! }

    // MARK: City files

    /// The newest copy of a file which this repo's Timetable workflow publishes. The City only offers a 60 MB zip.
    func cityFile(_ name: String) async throws -> Data {
        try await fetch(URL(string: "https://raw.githubusercontent.com/MechatronicsBeginner/vitrolite/timetable-data/\(name)")!)
    }

    // MARK: Bike Share

    func bikes() async throws -> [BikeStation] {
        struct Info: Decodable { struct D: Decodable { let stations: [S] }; struct S: Decodable { let station_id, name: String; let lat, lon: Double }; let data: D }
        struct Status: Decodable {
            struct D: Decodable { let stations: [S] }
            struct Types: Decodable { let ebike: Int? }
            struct S: Decodable {
                let station_id: String
                let num_bikes_available, num_docks_available: Int
                let num_bikes_available_types: Types?
                let is_installed, is_renting, is_returning: Int
            }
            let data: D
        }
        let base = "https://tor.publicbikesystem.net/ube/gbfs/v1/en/", fetch = fetch
        let info = try JSONDecoder().decode(Info.self, from: try await bikeInfo.value("info") { try await fetch(URL(string: base + "station_information")!) })
        let status = try JSONDecoder().decode(Status.self, from: try await fetch(URL(string: base + "station_status")!))
        let places = Dictionary(info.data.stations.map { ($0.station_id, $0) }, uniquingKeysWith: { a, _ in a })
        return status.data.stations.compactMap { s in
            guard s.is_installed == 1, let place = places[s.station_id] else { return nil }
            let ebikes = s.num_bikes_available_types?.ebike ?? 0, renting = s.is_renting == 1
            return BikeStation(id: s.station_id, name: place.name, coordinate: Coordinate(lat: place.lat, lon: place.lon),
                               bikes: renting ? s.num_bikes_available - ebikes : 0, ebikes: renting ? ebikes : 0,
                               docks: s.is_returning == 1 ? s.num_docks_available : 0)
        }
    }
}
