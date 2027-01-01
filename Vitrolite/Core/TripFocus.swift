import Foundation

/// What the map shows while it is focused on one planned trip: its marked places, its own stops, and the few vehicles that matter.
struct TripFocus: Hashable, Sendable {
    /// A place to mark on the map.
    struct Point: Hashable, Sendable {
        enum Kind: Hashable, Sendable { case start, board, change, leave, end }
        let kind: Kind
        let name: String
        let coordinate: Coordinate
        /// Set where the point is a subway or LRT station.
        var station: String?
        var label: String { kind == .change ? "Change at \(name)" : name }
    }
    /// A ride close enough in time to be worth watching.
    struct Watch: Hashable, Sendable {
        let ride: Journey.Ride
        /// Its time to get on has come, so the rider may be on a vehicle that already left that stop.
        let started: Bool
    }
    enum Moment: Hashable, Sendable { case early, watching, over }

    /// Vehicles shown on their way to each stop where the rider gets on.
    static let count = 3
    /// Seconds. A vehicle on the road now has nothing to do with a ride tomorrow, and a late rider still needs theirs.
    static let before = 3600.0, after = 1800.0
    /// Getting off and on within this many metres is one place on the map.
    static let samePlace = 150.0

    let trip: Journey
    let points: [Point]
    /// Pole numbers and platform IDs of every stop on the way.
    let codes: Set<String>
    /// Subway and LRT stations on the way.
    let stations: Set<String>

    init(_ trip: Journey) {
        self.trip = trip
        points = Self.points(of: trip)
        codes = Set(trip.rides.flatMap { $0.calls.map(\.code) })
        stations = Set(trip.rides.filter { $0.line != nil }.flatMap { $0.calls.map(\.name) })
    }

    private static func points(of trip: Journey) -> [Point] {
        guard let first = trip.places.first, let last = trip.places.last else { return [] }
        func station(_ call: Journey.Ride.Call, _ ride: Journey.Ride) -> String? { ride.line == nil ? nil : call.name }
        var found: [Point] = []
        let rides = trip.rides
        for (i, ride) in rides.enumerated() {
            if let place = ride.from.coordinate {
                let name = station(ride.from, ride)
                if i > 0, let end = rides[i - 1].to.coordinate, end.distance(to: place) <= samePlace {
                    // A bus bay's name includes its station, whose own name is shorter.
                    let near = name ?? station(rides[i - 1].to, rides[i - 1])
                    found.append(Point(kind: .change, name: near ?? ride.from.name, coordinate: place, station: near))
                } else {
                    if i > 0, let end = rides[i - 1].to.coordinate {
                        found.append(Point(kind: .leave, name: rides[i - 1].to.name, coordinate: end, station: station(rides[i - 1].to, rides[i - 1])))
                    }
                    found.append(Point(kind: .board, name: ride.from.name, coordinate: place, station: name))
                }
            }
        }
        if let ride = rides.last, let end = ride.to.coordinate { found.append(Point(kind: .leave, name: ride.to.name, coordinate: end, station: station(ride.to, ride))) }
        // A trip that starts or ends at a stop has one pin there, not two.
        var start = Point(kind: .start, name: trip.from, coordinate: first), end = Point(kind: .end, name: trip.to, coordinate: last)
        if let board = found.first, board.kind == .board, board.coordinate.distance(to: first) < 30 { start.station = board.station; found.removeFirst() }
        if let leave = found.last, leave.kind == .leave, leave.coordinate.distance(to: last) < 30 { end.station = leave.station; found.removeLast() }
        return [start] + found + [end]
    }

    // MARK: Vehicles

    func watched(at now: Date) -> [Watch] {
        trip.rides.filter { now >= $0.from.time - Self.before && now <= $0.to.time + Self.after }.map { Watch(ride: $0, started: now >= $0.from.time - 60) }
    }

    /// Nil for a trip that is only a walk.
    func moment(at now: Date) -> Moment? {
        guard let last = trip.rides.last else { return nil }
        return !watched(at: now).isEmpty ? .watching : now > last.to.time ? .over : .early
    }

    /// The next few trains to the station where each ride starts and, once it has started, those on the way to where it ends.
    static func trains(for watched: [Watch], among trains: [Train], in network: TransitNetwork, clock: Date) -> [Train] {
        var found: Set<Train> = []
        for watch in watched {
            for pattern in network.patterns where pattern.line == watch.ride.line {
                guard let from = pattern.stations.firstIndex(of: watch.ride.from.name), let to = pattern.stations.firstIndex(of: watch.ride.to.name), from < to else { continue }
                let placed = trains.filter { $0.pattern == pattern.id }.map { (train: $0, at: $0.position(at: clock)) }
                let coming = placed.filter { $0.at <= pattern.minutes[from] }.sorted { $0.at > $1.at }.prefix(count)
                let riding = watch.started ? placed.filter { $0.at > pattern.minutes[from] && $0.at <= pattern.minutes[to] } : []
                found.formUnion((Array(coming) + riding).map(\.train))
            }
        }
        return trains.filter(found.contains)
    }

    /// The same for buses and streetcars, as vehicle numbers. The TTC's predictions say which ones stop where the rider gets on
    /// and then go the right way, which a route number and a position do not.
    static func vehicles(for watched: [Watch], among trips: [SurfaceTrip], clock: Date) -> Set<String> {
        var found: Set<String> = []
        for watch in watched where watch.ride.line == nil {
            var coming: [(time: Date, vehicle: String)] = []
            for trip in trips where trip.route == watch.ride.route && !trip.vehicle.isEmpty {
                guard let next = RideAlong.calls(of: trip, on: watch.ride)?.first(where: { $0.time > clock - 60 }) else { continue }
                if next.stop == 0 { coming.append((next.time, trip.vehicle)) } else if watch.started { found.insert(trip.vehicle) }
            }
            found.formUnion(coming.sorted { $0.time < $1.time }.prefix(count).map(\.vehicle))
        }
        return found
    }
}
