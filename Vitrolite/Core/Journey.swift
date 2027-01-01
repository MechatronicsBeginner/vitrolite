import Foundation

/// Where a trip starts or ends.
struct TripEnd: Hashable, Codable, Sendable {
    enum Kind: String, Codable, Sendable { case station, stop, address, here }
    let kind: Kind
    /// What people see: a station's or stop's name, or the address.
    let name: String
    /// A stop's pole number.
    var code: String?
    /// Nil for "here" until the phone has been located.
    var coordinate: Coordinate?

    static let here = TripEnd(kind: .here, name: "My Location")
    static func station(_ name: String, in network: TransitNetwork) -> TripEnd { TripEnd(kind: .station, name: name, coordinate: network.stations[name]) }
    static func stop(_ stop: Stop) -> TripEnd { TripEnd(kind: .stop, name: stop.name, code: stop.code, coordinate: stop.coordinate) }
}

/// A planned trip, with the time of every step. All times are predictions or from the timetable, and walks are estimates.
struct Journey: Hashable, Codable, Sendable {
    struct Walk: Hashable, Codable, Sendable {
        let from: String, to: String
        /// Zero between platforms of one station.
        let metres: Double
        let seconds: Double
        let path: [Coordinate]
        var withinStation: Bool { metres == 0 && from == to }
    }
    enum Source: String, Hashable, Codable, Sendable {
        /// The vehicle's own predicted time.
        case live
        case scheduled
        /// The usual gap between trains, where the timetable does not cover the day.
        case average
    }
    struct Ride: Hashable, Codable, Sendable {
        struct Call: Hashable, Codable, Sendable {
            let name: String
            /// Pole number, or the platform ID of a station.
            let code: String
            let coordinate: Coordinate?
            let time: Date
        }
        let route: String
        /// What the front of the vehicle says, such as "East - 504B King towards Broadview Station".
        let sign: String
        /// Set for the subway and LRT.
        let line: TransitLine?
        /// Every stop from getting on to getting off.
        let calls: [Call]
        let source: Source
        /// The live feed does not say which branch this vehicle is on, and not every branch goes there.
        var branchUnclear = false

        var from: Call { calls[0] }
        var to: Call { calls[calls.count - 1] }
        var stops: Int { calls.count - 1 }
        var minutes: Double { to.time.timeIntervalSince(from.time) / 60 }
        /// "39B" from the sign, or the route's number.
        var number: String {
            sign.split(separator: " ").first { $0.count > route.count && $0.hasPrefix(route) && $0.dropFirst(route.count).allSatisfy(\.isLetter) }.map(String.init) ?? route
        }
        /// Where it is heading, such as "Broadview Station".
        var toward: String {
            guard let cut = sign.range(of: " towards ") else { return sign }
            let end = String(sign[cut.upperBound...])
            return line != nil && end.hasSuffix(" Station") ? String(end.dropLast(8)) : end
        }
    }
    enum Step: Hashable, Codable, Sendable { case walk(Walk), ride(Ride) }

    let from: String, to: String
    let steps: [Step]
    let leaves: Date, arrives: Date

    var rides: [Ride] { steps.compactMap { if case .ride(let ride) = $0 { ride } else { nil } } }
    var walks: [Walk] { steps.compactMap { if case .walk(let walk) = $0 { walk } else { nil } } }
    var minutes: Double { arrives.timeIntervalSince(leaves) / 60 }
    var metresWalked: Double { walks.reduce(0) { $0 + $1.metres } }
    var places: [Coordinate] { steps.flatMap { step in switch step { case .walk(let w): w.path; case .ride(let r): r.calls.compactMap(\.coordinate) } } }

    /// Minutes of standing still before each ride.
    func wait(before ride: Ride) -> Double {
        var clock = leaves
        for step in steps {
            switch step {
            case .walk(let walk): clock += walk.seconds
            case .ride(let r):
                if r == ride { return max(0, r.from.time.timeIntervalSince(clock) / 60) }
                clock = r.to.time
            }
        }
        return 0
    }
}

extension Journey {
    /// A subway trip worked out without a timetable, from the usual gaps between trains.
    init(_ trip: Trip, leaving: Date, liveStart: Bool, network: TransitNetwork) {
        var clock = leaving, steps: [Step] = []
        for (i, leg) in trip.legs.enumerated() {
            if leg.walk > 0 {
                steps.append(.walk(Walk(from: leg.from, to: leg.from, metres: 0, seconds: leg.walk * 60, path: [])))
                clock += leg.walk * 60
            }
            clock += leg.wait * 60
            let boards = clock, pattern = leg.pattern
            steps.append(.ride(Ride(route: pattern.line.rawValue, sign: "\(pattern.line.name) Line towards \(pattern.terminus) Station", line: pattern.line,
                                    calls: (leg.board...leg.leave).map { stop in
                                        Ride.Call(name: pattern.stations[stop], code: pattern.platforms[stop], coordinate: network.stations[pattern.stations[stop]],
                                                  time: boards + (pattern.minutes[stop] - pattern.minutes[leg.board]) * 60)
                                    }, source: i == 0 && liveStart ? .live : .average)))
            clock += leg.ride * 60
        }
        self.init(from: trip.legs[0].from, to: trip.legs[trip.legs.count - 1].to, steps: steps, leaves: leaving, arrives: clock)
    }
}
