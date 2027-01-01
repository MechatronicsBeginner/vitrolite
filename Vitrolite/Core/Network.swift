import Foundation

struct Coordinate: Hashable, Codable, Sendable {
    var lat: Double
    var lon: Double

    /// Straight-line distance in metres. Accurate enough at city scale.
    func distance(to other: Coordinate) -> Double {
        let squash = cos(lat * .pi / 180)
        return hypot(other.lat - lat, (other.lon - lon) * squash) * 111_195
    }
}

enum TransitLine: String, CaseIterable, Identifiable, Codable, Sendable {
    case one = "1", two = "2", four = "4", five = "5", six = "6"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .one: "Yonge-University"
        case .two: "Bloor-Danforth"
        case .four: "Sheppard"
        case .five: "Eglinton"
        case .six: "Finch West"
        }
    }

    /// Typical minutes between trains. Used only to estimate waits.
    var headway: Double {
        switch self {
        case .one: 4
        case .two: 4.5
        case .four: 5.5
        case .five: 6
        case .six: 8
        }
    }
}

/// One line in one direction: its stations in order, and the running time to each.
struct Pattern: Identifiable, Hashable, Sendable {
    let id: String
    let line: TransitLine
    let platforms: [String]
    let stations: [String]
    let minutes: [Double]

    var terminus: String { stations.last ?? "" }
    var length: Double { minutes.last ?? 0 }
    /// Index of a station where you can board, which excludes the last stop.
    func boardingIndex(_ station: String) -> Int? {
        stations.firstIndex(of: station).flatMap { $0 < stations.count - 1 ? $0 : nil }
    }
}

struct StreetcarRoute: Identifiable, Sendable {
    let id: String
    let name: String
    let path: [Coordinate]
}

enum StepFree: Sendable {
    case yes, no

    var label: String {
        switch self {
        case .yes: "Step-free station"
        case .no: "Not step-free yet"
        }
    }
}

struct TransitNetwork: Sendable {
    let stations: [String: Coordinate]
    let patterns: [Pattern]
    let streetcars: [StreetcarRoute]
    let stationNames: [String]
    private let byID: [String: Pattern]
    private let byPlatform: [String: String]

    /// The only three stations without the accessible symbol on the TTC's "Subway, Light Rail and Streetcar Map"
    /// (10 December 2026), checked 1 January 2027. The TTC's Easier Access schedule has King and Islington
    /// finishing in 2027 and Old Mill in 2028. Never used to start, end or change on a step-free trip.
    private static let access: [String: StepFree] = [
        "Old Mill": .no, "Islington": .no, "King": .no,
    ]

    init(json: Data) throws {
        struct File: Decodable {
            struct P: Decodable { let line: TransitLine; let stops: [String]; let names: [String]; let t: [Double] }
            struct S: Decodable { let name: String; let path: [[Double]] }
            let stations: [String: [Double]]
            let patterns: [String: P]
            let streetcars: [String: S]
        }
        let file = try JSONDecoder().decode(File.self, from: json)
        stations = file.stations.compactMapValues { $0.count == 2 ? Coordinate(lat: $0[0], lon: $0[1]) : nil }
        patterns = file.patterns
            .map { Pattern(id: $0.key, line: $0.value.line, platforms: $0.value.stops, stations: $0.value.names, minutes: $0.value.t) }
            .sorted { $0.id < $1.id }
        streetcars = file.streetcars
            .map { StreetcarRoute(id: $0.key, name: $0.value.name, path: $0.value.path.map { Coordinate(lat: $0[0], lon: $0[1]) }) }
            .sorted { $0.id < $1.id }
        stationNames = stations.keys.sorted()
        byID = Dictionary(uniqueKeysWithValues: patterns.map { ($0.id, $0) })
        byPlatform = Dictionary(patterns.flatMap { zip($0.platforms, $0.stations) }, uniquingKeysWith: { a, _ in a })
    }

