import Foundation

/// Finds the quickest way for each number of rides, with the RAPTOR method (Delling, Pajor and Werneck, 2012): round 1 finds
/// every stop reached with one ride, round 2 with two, and so on. Times are seconds from `base`.
struct TripSearch: Sendable {
    /// Part of a line whose trips never pass each other, in order. So the first one to catch is always the first to arrive.
    private struct Group { var starts: [Int32] = [], runs: [Int32] = [] }
    /// A walk from the start to a first stop, or from a last stop to the goal.
    struct Approach: Sendable { let place: Int, metres: Double, walk: Int32 }
    struct Hop: Hashable, Sendable { let line: Int, board: Int, leave: Int }

    static let mostRides = 5
    /// How far ahead to look, in seconds. Long enough to wait out the night where no night bus runs.
    static let span: Int32 = 6 * 3600

    let board: TripBoard
    let base: Date
    private(set) var start: Int32
    private let groups: [[Group]]

    /// - Parameters:
    ///   - days: service days with the number of their period in the board.
    ///   - avoiding: routes to leave out. Without trips, a line is never ridden, and no live vehicle is matched to it.
    init(_ board: TripBoard, days: [(period: Int, day: TripTable.Day)], at now: Date, avoiding: Set<String> = []) {
        self.board = board
        let base = days.map(\.day.start).min() ?? now, start = Int32(now.timeIntervalSince(base))
        (self.base, self.start) = (base, start)
        let offsets = days.map { (period: $0.period, services: $0.day.services, seconds: Int32($0.day.start.timeIntervalSince(base))) }
        groups = board.lines.map { line in
            guard !avoiding.contains(line.route) else { return [] }
            let longest = line.runs.reduce(0) { max($0, $1.last!) }
            var trips: [(start: Int32, run: Int32)] = []
            for day in offsets where day.period == line.period {
                for (service, list) in line.trips where day.services.contains(service) {
                    for trip in list {
                        let begins = trip.start + day.seconds
                        if begins > start + Self.span { break }
                        if begins + longest >= start { trips.append((begins, trip.run)) }
                    }
                }
            }
            trips.sort { $0 < $1 }
            var made: [Group] = []
            for trip in trips {
                let fits = made.indices.first { g in
                    let last = made[g].runs.last!, gap = trip.start - made[g].starts.last!
                    return last == trip.run || zip(line.runs[Int(last)], line.runs[Int(trip.run)]).allSatisfy { $0 <= $1 + gap }
                }
                if fits == nil { made.append(Group()) }
                let g = fits ?? made.count - 1
                made[g].starts.append(trip.start)
                made[g].runs.append(trip.run)
            }
            return made
        }
    }

    /// The same search for someone who leaves later. Trips are only loaded for `span` after the first start.
    func leaving(at start: Int32) -> TripSearch {
        var later = self
        later.start = max(start, self.start)
        return later
    }

    func runs(_ line: Int) -> Bool { !groups[line].isEmpty }

    // MARK: Vehicles

    /// One scheduled trip, or one the TTC is tracking now.
    struct Vehicle: Hashable, Sendable {
        let start: Int32, run: Int32
        /// Position in `LiveStart.vehicles`.
        var live: Int?
    }

    func time(_ vehicle: Vehicle, _ line: Int, _ index: Int, _ live: LiveStart) -> Int32? {
        if let k = vehicle.live { return live.vehicles[k].times[index] }
        return vehicle.start + board.lines[line].runs[Int(vehicle.run)][index]
    }

    /// Every vehicle that can be caught at one stop of a line. Only a first ride uses live times.
    func vehicles(_ line: Int, at index: Int, first live: LiveStart?) -> [Vehicle] {
        let after = live?.hides(line, index) ?? .min
        var found = groups[line].flatMap { zip($0.starts, $0.runs).map { Vehicle(start: $0, run: $1) } }
            .filter { $0.start + board.lines[line].runs[Int($0.run)][index] > after }
        for (k, vehicle) in (live?.vehicles ?? []).enumerated() where vehicle.line == line && vehicle.times[index] != nil {
            found.append(Vehicle(start: 0, run: 0, live: k))
        }
        return found
    }

