import Foundation

/// A planned trip while someone makes it: which ride they are on, the stops left, and when to say "get off".
///
/// The phone's position is never used, because most of the subway is underground. Each ride follows the vehicle it was planned
/// with in the TTC's predictions, and everyone is assumed to have caught it until they say otherwise with `left(_:of:now:)`.
struct RideAlong: Hashable, Codable, Sendable {
    struct Leg: Hashable, Codable, Sendable {
        let ride: Journey.Ride
        /// On foot before this ride, in seconds.
        let walk: Double
        /// The planned wait, in seconds.
        let wait: Double
        /// When the vehicle is at each stop. Past ones stay as they were.
        var times: [Date]
        /// The bus or streetcar followed. Trains have no number, so the closest one in time is followed.
        var vehicle: String?
        /// When the TTC's predictions last had this vehicle.
        var seen: Date?
        /// Checks in a row without it since then.
        var misses = 0
        /// When the person said where they were. They are then on board for certain.
        var told: Date?
        /// What the platforms ahead said last time, by stop.
        fileprivate var heard: [Int: Heard] = [:]
        fileprivate var reminderAt: Date?
        fileprivate var reminded = false

        var last: Int { times.count - 1 }
        /// One stop before the last, and two minutes at the least, because bus stops can be 30 seconds apart.
        var reminder: Date { max(times[0], min(times[last - 1], times[last] - RideAlong.notice)) }
        var vehicleWord: String { ride.line != nil ? "train" : Route.isStreetcar(ride.route) ? "streetcar" : "bus" }
        fileprivate mutating func shift(by seconds: Double, from first: Int = 0) { for i in first..<times.count { times[i] += seconds } }
    }
    fileprivate struct Heard: Hashable, Codable, Sendable { let time: Date, next: [Int] }
    enum Stage: Hashable, Sendable {
        /// On the way to this ride, or waiting for it.
        case toBoard(Int)
        /// The ride before arrives too late for this one, and nothing live has replaced it.
        case missed(Int)
        /// On board, with the place of the next stop in the ride's calls.
        case riding(Int, next: Int)
        /// The walk at the end.
        case walking
        case over
    }
    enum Tracking: Hashable, Sendable {
        case seen(Date), lost(Date), told(Date), scheduled, average
    }
    struct Reminder: Hashable, Sendable { let id: String, time: Date, title: String, body: String }

    static let notice = 120.0
    /// How far a prediction may be from ours and still be the same train, in seconds. As in `TrainTracker`.
    private static let trainGate = 132.0
    /// The same for a train followed since the last minute. In the recording of 1 January 2027 trains took the usual time from one
    /// stop to the next, within half a minute mostly, so one much further off is another train.
    private static let closeGate = 75.0
    /// The same for a bus or streetcar whose number is not known yet.
    private static let vehicleGate = 180.0
    /// Missing this many checks in a row means that it is lost.
    private static let patience = 3
    /// The TTC predicts about half an hour ahead.
    private static let horizon = 1800.0

    let trip: Journey
    private(set) var legs: [Leg]
    /// On foot after the last ride, in seconds.
    let lastWalk: Double

    /// Nil for a trip that is only a walk.
    init?(_ trip: Journey, now: Date) {
        guard !trip.rides.isEmpty, trip.rides.allSatisfy({ $0.calls.count > 1 }) else { return nil }
        self.trip = trip
        var legs: [Leg] = [], walk = 0.0
        for step in trip.steps {
            switch step {
            case .walk(let w): walk += w.seconds
            case .ride(let ride):
                legs.append(Leg(ride: ride, walk: walk, wait: trip.wait(before: ride) * 60, times: ride.calls.map(\.time), seen: ride.source == .live ? now : nil))
                walk = 0
            }
        }
        (self.legs, lastWalk) = (legs, walk)
    }

    // MARK: Where they are