    /// Two stations were renamed, and plenty of people still use the old names.
    static let formerNames = ["Cedarvale": "Eglinton West", "TMU": "Dundas"]

    func search(_ text: String) -> [String] {
        let wanted = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !wanted.isEmpty else { return stationNames }
        return stationNames.filter { $0.lowercased().contains(wanted) || (Self.formerNames[$0]?.lowercased().contains(wanted) ?? false) }
    }

    func pattern(_ id: String) -> Pattern? { byID[id] }
    func station(platform id: String) -> String? { byPlatform[id] }
    func patterns(on line: TransitLine) -> [Pattern] { patterns.filter { $0.line == line } }
    func lines(at station: String) -> [TransitLine] {
        TransitLine.allCases.filter { line in patterns.contains { $0.line == line && $0.stations.contains(station) } }
    }
    func stepFree(_ station: String) -> StepFree { Self.access[station] ?? .yes }
    /// Minutes to walk between lines at an interchange. Spadina has a long tunnel.
    func transferWalk(at station: String) -> Double { station == "Spadina" ? 6 : 3 }

    /// Where a train is, given minutes of running time from the start of the line.
    func place(_ pattern: Pattern, at position: Double) -> (coordinate: Coordinate, heading: Double, next: Int) {
        let t = pattern.minutes
        let next = min(max(1, t.firstIndex { $0 >= position } ?? t.count - 1), t.count - 1)
        let a = stations[pattern.stations[next - 1]]!, b = stations[pattern.stations[next]]!
        let f = min(1, max(0, (position - t[next - 1]) / (t[next] - t[next - 1])))
        let heading = atan2((b.lon - a.lon) * cos(a.lat * .pi / 180), b.lat - a.lat)
        return (Coordinate(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f), heading, next)
    }
}

/// A bus or streetcar stop.
struct Stop: Identifiable, Hashable, Codable, Sendable {
    /// The number on the pole. It stayed the same when the TTC changed its stop IDs, so it is what the app remembers a stop by.
    let code: String
    let name: String
    let coordinate: Coordinate
    /// The TTC's ID before 3 January 2027. Nil for stops the app did not know then.
    var oldID: String?
    /// The TTC's ID since then, where it is not simply the pole number.
    var newID: String?

    var id: String { code }
    /// What the live feed calls this stop.
    func feedID(_ ids: StopIDs) -> String? { ids == .old ? oldID : newID ?? code }

    /// Saved stops as the current list has them, matched by pole number. One that is no longer listed is kept as it was.
    static func refresh(_ saved: [Stop], from stops: [Stop]) -> [Stop] {
        let listed = Dictionary(stops.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        return saved.map { listed[$0.code] ?? $0 }
    }

    /// The bundled file stores each stop as [old ID or "", code, name, latitude, longitude], then the new ID if it is not the code.
    static func load(json: Data) throws -> [Stop] {
        struct Row: Decodable {
            let stop: Stop
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                let old = try c.decode(String.self)
                stop = Stop(code: try c.decode(String.self), name: try c.decode(String.self),
                            coordinate: Coordinate(lat: try c.decode(Double.self), lon: try c.decode(Double.self)),
                            oldID: old.isEmpty ? nil : old, newID: c.isAtEnd ? nil : try c.decode(String.self))
            }
        }
        return try JSONDecoder().decode([Row].self, from: json).map(\.stop)
    }

    /// Matches every word in the stop's name, or the number on the pole.
    static func search(_ text: String, in stops: [Stop], limit: Int = 30) -> [Stop] {
        let words = text.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        var hits: [Stop] = []
        for stop in stops {
            if words.count == 1, stop.code == words[0] { return [stop] }
            if hits.count < limit {
                let name = stop.name.lowercased()
                if words.allSatisfy({ name.contains($0) }) { hits.append(stop) }
            }
        }
        return hits
    }
}
