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
    case server(String, Int), refused, noAnswer
    var errorDescription: String? {
        switch self {
        case .server(let host, let code): "\(host) answered with error \(code)."
        case .refused: "The TTC is refusing requests for the moment."
        case .noAnswer: "The TTC subway feed is not answering."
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

/// Everything the app asks the TTC and Bike Share Toronto for.
final class TransitClient: Sendable {
    typealias Fetch = @Sendable (URL) async throws -> Data

    private let network: TransitNetwork
    private let fetch: Fetch
    private let platforms = ShortCache<[Int]>(life: 25)
    private let trips = ShortCache<[String: [Arrival]]>(life: 25)
    private let bikeInfo = ShortCache<Data>(life: 3600)
    private let cooldown: Cooldown

    init(network: TransitNetwork, cooldown: TimeInterval = 15, fetch: @escaping Fetch = TransitClient.live) {
        self.cooldown = Cooldown(length: cooldown)
        self.network = network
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

    /// Minutes to the next trains at one platform.
    private func next(platform: String, line: TransitLine) async throws -> [Int] {
        struct Entry: Decodable { let line: String?; let nextTrains: String? }
        return try await platforms.value(platform) { [self] in
            let data = try await politely(URL(string: "https://ntas.ttc.ca/api/ntas/get-next-train-time/\(platform)")!)
            let list = try JSONDecoder().decode([Entry].self, from: data)
            return list.first { $0.line == line.rawValue }?.nextTrains.map(TrainEstimator.parse) ?? []
        }
    }

    /// One more try after a refusal, once the pause is over.
    private func politely(_ url: URL) async throws -> Data {
        for _ in 0..<2 {
            try await cooldown.wait()
            do { return try await fetch(url) } catch TransitError.server(_, let code) where code == 403 || code == 429 { await cooldown.refused() }
        }
        throw TransitError.refused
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

    /// Seconds between train updates. The TTC refuses a phone that asks too often (docs/FEEDS.md).
    static let trainInterval = 30.0

    /// Estimated train positions, by pattern ID, for the directions asked about.
    func trainPositions(on patterns: [Pattern]) async throws -> [String: [Double]] {
        let jobs = patterns.flatMap { p in TrainEstimator.sample(count: p.stations.count).map { (p, $0) } }
        let answers = await ask(jobs)
        // With most platforms silent, trains would vanish from the map as if they were not running.
        let failures = answers.compactMap(\.failure)
        guard failures.count * 2 <= answers.count else { throw failures.first { $0 is TransitError } ?? TransitError.noAnswer }
        return Dictionary(grouping: answers, by: \.pattern.id).mapValues { group in
            TrainEstimator.locate(minutes: group[0].pattern.minutes, readings: group.compactMap { a in a.next.map { (a.index, $0) } })
        }
    }

    private struct Answer: Sendable { let pattern: Pattern, index: Int, next: [Int]?, failure: (any Error)? }

    /// Asks many platforms, eight at a time.
    private func ask(_ jobs: [(Pattern, Int)]) async -> [Answer] {
        await withTaskGroup(of: Answer.self) { group in
            var waiting = jobs.makeIterator(), done: [Answer] = []
            func add(_ job: (Pattern, Int)) {
                let (pattern, index) = job
                group.addTask {
                    do {
                        let next = try await self.next(platform: pattern.platforms[index], line: pattern.line)
                        return Answer(pattern: pattern, index: index, next: next, failure: nil)
                    } catch { return Answer(pattern: pattern, index: index, next: nil, failure: error) }
                }
            }
            for _ in 0..<8 { if let job = waiting.next() { add(job) } }
            while let answer = await group.next() {
                done.append(answer)
                if let job = waiting.next() { add(job) }
            }
            return done
        }
    }

    // MARK: Streetcars, buses, alerts

    func vehicles(now: Date = Date()) async throws -> [Vehicle] {
        try GTFSRealtime.vehicles(try await feed("vehicles/position")).filter {
            now.timeIntervalSince($0.seen) < 300 && (43...44.5).contains($0.coordinate.lat)
        }
    }

    func alerts(now: Date = Date()) async throws -> [ServiceAlert] { try GTFSRealtime.alerts(try await feed("alerts/all"), now: now) }

    func arrivals(at stop: Stop, now: Date = Date()) async throws -> [Arrival] {
        let all = try await trips.value("trips") { [self] in try GTFSRealtime.arrivals(try await feed("trips/update")) }
        return (all[stop.id] ?? []).filter { $0.time > now.addingTimeInterval(-30) }
    }

    private func feed(_ path: String) async throws -> Data { try await fetch(URL(string: "https://gtfsrt.ttc.ca/\(path)?format=binary")!) }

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