    // MARK: Search

    private struct Ride { var line: Int32 = -1, board: Int32 = 0, leave: Int32 = 0 }

    struct Path: Sendable { let hops: [Hop], from: Approach, to: Approach, arrives: Int32 }

    /// The quickest path with one ride, then with two if that is quicker, and so on.
    /// - Parameters:
    ///   - usable: places where you may get on or off. Riding through is always fine.
    ///   - dislike: counts each second of walking this many times over, to find a way with less of it.
    func paths(from origins: [Approach], to goals: [Approach], usable: [Bool]? = nil, stepFree: Bool = false, live: LiveStart = .none, dislike: Int32 = 1) -> [Path] {
        let never = Int32.max, count = board.places.count, lines = board.lines
        func allowed(_ place: Int) -> Bool { usable?[place] ?? true }
        var ready = [Int32](repeating: never, count: count), first: [Int: Approach] = [:]
        var reached = ready, onward = ready, goal: [Int: Approach] = [:]
        var marked: [Int] = []
        for origin in origins where allowed(origin.place) {
            let time = start + origin.walk * dislike
            if time < ready[origin.place] {
                if ready[origin.place] == never { marked.append(origin.place) }
                ready[origin.place] = time
                first[origin.place] = origin
            }
        }
        for end in goals where allowed(end.place) && end.walk * dislike < onward[end.place] {
            onward[end.place] = end.walk * dislike
            goal[end.place] = end
        }
        // By round: how each place was reached by riding, and from where by walking.
        var rides: [[Ride]] = [[]], walks: [[Int32]] = [[]], found: [Path] = [], best = never

        for round in 1...Self.mostRides {
            var ride = [Ride](repeating: Ride(), count: count), touched: [Int] = [], end: Int?
            func arrive(_ place: Int, _ time: Int32, _ by: Ride) {
                guard time < reached[place], time < best, allowed(place) else { return }
                reached[place] = time
                if ride[place].line < 0 { touched.append(place) }
                ride[place] = by
                if onward[place] < never, time + onward[place] < best {
                    best = time + onward[place]
                    end = place
                }
            }
            if round == 1 {
                for vehicle in live.vehicles where !stepFree || lines[vehicle.line].stepFree {
                    let line = lines[vehicle.line]
                    var on: Int?
                    for (i, place) in line.stops.enumerated() {
                        guard let time = vehicle.times[i] else { continue }
                        if let on, line.canLeave[i] { arrive(place, time, Ride(line: Int32(vehicle.line), board: Int32(on), leave: Int32(i))) }
                        if on == nil, line.canBoard[i], ready[place] <= time { on = i }
                    }
                }
            }
            // Each line once, from the first stop along it that something new reached.
            var begin: [Int: Int] = [:]
            for place in marked { for visit in board.visits[place] { begin[visit.line] = min(begin[visit.line] ?? .max, visit.index) } }
            for (number, from) in begin where !groups[number].isEmpty && (!stepFree || lines[number].stepFree) {
                let line = lines[number], hidden = round == 1 ? live.hidden[number] : nil
                line.runs.withUnsafeBufferPointer { runs in
                    for group in groups[number] {
                        var trip = group.starts.count, on = -1, last: Int32 = 0
                        for i in from..<line.stops.count {
                            let place = line.stops[i]
                            if on >= 0 {
                                last = group.starts[trip] + runs[Int(group.runs[trip])][i]
                                if line.canLeave[i] { arrive(place, last, Ride(line: Int32(number), board: Int32(on), leave: Int32(i))) }
                            }
                            guard line.canBoard[i], ready[place] < never else { continue }
                            let after = max(ready[place], hidden?[i].map { $0 + 1 } ?? .min)
                            guard on < 0 || after <= last else { continue }
                            // The first trip that leaves here at `after` or later.
                            var low = 0, high = trip
                            while low < high {
                                let middle = (low + high) / 2
                                if group.starts[middle] + runs[Int(group.runs[middle])][i] >= after { high = middle } else { low = middle + 1 }
                            }
                            if low < trip { trip = low; on = i }
                        }
                    }
                }
            }
            var walk = [Int32](repeating: -1, count: count)
            marked = []
            for place in touched {
                for link in board.links[place] where allowed(link.to) {
                    let time = reached[place] + link.gap + link.walk * (dislike - 1)
                    guard time < ready[link.to] else { continue }
                    ready[link.to] = time
                    if walk[link.to] < 0 { marked.append(link.to) }
                    walk[link.to] = Int32(place)
                }
            }
            rides.append(ride)
            walks.append(walk)

            if let end, let to = goal[end] {
                var hops: [Hop] = [], place = end, k = round
                while true {
                    let ride = rides[k][place], from = lines[Int(ride.line)].stops[Int(ride.board)]
                    hops.append(Hop(line: Int(ride.line), board: Int(ride.board), leave: Int(ride.leave)))
                    // The latest round before this one that got here sooner than the ones before it.
                    guard let back = (1..<k).last(where: { walks[$0][from] >= 0 }) else {
                        found.append(Path(hops: hops.reversed(), from: first[from]!, to: to, arrives: best))
                        break
                    }
                    (k, place) = (back, Int(walks[back][from]))
                }
            }
            if marked.isEmpty { break }
        }
        return found
    }