    /// When someone can be at the stop where this ride starts.
    private func ready(_ k: Int) -> Date { (k == 0 ? trip.leaves : legs[k - 1].times[legs[k - 1].last]) + legs[k].walk }
    private func isMissed(_ k: Int) -> Bool { k > 0 && legs[k].told == nil && legs[k].times[0] < ready(k) - 30 }
    private func isOnBoard(_ k: Int, _ now: Date) -> Bool { legs[k].told != nil || !isMissed(k) && legs[k].times[0] <= now }
    private func isDone(_ k: Int, _ now: Date) -> Bool { !isMissed(k) && legs[k].times[legs[k].last] <= now }
    private func current(_ now: Date) -> Int? { legs.indices.first { !isDone($0, now) } }

    var arrives: Date { legs[legs.count - 1].times.last! + lastWalk }

    func stage(at now: Date) -> Stage {
        guard let k = current(now) else { return now < arrives ? .walking : .over }
        if isMissed(k) { return .missed(k) }
        guard isOnBoard(k, now) else { return .toBoard(k) }
        return .riding(k, next: legs[k].times.firstIndex { $0 > now }!)
    }

    func tracking(_ k: Int) -> Tracking {
        let leg = legs[k]
        if let seen = leg.seen { return leg.misses >= Self.patience ? .lost(seen) : .seen(seen) }
        if let told = leg.told { return .told(told) }
        return leg.ride.source == .average ? .average : .scheduled
    }

    /// The person says they are leaving this stop now: they have just got on, or the app is out of step.
    mutating func left(_ stop: Int, of k: Int, now: Date) {
        for before in legs[..<k].indices { legs[before].times = legs[before].times.map { min($0, now) } }
        let late = now.timeIntervalSince(legs[k].times[stop])
        legs[k].shift(by: late, from: stop)
        for i in 0..<stop { legs[k].times[i] = min(legs[k].times[i], now) }
        (legs[k].told, legs[k].vehicle, legs[k].seen, legs[k].misses, legs[k].reminded, legs[k].reminderAt) = (now, nil, nil, 0, false, nil)
        legs[k].heard = [:]
        settle(after: k)
    }

    // MARK: Following the vehicles

    /// The ride they are on or waiting for, and the one after it.
    private func watched(_ now: Date) -> [Int] {
        guard let k = current(now) else { return [] }
        return [k, k + 1].filter { $0 < legs.count && legs[$0].times[0] < now + Self.horizon }
    }

    /// The stops that say most about a train. One it should have left stays until its platform says so.
    private func ahead(_ k: Int, _ now: Date) -> [Int] {
        Array(legs[k].times.indices.filter { legs[k].times[$0] > now || legs[k].heard[$0] != nil || !isOnBoard(k, now) }.prefix(3))
    }

    /// Subway and LRT platforms to ask about now.
    func platforms(at now: Date) -> [String] {
        watched(now).filter { legs[$0].ride.line != nil }.flatMap { k in ahead(k, now).map { legs[k].ride.calls[$0].code } }
    }
    func needsVehicles(at now: Date) -> Bool { watched(now).contains { legs[$0].ride.line == nil } }

    /// Takes in what the TTC predicts now.
    /// - Parameters:
    ///   - trains: minutes to the next trains by platform. One that did not answer is left out.
    ///   - vehicles: buses and streetcars with their stops as pole numbers. Nil if the feed did not answer.
    mutating func update(trains: [String: [Int]], vehicles: [SurfaceTrip]?, now: Date) {
        for k in watched(now) {
            let found = legs[k].ride.line != nil ? follow(trains, k, now) : follow(vehicles ?? [], k, now)
            if found { (legs[k].seen, legs[k].misses) = (now, 0) } else if legs[k].seen != nil { legs[k].misses += 1 }
            settle(after: k)
        }
    }

