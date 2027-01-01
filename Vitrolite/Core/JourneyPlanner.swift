import Foundation

/// What the TTC says is coming, for the first ride of a trip that leaves now.
struct LiveTimes: Sendable {
    /// Buses and streetcars, their stops as pole numbers.
    var trips: [SurfaceTrip] = []
    /// Minutes to the next trains by platform. Empty means no trains, and a platform that did not answer is left out.
    var trains: [String: [Int]] = [:]
    /// A source did not answer, so some first rides that could be live are not.
    var silent = false
}

/// Plans trips by subway, LRT, streetcar, bus and on foot from the TTC's timetable.
actor JourneyPlanner {
    struct Option: Hashable, Sendable { let label: String, journey: Journey }
    enum Answer: Sendable {
        /// - Parameter avoided: stations with an elevator out that a step-free trip would have used.
        case found([Option], avoided: [String])
        /// No timetable here covers that time. The first day one does, if that is still to come.
        case notCovered(starts: Date?)
        /// The timetable could not be read.
        case unreadable
    }

    /// Straight distance to look for a first and last stop, in metres, and further only where there is none.
    static let reach = 1000.0, longReach = 2000.0
    private let network: TransitNetwork
    private let load: @Sendable () -> TripTable?
    private var table: TripTable?, board: TripBoard?

    /// - Parameter load: reads the newest timetable. Called for the first plan, because it takes a moment.
    init(network: TransitNetwork, load: @escaping @Sendable () -> TripTable?) { (self.network, self.load) = (network, load) }

    /// Forgets the timetable, so that the next plan reads the newest.
    func reset() { (table, board) = (nil, nil) }

    /// Scheduled departures of one route. Here because this is where the big timetable is kept once read.
    func departures(of route: RouteChoice, from stops: [Stop], after now: Date) -> [StopDepartures]? {
        if table == nil { table = load() }
        return table?.departures(of: route.route, branch: route.branch, from: stops, after: now)
    }

    func plan(from: TripEnd, to: TripEnd, stops: [Stop], at now: Date, stepFree: Bool = false, outages: Set<String> = [], live: LiveTimes? = nil) -> Answer {
        if table == nil { table = load() }
        guard let table else { return .unreadable }
        guard let start = from.coordinate, let end = to.coordinate else { return .found([], avoided: []) }
        guard let days = table.planningDays(at: now) else {
            return .notCovered(starts: table.periods.compactMap { Timetable.date($0.from) }.filter { $0 > now }.min())
        }
        var periods: [TripTable.Period] = []
        let numbered = days.map { day in
            if let have = periods.firstIndex(where: { $0.from == day.period.from && $0.published == day.period.published }) { return (period: have, day: day) }
            periods.append(day.period)
            return (period: periods.count - 1, day: day)
        }
        let board: TripBoard
        if let kept = self.board, kept.periods == periods.map({ FileVersion(from: $0.from, published: $0.published) }) { board = kept } else {
            board = TripBoard(periods, stops: stops, network: network)
            self.board = board
        }
        let search = TripSearch(board, days: numbered, at: now)
        let origins = Self.approaches(from, start, on: board), goals = Self.approaches(to, end, on: board)
        let first = live.map { LiveStart($0.trips, trains: $0.trains, near: Set(origins.map(\.place)), in: search) } ?? .none
        let onFoot = Self.walk(from, to, leaving: now)

        // An elevator outage only matters where a trip would use it, so those stations are ruled out one by one, and named.
        var avoided: Set<String> = []
        while true {
            let usable = stepFree ? board.places.map { $0.stepFree && !avoided.contains($0.station ?? $0.bayOf ?? "") } : nil
            let found = Self.options(search, from: (from, origins), to: (to, goals), usable: usable, stepFree: stepFree, live: first, onFoot: onFoot)
            let used = Set(found.flatMap { $0.journey.rides.flatMap { [$0.from.code, $0.to.code] } }.compactMap { board.number[$0] }.compactMap { board.places[$0].station ?? board.places[$0].bayOf })
            let blocked = stepFree ? used.intersection(outages) : []
            if blocked.isEmpty { return .found(found, avoided: avoided.sorted()) }
            avoided.formUnion(blocked)
        }
    }

    /// The stops and platforms someone can walk to, or already stands at.
    static func approaches(_ end: TripEnd, _ here: Coordinate, on board: TripBoard) -> [TripSearch.Approach] {
        var near = board.near(here, within: reach)
        if near.isEmpty { near = board.near(here, within: longReach) }
        return near.map { number, straight in
            let place = board.places[number]
            if end.kind == .station, place.station == end.name { return TripSearch.Approach(place: number, metres: 0, walk: 0) }
            if end.kind == .stop, end.code == place.code { return TripSearch.Approach(place: number, metres: 0, walk: 0) }
            let doors = Int32((place.station == nil ? 0 : 1) + (end.kind == .station ? 1 : 0))
            return TripSearch.Approach(place: number, metres: Walking.metres(straight), walk: Walking.seconds(straight) + doors * Walking.stationSeconds)
        }
    }

    /// Walking all the way, where that is under about half an hour.
    private static func walk(_ from: TripEnd, _ to: TripEnd, leaving: Date) -> Journey? {
        guard let a = from.coordinate, let b = to.coordinate, a.distance(to: b) <= 1700 else { return nil }
        let straight = a.distance(to: b), seconds = Double(Walking.seconds(straight))
        return Journey(from: from.name, to: to.name, steps: [.walk(.init(from: from.name, to: to.name, metres: Walking.metres(straight), seconds: seconds, path: [a, b]))],
                       leaves: leaving, arrives: leaving + seconds)
    }

    private static func options(_ search: TripSearch, from: (end: TripEnd, near: [TripSearch.Approach]), to: (end: TripEnd, near: [TripSearch.Approach]),
                                usable: [Bool]?, stepFree: Bool, live: LiveStart, onFoot: Journey?) -> [Option] {
        func journeys(dislike: Int32) -> [Journey] {
            search.paths(from: from.near, to: to.near, usable: usable, stepFree: stepFree, live: live, dislike: dislike)
                .compactMap { journey($0, search, from: from, to: to.end, usable: usable, live: live) }
        }
        // By number of rides. Another change has to save two minutes, because no bus is punctual enough for less to mean anything.
        var ways: [Journey] = []
        for way in journeys(dislike: 1) where ways.last.map({ way.arrives < $0.arrives - 120 }) ?? true { ways.append(way) }
        guard let soonest = ways.last else { return onFoot.map { [Option(label: "Walk", journey: $0)] } ?? [] }
        let careful = ways + journeys(dislike: 5)
        // Of trips that get there at about the same time, the one with the least walking.
        let fastest = careful.filter { $0.arrives <= soonest.arrives + 60 && $0.rides.count <= soonest.rides.count }.min { $0.metresWalked < $1.metresWalked } ?? soonest
        var picks = [("Fastest", fastest)]
        if let simple = ways.first(where: { $0.arrives <= fastest.arrives + 45 * 60 && $0.rides.count <= fastest.rides.count }) { picks.append(("Fewest Transfers", simple.rides.count == fastest.rides.count ? fastest : simple)) }
        let easy = careful.filter { $0.arrives <= fastest.arrives + 30 * 60 }.min { ($0.metresWalked, $0.arrives) < ($1.metresWalked, $1.arrives) }
        if let easy, easy.metresWalked <= fastest.metresWalked - 200 { picks.append(("Less Walking", easy)) }
        var options: [Option] = []
        for (label, way) in picks {
            if let same = options.firstIndex(where: { $0.journey.rides == way.rides }) {
                options[same] = Option(label: options[same].label + ", " + label, journey: options[same].journey)
            } else { options.append(Option(label: label, journey: way)) }
        }
        // First when it gets there first. Otherwise last, and only if it is not much slower.
        if let onFoot {
            if onFoot.arrives <= fastest.arrives { options.insert(Option(label: "Walk", journey: onFoot), at: 0) }
            else if onFoot.arrives <= fastest.arrives + 10 * 60 { options.append(Option(label: "Walk", journey: onFoot)) }
        }
        return options
    }

    private static func journey(_ path: TripSearch.Path, _ search: TripSearch, from start: (end: TripEnd, near: [TripSearch.Approach]), to: TripEnd, usable: [Bool]?, live: LiveStart) -> Journey? {
        guard let timed = search.timed(path, origins: start.near, usable: usable, live: live) else { return nil }
        let board = search.board, from = start.end, hops = timed.hops
        func date(_ seconds: Int32) -> Date { search.base + Double(seconds) }
        func place(_ hop: TripSearch.Hop, _ index: Int) -> TripBoard.Place { board.places[board.lines[hop.line].stops[index]] }
        var steps: [Journey.Step] = []
        func walk(_ a: (name: String, at: Coordinate?), _ b: (name: String, at: Coordinate?), _ metres: Double, _ seconds: Int32) {
            guard seconds > 0 else { return }
            steps.append(.walk(.init(from: a.name, to: b.name, metres: metres, seconds: Double(seconds), path: [a.at, b.at].compactMap { $0 })))
        }
        for (k, hop) in hops.enumerated() {
            let here = place(hop, hop.board), line = board.lines[hop.line], vehicle = timed.rides[k]
            if k == 0 { walk((from.name, from.coordinate), (here.name, here.coordinate), timed.from.metres, timed.from.walk) } else {
                let before = place(hops[k - 1], hops[k - 1].leave), link = search.link(hops[k - 1], hop)
                walk((before.name, before.coordinate), (here.name, here.coordinate), link.metres, link.walk)
            }
            let calls = (hop.board...hop.leave).compactMap { i -> Journey.Ride.Call? in
                guard let time = search.time(vehicle, hop.line, i, live) else { return nil }
                let stop = place(hop, i)
                return .init(name: stop.name, code: stop.code, coordinate: stop.coordinate, time: date(time))
            }
            steps.append(.ride(.init(route: line.route, sign: line.sign, line: line.rail, calls: calls, source: vehicle.live == nil ? .scheduled : .live,
                                     branchUnclear: vehicle.live.map { live.vehicles[$0].sure < hop.leave } ?? false)))
        }
        let end = place(hops.last!, hops.last!.leave)
        walk((end.name, end.coordinate), (to.name, to.coordinate), path.to.metres, path.to.walk)
        return Journey(from: from.name, to: to.name, steps: steps, leaves: date(timed.leaves), arrives: date(timed.arrives))
    }
}

extension TripTable {
    /// The service days to plan with, or nil if the timetable does not cover that time. Before 5 a.m. most of what runs belongs
    /// to the day before, so that day has to be here too, or the morning's first bus would look like the next one.
    func planningDays(at now: Date) -> [Day]? {
        let days = days(at: now), today = Timetable.serviceDay(0, from: now).start
        guard days.contains(where: { $0.start == today }) else { return nil }
        if now.timeIntervalSince(today) < 5 * 3600, !days.contains(where: { $0.start < today }) { return nil }
        return days
    }
}
