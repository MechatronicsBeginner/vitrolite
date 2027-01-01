import Foundation

/// What a trip card says about a trip, apart from how it is drawn.
extension Journey {
    /// A trip in the order it happens, with the waits that `steps` leaves out.
    enum Leg: Hashable, Sendable {
        case walk(Walk)
        /// Standing still before a ride.
        case wait(minutes: Double, before: Ride)
        case ride(Ride)

        var minutes: Double {
            switch self {
            case .walk(let walk): walk.seconds / 60
            case .wait(let minutes, _): minutes
            case .ride(let ride): ride.minutes
            }
        }
        /// Nil for a wait, which is not one of the trip's own steps.
        var step: Step? {
            switch self {
            case .walk(let walk): .walk(walk)
            case .wait: nil
            case .ride(let ride): .ride(ride)
            }
        }
    }

    var legs: [Leg] {
        var legs: [Leg] = [], rides = 0
        for step in steps {
            switch step {
            case .walk(let walk): legs.append(.walk(walk))
            case .ride(let ride):
                let wait = wait(before: ride)
                // A trip starts a minute early on purpose, and that minute is not worth a line.
                if wait >= (rides == 0 ? 2 : 0.5) { legs.append(.wait(minutes: wait, before: ride)) }
                legs.append(.ride(ride))
                rides += 1
            }
        }
        return legs
    }

    var minutesWalked: Double { walks.reduce(0) { $0 + $1.seconds } / 60 }

    /// Such as "1 transfer, 6 min wait". Nil for a trip on foot.
    var transferText: String? {
        guard !rides.isEmpty else { return nil }
        let waits = rides.dropFirst().map { Self.minutes(wait(before: $0)) }
        switch waits.count {
        case 0: return "No transfers"
        case 1: return "1 transfer, \(waits[0]) min wait"
        default: return "\(waits.count) transfers, waits of \(waits.dropLast().map(String.init).joined(separator: ", ")) and \(waits[waits.count - 1]) min"
        }
    }

    /// Whole minutes, and never 0.
    static func minutes(_ minutes: Double) -> Int { max(1, Int(minutes.rounded())) }

    /// The alerts that touch this trip, the worst first. Elevators are left out: a step-free plan deals with those itself.
    func alerts(in all: [ServiceAlert], now: Date) -> [ServiceAlert] {
        let routes = Set(rides.map(\.route)), worst = ["No service", "Reduced service", "Delays", "Detour", "Stop moved"]
        func rank(_ alert: ServiceAlert) -> Int { worst.firstIndex(of: alert.effect) ?? worst.count }
        return all.filter { alert in
            guard alert.effect != "Accessibility", alert.effect != ServiceAlert.noEffect, !routes.isDisjoint(with: alert.routes) else { return false }
            guard !alert.periods.isEmpty else { return leaves < now + 2 * 3600 }
            return alert.periods.contains { period in
                guard period.start <= arrives, period.end ?? .distantFuture >= leaves else { return false }
                // Without an end, one from the last day is most likely a delay that is over long before a trip later on.
                return period.end != nil || leaves < now + 2 * 3600 || period.start < now - 24 * 3600 || period.start > now
            }
        }
        .enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}

extension Journey.Ride {
    /// Where to stand at a station, such as "Bus Bay 1", where the TTC's name for the stop says so.
    var bay: String? {
        guard line == nil, let cut = from.name.range(of: " Station ") else { return nil }
        var spot = from.name[cut.upperBound...]
        if spot.hasPrefix("at ") { spot = spot.dropFirst(3) }
        return spot.contains("Bay ") || spot.hasSuffix("Platform") ? String(spot) : nil
    }

    /// How long until it leaves, such as "in 12 min". Only for live times: the timetable's are shown as clock times, so nobody takes them for live.
    func countdown(at now: Date) -> String? {
        guard source == .live else { return nil }
        let minutes = from.time.timeIntervalSince(now) / 60
        return minutes < -0.5 ? "has left" : minutes < 1 ? "now" : minutes < 60 ? "in \(Int(minutes)) min" : nil
    }
}

/// How a trip's bar divides its width.
enum BarWidths {
    /// To scale, except that no part gets less than its minimum. Where even those do not fit, they shrink together.
    static func share(_ total: Double, minutes: [Double], minimums: [Double]) -> [Double] {
        let least = minimums.reduce(0, +)
        guard least < total else { return minimums.map { least > 0 ? $0 * max(0, total) / least : 0 } }
        var fixed: Set<Int> = []
        while true {
            let free = minutes.indices.filter { !fixed.contains($0) }
            let room = total - fixed.reduce(0) { $0 + minimums[$1] }, time = free.reduce(0) { $0 + minutes[$1] }
            let small = free.filter { time <= 0 || room * minutes[$0] / time < minimums[$0] }
            if small.isEmpty || free.isEmpty { return minutes.indices.map { fixed.contains($0) ? minimums[$0] : room * minutes[$0] / time } }
            fixed.formUnion(small)
        }
    }
}

/// Stations and stops around someone, closest first.
struct NearbyPlace: Hashable, Sendable {
    let end: TripEnd
    /// Estimated length of the walk.
    let metres: Double, seconds: Double

    static func around(_ here: Coordinate, stops: [Stop], network: TransitNetwork, limit: Int = 12) -> [NearbyPlace] {
        func place(_ end: TripEnd) -> NearbyPlace? {
            guard let straight = end.coordinate?.distance(to: here), straight <= JourneyPlanner.reach else { return nil }
            return NearbyPlace(end: end, metres: Walking.metres(straight), seconds: Double(Walking.seconds(straight)))
        }
        let stations = network.stationNames.compactMap { place(.station($0, in: network)) }
        // A station stands for its bus bays.
        let bays = stations.flatMap { [$0.end.name, TransitNetwork.formerNames[$0.end.name]].compactMap { $0 }.map { $0 + " Station" } }
        let poles = stops.filter { stop in !bays.contains { stop.name.hasPrefix($0) } }.compactMap { place(.stop($0)) }
        // Both sides of a street often have one name, and the planner looks at every stop around the one chosen.
        var names: Set<String> = []
        return Array((stations + poles).sorted { ($0.metres, $0.end.name) < ($1.metres, $1.end.name) }.filter { names.insert($0.end.name).inserted }.prefix(limit))
    }
}