    /// Where no timetable covers the day, the next train is the usual wait away from whenever the last one arrives.
    private mutating func settle(after k: Int) {
        for next in legs.indices where next > k && legs[next].ride.source == .average && legs[next].seen == nil && legs[next].told == nil {
            legs[next].shift(by: (ready(next) + legs[next].wait).timeIntervalSince(legs[next].times[0]))
        }
    }

    /// The vehicle to wait for: the one already followed, or else the first that leaves once they can be there.
    private func pick<T>(_ k: Int, _ choices: [(time: Date, what: T)], gate: Double) -> (time: Date, what: T)? {
        let planned = legs[k].times[0]
        if legs[k].seen != nil {
            let same = choices.min { abs($0.time.timeIntervalSince(planned)) < abs($1.time.timeIntervalSince(planned)) }
            if let same, abs(same.time.timeIntervalSince(planned)) <= gate, k == 0 || same.time >= ready(k) - 30 { return same }
            // A later one only replaces it if it can no longer be caught. Otherwise it has just dropped out of the feed.
            guard k > 0, planned < ready(k) - 30 || same.map({ abs($0.time.timeIntervalSince(planned)) <= gate }) == true else { return nil }
        }
        return choices.filter { $0.time >= ready(k) }.min { $0.time < $1.time }
    }

    /// The countdowns cannot be taken at their word: they jump by a minute, run slow while trains are held, and at times list trains
    /// that never come. When a train leaves a platform, though, its countdown jumps, which fixes the time to a few seconds.
    private mutating func follow(_ trains: [String: [Int]], _ k: Int, _ now: Date) -> Bool {
        // "4 min" means 4.0 to 4.99.
        func due(_ minutes: Int) -> Date { now + Double(minutes) * 60 + 30 }
        if legs[k].told == nil, legs[k].seen == nil || isMissed(k), !isOnBoard(k, now) {
            guard let next = pick(k, (trains[legs[k].ride.calls[0].code] ?? []).map { (due($0), ()) }, gate: Self.trainGate) else { return false }
            legs[k].heard = [:]
            legs[k].shift(by: next.time.timeIntervalSince(legs[k].times[0]))
        }
        let close = legs[k].seen.map { now.timeIntervalSince($0) < 60 } ?? false, stops = ahead(k, now)
        var left: (stop: Int, time: Date)?
        for stop in stops {
            guard let next = trains[legs[k].ride.calls[stop].code] else { continue }
            if let last = legs[k].heard[stop], now.timeIntervalSince(last.time) < 90, Self.hasLeft(last.next, next, after: now.timeIntervalSince(last.time)) {
                let time = last.time + now.timeIntervalSince(last.time) / 2
                if abs(time.timeIntervalSince(legs[k].times[stop])) <= Self.closeGate { left = (stop, time) }
            }
            legs[k].heard[stop] = Heard(time: now, next: next)
        }
        if let left {
            for i in 0..<left.stop { legs[k].times[i] = min(legs[k].times[i], left.time) }
            legs[k].shift(by: left.time.timeIntervalSince(legs[k].times[left.stop]), from: left.stop)
            for i in 0...left.stop { legs[k].heard[i] = nil }
            return true
        }
        for stop in stops {
            guard let next = legs[k].heard[stop], next.time == now else { continue }
            let off = next.next.map { due($0).timeIntervalSince(legs[k].times[stop]) }.min { abs($0) < abs($1) }
            if let off, abs(off) <= (close ? Self.closeGate : Self.trainGate) {
                legs[k].shift(by: off * (close ? 0.3 : 1), from: stop)
                return true
            }
            legs[k].heard[stop] = nil
        }
        return false
    }

    /// Whether the first train on a platform's countdown has gone: the rest of the old list then fits the new one better.
    private static func hasLeft(_ old: [Int], _ new: [Int], after seconds: Double) -> Bool {
        guard let first = old.first, first <= 1 else { return false }
        guard let next = new.first else { return true }
        func misfit(_ old: ArraySlice<Int>) -> Double {
            let pairs = zip(new, old).map { abs(Double($0) - max(0, Double($1) - seconds / 60)) }
            return pairs.reduce(0, +) / Double(pairs.count)
        }
        return old.count == 1 ? next > first + 1 : misfit(old.dropFirst()) < misfit(old[...])
    }

