import Foundation

/// Whether the subway is running, from what the live source and the timetable each say. A live source that fails is never
/// reported as a closed subway: `failed` only adds what the timetable says.
enum SubwayState: Equatable, Sendable {
    case running
    /// The live source answered that there are no trains, and the timetable agrees.
    case closed(until: Date)
    /// The live source answered that there are no trains, and the timetable does not cover today.
    case noTrains
    /// The live source answered that there are no trains, but the timetable has some now.
    case missing
    /// Nothing live answered. By the timetable alone, closed until then.
    case failed(closedUntil: Date?)

    /// - Parameter live: minutes to the next trains by platform, nil where there was no answer.
    init(live: some Collection<[Int]?>, hours: Timetable.Hours?) {
        let answers = live.compactMap { $0 }, trains = answers.compactMap(\.first)
        switch hours {
        case .closed(let opening)? where answers.isEmpty: self = .failed(closedUntil: opening)
        case _ where answers.isEmpty: self = .failed(closedUntil: nil)
        // The morning's first train, hours away, does not make the subway open.
        case .closed(let opening)? where trains.allSatisfy({ $0 >= 30 }): self = .closed(until: opening)
        case _ where !trains.isEmpty: self = .running
        case nil: self = .noTrains
        case _: self = .missing
        }
    }

    var opening: Date? {
        switch self {
        case .closed(let opening): opening
        case .failed(let opening): opening
        default: nil
        }
    }
    var offersNightBuses: Bool { self == .noTrains || opening != nil }
}

/// A night bus or streetcar in one direction, and where to catch it nearby.
struct NightOption: Identifiable, Hashable, Sendable {
    struct Place: Hashable, Sendable { let stop: Stop, metres: Double }
    let route: String
    /// "Eastbound". Night buses often turn back early, so the last stop would mislead.
    let direction: String
    /// Nearest first. The nearest is not always in use: a route can be on diversion or replaced by buses.
    let stops: [Place]
    var id: String { route + direction }

    /// The next times at the nearest stop this route is using. Nil when no stop here has any.
    func live(now: Date, arrivals: (Stop) -> [Arrival]) -> NightTimes? {
        for place in stops {
            let minutes = arrivals(place.stop).filter { $0.route == route }.prefix(3).map { $0.minutes(from: now) }
            if !minutes.isEmpty { return NightTimes(place: place, minutes: minutes) }
        }
        return nil
    }
}

struct NightTimes: Hashable, Sendable {
    let place: NightOption.Place
    let minutes: [Int]
}

/// The TTC's Blue Night routes, 300 to 396, which run when the subway does not. Made by Tools/night.py.
struct NightNetwork: Sendable {
    private struct Row: Decodable {
        let route: String, direction: String, poles: [String]
        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            (route, direction, poles) = (try c.decode(String.self), try c.decode(String.self), try c.decode([String].self))
        }
    }
    private let rows: [(route: String, direction: String, stops: [Stop])]
    /// Route numbers in order.
    let routes: [String]

    init(json: Data, stops: [Stop]) throws {
        let byPole = Dictionary(stops.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        rows = try JSONDecoder().decode([Row].self, from: json).map { ($0.route, $0.direction, $0.poles.compactMap { byPole[$0] }) }
        routes = Set(rows.map(\.route)).sorted()
    }

    static let reach = 600.0, longReach = 1500.0

    /// Every night route with a stop nearby, nearest first, and both directions of a route together. Looks further only
    /// where there is nothing close, as at Warden.
    func options(near here: Coordinate) -> [NightOption] {
        let close = options(near: here, within: Self.reach)
        return close.isEmpty ? options(near: here, within: Self.longReach) : close
    }

    private func options(near here: Coordinate, within reach: Double) -> [NightOption] {
        let found = rows.compactMap { row -> NightOption? in
            let places = row.stops.map { NightOption.Place(stop: $0, metres: $0.coordinate.distance(to: here)) }
                .filter { $0.metres <= reach }.sorted { ($0.metres, $0.stop.code) < ($1.metres, $1.stop.code) }
            return places.isEmpty ? nil : NightOption(route: row.route, direction: row.direction, stops: places)
        }
        let nearest = Dictionary(found.map { ($0.route, $0.stops[0].metres) }, uniquingKeysWith: min)
        return found.sorted { (nearest[$0.route]!, $0.route, $0.direction) < (nearest[$1.route]!, $1.route, $1.direction) }
    }
}