    // MARK: Times

    /// A path with its vehicles and times.
    struct Timed: Sendable { let hops: [Hop], rides: [Vehicle], from: Approach, leaves: Int32, arrives: Int32 }

    /// The vehicles to catch on a path: gets there as early as the path allows, walks no further than those vehicles need,
    /// and leaves as late as it can. Nil if live times rule it out.
    /// - Parameter origins: every way to start, because a stop nearer by may be on the same route.
    func timed(_ path: Path, origins: [Approach], usable: [Bool]? = nil, live: LiveStart = .none) -> Timed? {
        var hops = path.hops, chosen: [Vehicle] = [], options: [[Vehicle]] = [], ready = start + path.from.walk
        func at(_ v: Vehicle, _ hop: Hop, _ index: Int) -> Int32 { time(v, hop.line, index, live) ?? .max }
        func allowed(_ place: Int) -> Bool { usable?[place] ?? true }
        for (k, hop) in hops.enumerated() {
            let all = vehicles(hop.line, at: hop.board, first: k == 0 ? live : nil).filter { at($0, hop, hop.leave) < .max }
            guard let next = all.filter({ at($0, hop, hop.board) >= ready }).min(by: { at($0, hop, hop.leave) < at($1, hop, hop.leave) }) else { return nil }
            chosen.append(next)
            options.append(all)
            if k + 1 < hops.count { ready = at(next, hop, hop.leave) + gap(hop, hops[k + 1]) }
        }
        // The search stops at the first place where a change works. A later one on the same two vehicles can be a shorter walk.
        for k in hops.indices.dropLast() {
            let a = hops[k], b = hops[k + 1], one = board.lines[a.line], two = board.lines[b.line]
            var shortest = link(a, b).metres
            for leave in a.board + 1..<one.stops.count where one.canLeave[leave] && allowed(one.stops[leave]) {
                let off = at(chosen[k], a, leave)
                guard off < .max else { continue }
                for link in board.links[one.stops[leave]] where link.metres < shortest && allowed(link.to) {
                    guard let on = (0..<b.leave).first(where: { two.stops[$0] == link.to && two.canBoard[$0] && at(chosen[k + 1], b, $0) < .max && at(chosen[k + 1], b, $0) >= off + link.gap }) else { continue }
                    shortest = link.metres
                    hops[k] = Hop(line: a.line, board: a.board, leave: leave)
                    hops[k + 1] = Hop(line: b.line, board: on, leave: b.leave)
                }
            }
        }
        // A later vehicle on the way, as long as three spare minutes are left at the change.
        for k in hops.indices.dropLast().reversed() {
            let hop = hops[k], next = hops[k + 1], limit = at(chosen[k + 1], next, next.board) - gap(hop, next) - 180
            let later = options[k].filter { at($0, hop, hop.leave) <= limit && at($0, hop, hop.board) < .max && at($0, hop, hop.board) > at(chosen[k], hop, hop.board) }
            if let latest = later.max(by: { at($0, hop, hop.board) < at($1, hop, hop.board) }) { chosen[k] = latest }
        }
        var from = path.from
        let first = hops[0], line = board.lines[first.line]
        for origin in origins where origin.metres < from.metres && allowed(origin.place) {
            guard let on = (first.board..<first.leave).first(where: { line.stops[$0] == origin.place && line.canBoard[$0] }) else { continue }
            let time = at(chosen[0], first, on)
            if time < .max, time >= start + origin.walk { from = origin; hops[0] = Hop(line: first.line, board: on, leave: first.leave) }
        }
        let last = hops[hops.count - 1]
        return Timed(hops: hops, rides: chosen, from: from, leaves: max(start, at(chosen[0], hops[0], hops[0].board) - from.walk - 60),
                     arrives: at(chosen[chosen.count - 1], last, last.leave) + path.to.walk)
    }