    private mutating func follow(_ vehicles: [SurfaceTrip], _ k: Int, _ now: Date) -> Bool {
        let leg = legs[k], aboard = isOnBoard(k, now)
        let sameRoute = vehicles.filter { $0.route == leg.ride.route }
        var choices: [(time: Date, what: (trip: SurfaceTrip, calls: [(stop: Int, time: Date)]))] = []
        for trip in sameRoute {
            guard let calls = Self.calls(of: trip, on: leg.ride), let first = calls.first, aboard || first.stop == 0 else { continue }
            choices.append((first.time, (trip, calls)))
        }
        var found: (trip: SurfaceTrip, calls: [(stop: Int, time: Date)])?
        if let number = leg.vehicle, aboard || !isMissed(k) {
            found = choices.first { $0.what.trip.vehicle == number && abs($0.time.timeIntervalSince(leg.times[$0.what.calls[0].stop])) < 1200 }?.what
            // Still running, with none of these stops ahead of it: it has passed the last one.
            if found == nil, aboard, sameRoute.contains(where: { $0.vehicle == number }), leg.times[leg.last].timeIntervalSince(now) < 300 {
                legs[k].times[leg.last] = min(leg.times[leg.last], now)
                return true
            }
            if found == nil { return false }
        } else if aboard {
            func off(_ calls: [(stop: Int, time: Date)]) -> Double { abs(calls[0].time.timeIntervalSince(leg.times[calls[0].stop])) }
            found = choices.map(\.what).filter { off($0.calls) <= Self.vehicleGate }.min { off($0.calls) < off($1.calls) }
        } else {
            found = pick(k, choices, gate: Self.vehicleGate)?.what
        }
        guard let found else { return false }
        legs[k].vehicle = found.trip.vehicle.isEmpty ? nil : found.trip.vehicle
        let first = found.calls[0].stop, end = found.calls[found.calls.count - 1]
        // Stops it no longer lists are behind it. Past the last prediction, the planned running times are added.
        for i in 0..<first { legs[k].times[i] = min(legs[k].times[i], now) }
        let late = end.time.timeIntervalSince(leg.times[end.stop])
        legs[k].shift(by: late, from: end.stop)
        for (this, next) in zip(found.calls, found.calls.dropFirst()) {
            // A stop the feed leaves out goes between its neighbours.
            let step = next.time.timeIntervalSince(this.time) / Double(next.stop - this.stop)
            for i in this.stop..<next.stop { legs[k].times[i] = this.time + step * Double(i - this.stop) }
        }
        return true
    }

    /// The vehicle's predictions at the stops of this ride. Nil if it goes another way, because the feed does not name the branch.
    private static func calls(of trip: SurfaceTrip, on ride: Journey.Ride) -> [(stop: Int, time: Date)]? {
        var found: [(stop: Int, time: Date)] = []
        for call in trip.calls {
            let from = found.last.map { $0.stop + 1 } ?? 0
            if from == ride.calls.count { break }
            if let stop = ride.calls[from...].firstIndex(where: { $0.code == call.stop }) { found.append((stop, call.time)) } else if !found.isEmpty { return nil }
        }
        return found.isEmpty ? nil : found
    }

    // MARK: Reminders

