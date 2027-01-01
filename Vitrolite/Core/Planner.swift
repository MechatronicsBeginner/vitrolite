import Foundation

struct Trip: Hashable, Sendable {
    struct Leg: Hashable, Sendable {
        let pattern: Pattern
        let board: Int
        let leave: Int
        /// Minutes walking between platforms, waiting, and riding.
        let walk: Double, wait: Double, ride: Double

        var from: String { pattern.stations[board] }
        var to: String { pattern.stations[leave] }
        var stops: Int { leave - board }
        var stations: [String] { Array(pattern.stations[board...leave]) }
    }
    let legs: [Leg]
    var minutes: Double { legs.reduce(0) { $0 + $1.walk + $1.wait + $1.ride } }
    var stations: [String] { legs.flatMap(\.stations) }
}

/// Dijkstra's algorithm over (direction of a line, station) pairs.
struct TripPlanner: Sendable {
    let network: TransitNetwork

    private struct Node: Hashable { let pattern: Int, stop: Int }

    /// - Parameters:
    ///   - avoiding: stations where you may not board, leave or change. Riding through is fine.
    ///   - lines: lines the trip may not use.
    ///   - penalty: extra minutes charged per transfer. A large value finds the fewest transfers.
    ///   - firstWait: live minutes to the next train, by pattern ID. Without it, half the usual gap is used.
    func trip(from origin: String, to goal: String, stepFree: Bool = false, avoiding: Set<String> = [], without lines: Set<TransitLine> = [], penalty: Double = 1, firstWait: [String: Double]? = nil) -> Trip? {
        guard origin != goal else { return nil }
        func usable(_ station: String) -> Bool { !avoiding.contains(station) && (!stepFree || network.stepFree(station) == .yes) }
        guard usable(origin), usable(goal) else { return nil }
        let patterns = network.patterns.filter { !lines.contains($0.line) }
        var cost: [Node: Double] = [:], previous: [Node: Node] = [:], open: Set<Node> = []

        func reach(_ node: Node, _ value: Double, from: Node?) {
            guard value < cost[node, default: .infinity] else { return }
            cost[node] = value
            previous[node] = from
            open.insert(node)
        }
        func initialWait(_ pattern: Pattern) -> Double? { firstWait == nil ? pattern.line.headway / 2 : firstWait?[pattern.id] }

        for (k, pattern) in patterns.enumerated() {
            if let stop = pattern.boardingIndex(origin), let wait = initialWait(pattern) { reach(Node(pattern: k, stop: stop), wait, from: nil) }
        }
        var arrived: Node?
        while let node = open.min(by: { cost[$0]! < cost[$1]! }) {
            open.remove(node)
            let pattern = patterns[node.pattern], station = pattern.stations[node.stop], so = cost[node]!
            if station == goal { arrived = node; break }
            if node.stop + 1 < pattern.stations.count {
                reach(Node(pattern: node.pattern, stop: node.stop + 1), so + pattern.minutes[node.stop + 1] - pattern.minutes[node.stop], from: node)
            }
            guard previous[node] != nil, usable(station) else { continue }
            for (k, other) in patterns.enumerated() where other.line != pattern.line {
                guard let stop = other.boardingIndex(station) else { continue }
                reach(Node(pattern: k, stop: stop), so + network.transferWalk(at: station) + other.line.headway / 2 + penalty, from: node)
            }
        }
        guard var node = arrived else { return nil }
        var chain = [node]
        while let back = previous[node] { chain.append(back); node = back }
        chain.reverse()

        var legs: [Trip.Leg] = [], start = 0
        for i in chain.indices where i == chain.count - 1 || chain[i + 1].pattern != chain[i].pattern {
            let pattern = patterns[chain[start].pattern], board = chain[start].stop, leave = chain[i].stop, first = legs.isEmpty
            legs.append(Trip.Leg(pattern: pattern, board: board, leave: leave,
                                 walk: first ? 0 : network.transferWalk(at: pattern.stations[board]),
                                 wait: first ? initialWait(pattern) ?? 0 : pattern.line.headway / 2,
                                 ride: pattern.minutes[leave] - pattern.minutes[board]))
            start = i + 1
        }
        return Trip(legs: legs)
    }

    /// First waits from live times. A direction that did not answer gets the usual average, because a gap in the feed
    /// is not a closed line; `averaged` names those, so the screen can say so. A direction with no trains is left out.
    func firstWaits(_ answers: [String: [Int]?]) -> (waits: [String: Double], averaged: Set<String>) {
        var waits: [String: Double] = [:], averaged: Set<String> = []
        for pattern in network.patterns {
            switch answers[pattern.id] {
            case .some(.some(let next)): waits[pattern.id] = next.first.map(Double.init)
            case .some(.none): waits[pattern.id] = pattern.line.headway / 2; averaged.insert(pattern.id)
            case .none: break
            }
        }
        return (waits, averaged)
    }

    /// The fastest trip, plus one with fewer transfers when that is a different trip.
    func options(from origin: String, to goal: String, stepFree: Bool, avoiding: Set<String> = [], without lines: Set<TransitLine> = [], firstWait: [String: Double]?) -> [(label: String, trip: Trip)] {
        guard let fast = trip(from: origin, to: goal, stepFree: stepFree, avoiding: avoiding, without: lines, firstWait: firstWait) else { return [] }
        let simple = trip(from: origin, to: goal, stepFree: stepFree, avoiding: avoiding, without: lines, penalty: 60, firstWait: firstWait) ?? fast
        return simple == fast ? [("Earliest Arrival, Fewest Transfers", fast)] : [("Earliest Arrival", fast), ("Fewest Transfers", simple)]
    }
}
