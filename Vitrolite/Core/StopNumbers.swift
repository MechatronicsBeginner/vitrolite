import Foundation

/// The TTC gave every bus and streetcar stop a new ID in the timetable that starts on 3 January 2027, and thousands of the
/// new IDs used to belong to another stop. Nothing in the live feed says which set it uses.
enum StopIDs: Sendable { case old, new }

/// One bus or streetcar on its way: the stops ahead of it, in order.
struct SurfaceTrip: Sendable {
    var route: String, vehicle: String
    var calls: [(stop: String, time: Date)]
}

/// Works out which IDs the arrivals feed is using from the feed itself. Stops in a row on a route are close together, but
/// read with the wrong set they are scattered across the city.
struct StopNumbers: Sendable {
    /// Metres. Only longer on a few express routes, whose other stops settle it.
    private static let longestHop = 1500.0
    private let old: [String: Coordinate], new: [String: Coordinate]

    init(_ stops: [Stop]) {
        func places(_ ids: StopIDs) -> [String: Coordinate] {
            Dictionary(stops.compactMap { stop in stop.feedID(ids).map { ($0, stop.coordinate) } }, uniquingKeysWith: { a, _ in a })
        }
        old = places(.old)
        new = places(.new)
    }

    /// The set that makes sense of these stops, or nil if both do, or neither.
    func ids(for stops: [String]) -> StopIDs? {
        func near(_ places: [String: Coordinate], _ a: String, _ b: String) -> Bool {
            guard let a = places[a], let b = places[b] else { return false }
            return a.distance(to: b) < Self.longestHop
        }
        var balance = 0
        for (a, b) in zip(stops, stops.dropFirst()) { balance += (near(new, a, b) ? 1 : 0) - (near(old, a, b) ? 1 : 0) }
        return balance == 0 ? nil : balance > 0 ? .new : .old
    }

    /// The arrivals at each stop. Without near agreement between the trips, `ids` is nil and there are no times.
    func read(_ trips: [SurfaceTrip]) -> StopTimes {
        let votes = trips.map { ids(for: $0.calls.map(\.stop)) }
        let forNew = votes.filter { $0 == .new }.count, forOld = votes.filter { $0 == .old }.count
        let most = max(forNew, forOld), fewest = min(forNew, forOld)
        guard most >= 5, fewest * 20 <= most else { return StopTimes(ids: nil, byStop: [:]) }
        let used: StopIDs = forNew > forOld ? .new : .old
        var byStop: [String: [Arrival]] = [:]
        // A trip that disagrees is left out. So is one that cannot tell, while any trip disagrees.
        for (trip, vote) in zip(trips, votes) where vote == used || (vote == nil && fewest == 0) {
            for call in trip.calls { byStop[call.stop, default: []].append(Arrival(route: trip.route, time: call.time, vehicle: trip.vehicle)) }
        }
        return StopTimes(ids: used, byStop: byStop.mapValues { $0.sorted { $0.time < $1.time } })
    }

    func knows(_ stop: Stop, in ids: StopIDs) -> Bool {
        stop.feedID(ids).map { (ids == .old ? old : new)[$0] != nil } ?? false
    }
}

struct StopTimes: Sendable {
    let ids: StopIDs?
    /// By the feed's own stop ID.
    let byStop: [String: [Arrival]]
}