    /// The notifications to have waiting from now on. They replace any that were waiting. One that has gone off is not repeated,
    /// unless its stop has moved well away again.
    mutating func reminders(now: Date) -> [Reminder] {
        var list: [Reminder] = []
        for k in legs.indices where !isDone(k, now) {
            if let set = legs[k].reminderAt, set <= now { legs[k].reminded = true }
            if legs[k].reminder > now + 180 { legs[k].reminded = false }
            guard !legs[k].reminded, !isMissed(k) else { legs[k].reminderAt = nil; continue }
            let leg = legs[k], time = max(leg.reminder, now + 1), stop = leg.ride.to.name
            legs[k].reminderAt = time
            let where_ = leg.times[leg.last - 1] <= time + 1 ? "It should be the next stop" : "It should be about \(max(1, Int((leg.times[leg.last].timeIntervalSince(time) / 60).rounded()))) min away"
            list.append(Reminder(id: "ride-\(k)", time: time, title: "Get off at \(stop)",
                                 body: "\(where_), at about \(Clock.text(leg.times[leg.last])). \(after(k)) \(source(k))."))
        }
        return list
    }
    /// Every identifier `reminders` can use.
    var reminderIDs: [String] { legs.indices.map { "ride-\($0)" } }

    /// What to do after this ride.
    func after(_ k: Int) -> String {
        guard k + 1 < legs.count else { return lastWalk > 0 ? "Then walk to \(trip.to)." : "That is the end of the trip." }
        let next = legs[k + 1].ride
        return "Then take \(Self.name(next)) toward \(next.toward)\(next.from.name == legs[k].ride.to.name ? "" : " from \(next.from.name)")."
    }

    static func name(_ ride: Journey.Ride) -> String { ride.line.map { "Line \($0.rawValue)" } ?? ride.number }

    /// Where a ride's times come from, without a full stop.
    func source(_ k: Int) -> String {
        let vehicle = legs[k].vehicleWord
        return switch tracking(k) {
        case .seen(let time): "Live times from \(Clock.text(time))"
        case .lost(let time): "Lost the \(vehicle) at \(Clock.text(time)), so this is an estimate"
        case .told(let time): "Estimated from your tap at \(Clock.text(time))"
        case .scheduled: "Scheduled, not live"
        case .average: "Estimated from usual times, not live"
        }
    }
}

/// What the Lock Screen shows. Without a server nothing can update it while the phone is locked, so it carries clock times that
/// stay true, and what to show from `turns` on.
struct RideGlance: Hashable, Codable, Sendable {
    struct Moment: Hashable, Codable, Sendable { let title: String, detail: String, until: Date }
    /// "1", "504B".
    let number: String
    let line: TransitLine?
    let isStreetcar: Bool
    let now: Moment
    let later: Moment?
    let turns: Date
    let source: String
}

extension RideAlong {
    /// Nil once the last ride is over.
    func glance(at now: Date) -> RideGlance? {
        let k: Int, aboard: Bool
        switch stage(at: now) {
        case .toBoard(let leg), .missed(let leg): (k, aboard) = (leg, false)
        case .riding(let leg, _): (k, aboard) = (leg, true)
        case .walking, .over: return nil
        }
        let leg = legs[k], ride = leg.ride, off = leg.times[leg.last]
        let riding = RideGlance.Moment(title: "Get off at \(ride.to.name)", detail: after(k), until: off)
        let first: RideGlance.Moment, later: RideGlance.Moment?, turns: Date
        if case .missed = stage(at: now) {
            (first, later, turns) = (.init(title: "Plan again from \(ride.from.name)", detail: "Your \(Self.name(ride)) connection may be missed", until: ready(k)), nil, off)
        } else if aboard {
            (first, later, turns) = (riding, .init(title: "Get off soon: \(ride.to.name)", detail: riding.detail, until: off), leg.reminder)
        } else {
            (first, later, turns) = (.init(title: "Get on at \(ride.from.name)", detail: "Toward \(ride.toward)", until: leg.times[0]), riding, leg.times[0])
        }
        return RideGlance(number: ride.number, line: ride.line, isStreetcar: Route.isStreetcar(ride.route), now: first, later: later,
                          turns: max(turns, now + 1), source: source(k))
    }
}
