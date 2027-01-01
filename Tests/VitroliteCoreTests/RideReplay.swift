import XCTest
@testable import VitroliteCore

/// Makes rides on the trains of a recording, and checks when "get off" came against when each train then reached the stop.
enum RideReplay {
    /// Minutes between the reminder and the train reaching the stop, one for each ride.
    /// - Parameter locked: seconds after getting on when the app last sees a prediction. Nil keeps it open all the way.
    static func warnings(_ pattern: Pattern, _ readings: [Reading], stops: Int = 8, from: Range<Int> = 0..<100, locked: Double?) -> [Double] {
        guard let first = readings.first?.time else { return [] }
        func date(_ time: Double) -> Date { Date(timeIntervalSince1970: time) }
        var found: [Double] = []
        for run in Truth.runs(pattern, readings) {
            guard let on = run.stops.first(where: { from.contains($0.index) && $0.time > first + 300 }), let off = run.reached(on.index + stops) else { continue }
            // Planned about four minutes before, from the countdown at the platform, as the trip screen does. Trains can be held, so
            // which one on the countdown this is follows from how many left before it, not from the minutes.
            let platform = pattern.platforms[on.index]
            guard let plan = readings.last(where: { $0.time <= on.time - 240 }), let next = plan.next[platform] else { continue }
            let before = Truth.arrivals(at: platform, in: readings).filter { $0 > plan.time && $0 < on.time }.count
            guard next.indices.contains(before) else { continue }
            let said = next[before]
            let boards = plan.time + Double(said) * 60 + 30
            let calls = (on.index...on.index + stops).map { i in
                Journey.Ride.Call(name: pattern.stations[i], code: pattern.platforms[i], coordinate: nil, time: date(boards + (pattern.minutes[i] - pattern.minutes[on.index]) * 60))
            }
            let trip = Journey(from: calls[0].name, to: calls[stops].name, steps: [.ride(.init(route: pattern.line.rawValue, sign: "", line: pattern.line, calls: calls, source: .live))],
                               leaves: date(plan.time), arrives: calls[stops].time)
            var ride = RideAlong(trip, now: date(plan.time))!, waiting = ride.reminders(now: date(plan.time)).first, last = plan.time
            for reading in readings where reading.time > plan.time {
                if let set = waiting, set.time <= date(reading.time) { break }
                if let locked, reading.time > on.time + locked { break }
                guard reading.time - last >= 17 else { continue }
                last = reading.time
                let asked = ride.platforms(at: date(last))
                ride.update(trains: reading.next.filter { asked.contains($0.key) }, vehicles: nil, now: date(last))
                waiting = ride.reminders(now: date(last)).first ?? waiting
            }
            if let waiting { found.append((off - waiting.time.timeIntervalSince1970) / 60) }
        }
        return found
    }

    static func summary(_ warnings: [Double]) -> String {
        func share(_ test: (Double) -> Bool) -> Double { 100 * Double(warnings.filter(test).count) / Double(max(1, warnings.count)) }
        return String(format: "n %4d  typical %.1f min before  tenth %.1f to %.1f  too late %.0f%%  under 30 s %.0f%%  over 4 min %.0f%%", warnings.count, Score.middle(warnings),
                      Score.middle(warnings, 0.1), Score.middle(warnings, 0.9), share { $0 <= 0 }, share { $0 < 0.5 }, share { $0 > 4 })
    }
}

final class RideReplayTests: XCTestCase {
    /// Trains that are held for two minutes, unannounced. Kept open, the app notices; locked, it is two minutes early.
    func testRemindersFollowHeldTrains() throws {
        let p = CoreTests.network.pattern("2:0")!, readings = try ReplayTests.recording(p, hold: 2).readings[p.id]!
        func check(_ locked: Double?) -> [Double] { RideReplay.warnings(p, readings, from: 8..<12, locked: locked) }
        let open = check(nil), locked = check(0)
        XCTAssertGreaterThan(open.count, 5)
        XCTAssertGreaterThan(open.min()!, 1)
        XCTAssertLessThan(open.max()!, 3.5)
        XCTAssertEqual(Score.middle(locked) - Score.middle(open), 2, accuracy: 0.7)
    }

    /// REPLAY_LOG=trains.jsonl swift test --filter testReplayRides
    func testReplayRides() throws {
        guard let path = ProcessInfo.processInfo.environment["REPLAY_LOG"] else { throw XCTSkip("Set REPLAY_LOG to a recording") }
        let network = CoreTests.network, log = try TrainLog(String(contentsOfFile: path, encoding: .utf8), network: network)
        for stops in [4, 8] {
            for (name, locked) in [("open all the way", nil), ("locked 1 min after getting on", 60), ("locked while waiting", -120)] as [(String, Double?)] {
                let all = network.patterns.flatMap { RideReplay.warnings($0, log.readings[$0.id] ?? [], stops: stops, locked: locked) }
                print("RIDE \(stops) stops, \(name): " + RideReplay.summary(all))
            }
        }
    }
}