    func link(_ hop: Hop, _ next: Hop) -> TripBoard.Link {
        let to = board.lines[next.line].stops[next.board]
        return board.links[board.lines[hop.line].stops[hop.leave]].first { $0.to == to }!
    }
    private func gap(_ hop: Hop, _ next: Hop) -> Int32 { link(hop, next).gap }
}

/// Live times for the first ride. The TTC predicts about 30 minutes ahead, so further along, the timetable's running times are
/// added to the last prediction.
struct LiveStart: Sendable {
    struct Vehicle: Sendable {
        let line: Int
        /// By stop along the line. Nil where it has been already, or does not stop.
        let times: [Int32?]
        /// The last stop along the line that every branch it could be on goes to. The feed does not name the branch.
        let sure: Int
    }
    static let none = LiveStart(vehicles: [], hidden: [:])
    let vehicles: [Vehicle]
    /// By line and stop along it: scheduled trips up to this time are left out, because the live ones take their place.
    let hidden: [Int: [Int: Int32]]

    func hides(_ line: Int, _ index: Int) -> Int32? { hidden[line]?[index] }

    private init(vehicles: [Vehicle], hidden: [Int: [Int: Int32]]) { (self.vehicles, self.hidden) = (vehicles, hidden) }

    /// - Parameters:
    ///   - trips: live buses and streetcars, their stops as pole numbers.
    ///   - trains: minutes to the next trains by platform. An empty list means no trains; leave out a platform that did not answer.
    ///   - near: places where the first ride can start.
    init(_ trips: [SurfaceTrip], trains: [String: [Int]], near: Set<Int>, in search: TripSearch) {
        let board = search.board
        var vehicles: [Vehicle] = [], hidden: [Int: [Int: Int32]] = [:]
        func hide(_ line: Int, _ index: Int, _ time: Int32) { hidden[line, default: [:]][index] = max(hidden[line]?[index] ?? .min, time) }

        struct Tracked { let route: String, calls: [(place: Int, time: Int32)], rail: Bool }
        var tracked: [Tracked] = trips.compactMap { trip in
            let calls = trip.calls.compactMap { call in board.number[call.stop].map { (place: $0, time: Int32(call.time.timeIntervalSince(search.base))) } }
            return calls.contains { near.contains($0.place) } ? Tracked(route: trip.route, calls: calls, rail: false) : nil
        }
        for (platform, minutes) in trains {
            guard let place = board.number[platform], near.contains(place), let route = board.visits[place].first.map({ board.lines[$0.line].route }) else { continue }
            // "4 min" means 4.0 to 4.99.
            for m in minutes { tracked.append(Tracked(route: route, calls: [(place, search.start + Int32(m * 60 + 30))], rail: true)) }
            // It answered that no train is coming, so the next ones in the timetable are not either.
            if minutes.isEmpty { for visit in board.visits[place] { hide(visit.line, visit.index, search.start + 20 * 60) } }
        }

        // Which trip in the timetable each one is: the closest in time, and no trip twice.
        struct Guess { let vehicle: Int, line: Int, spots: [Int], trip: TripSearch.Vehicle, off: Int32 }
        struct Claim: Hashable { let line: Int, trip: TripSearch.Vehicle, platform: Int? }
        var byRoute: [String: [Int]] = [:]
        for route in Set(tracked.map(\.route)) { byRoute[route] = board.lines.indices.filter { board.lines[$0].route == route && search.runs($0) } }
        var guesses: [Guess] = []
        for (k, vehicle) in tracked.enumerated() {
            for line in byRoute[vehicle.route] ?? [] {
                guard let spots = Self.spots(vehicle.calls.map(\.place), on: board.lines[line].stops), spots[0] < board.lines[line].stops.count - 1 else { continue }
                for trip in search.vehicles(line, at: spots[0], first: nil) {
                    let off = abs(search.time(trip, line, spots[0], .none)! - vehicle.calls[0].time)
                    if off <= 45 * 60 { guesses.append(Guess(vehicle: k, line: line, spots: spots, trip: trip, off: off)) }
                }
            }
        }
        guesses.sort { ($0.off, $0.vehicle, $0.line) < ($1.off, $1.vehicle, $1.line) }
        var placed: [Int: Guess] = [:], fallback: [Int: Guess] = [:], lines: [Int: [Int: [Int]]] = [:], claimed: Set<Claim> = []
        for guess in guesses {
            lines[guess.vehicle, default: [:]][guess.line] = guess.spots
            if fallback[guess.vehicle] == nil { fallback[guess.vehicle] = guess }
            let claim = Claim(line: guess.line, trip: guess.trip, platform: tracked[guess.vehicle].rail ? tracked[guess.vehicle].calls[0].place : nil)
            if placed[guess.vehicle] == nil, claimed.insert(claim).inserted { placed[guess.vehicle] = guess }
        }
        for (k, vehicle) in tracked.enumerated() {
            guard let guess = placed[k] ?? fallback[k] else { continue }
            let stops = board.lines[guess.line].stops, run = board.lines[guess.line].runs[Int(guess.trip.run)]
            var times = [Int32?](repeating: nil, count: stops.count)
            for (spot, call) in zip(guess.spots, vehicle.calls) { times[spot] = call.time }
            let end = guess.spots.last!
            for i in stops.indices where i > end { times[i] = vehicle.calls.last!.time + run[i] - run[end] }
            var sure = stops.count - 1
            for (line, spots) in lines[k]! {
                let other = board.lines[line].stops
                // Another branch's trips at these stops are replaced too, or the same bus would be there twice.
                for (spot, call) in zip(spots, vehicle.calls) { hide(line, spot, call.time) }
                var same = 0
                while end + same + 1 < stops.count, spots.last! + same + 1 < other.count, stops[end + same + 1] == other[spots.last! + same + 1] { same += 1 }
                sure = min(sure, end + same)
            }
            vehicles.append(Vehicle(line: guess.line, times: times, sure: sure))
        }
        (self.vehicles, self.hidden) = (vehicles, hidden)
    }

    /// Where a vehicle's stops are along a line, in order. Nil unless the line has all of them.
    private static func spots(_ calls: [Int], on stops: [Int]) -> [Int]? {
        guard let first = calls.first else { return nil }
        // A looping route can pass the first stop twice, and only one of them fits the rest.
        for begin in stops.indices where stops[begin] == first {
            var spots = [begin], i = begin
            for call in calls.dropFirst() {
                guard let next = stops[(i + 1)...].firstIndex(of: call) else { break }
                spots.append(next)
                i = next
            }
            if spots.count == calls.count { return spots }
        }
        return nil
    }
}
