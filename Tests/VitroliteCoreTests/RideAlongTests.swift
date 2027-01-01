import XCTest
@testable import VitroliteCore

/// Line 1 for six stops, a two minute walk, then bus 7 for four stops. Times are minutes after 8:00.
final class RideAlongTests: XCTestCase {
    private let start = ISO8601DateFormatter().date(from: "2027-01-11T08:00:00-05:00")!
    private func at(_ minutes: Double) -> Date { start + minutes * 60 }
    private func ride(_ route: String, _ codes: [String], _ times: [Double], line: TransitLine? = nil, source: Journey.Source = .scheduled) -> Journey.Ride {
        Journey.Ride(route: route, sign: "East - \(route) Main towards Far Loop", line: line,
                     calls: zip(codes, times).map { .init(name: "Stop \($0)", code: $0, coordinate: nil, time: at($1)) }, source: source)
    }
    private func trip(first: Journey.Source = .live, second: Journey.Source = .scheduled, wait: Double = 4) -> Journey {
        let train = ride("1", ["a", "b", "c", "d", "e", "f"], [5, 7, 9, 11, 13, 15], line: .one, source: first)
        let bus = ride("7", ["p", "q", "r", "s"], [17 + wait, 19 + wait, 20 + wait, 20.5 + wait], source: second)
        func walk(_ minutes: Double) -> Journey.Step { .walk(.init(from: "x", to: "y", metres: 100, seconds: minutes * 60, path: [])) }
        return Journey(from: "Home", to: "Work", steps: [walk(4), .ride(train), walk(2), .ride(bus), walk(3)], leaves: at(0), arrives: at(23.5 + wait))
    }
    private func along(_ trip: Journey? = nil) -> RideAlong { RideAlong(trip ?? self.trip(), now: start)! }
    private func bus(_ calls: (String, Double)..., number: String = "88") -> SurfaceTrip { SurfaceTrip(route: "7", vehicle: number, calls: calls.map { ($0.0, at($0.1)) }) }
    private func minutes(_ dates: [Date]) -> [Double] { dates.map { ($0.timeIntervalSince(start) / 6).rounded() / 10 } }

    func testStagesOfATrip() {
        let r = along()
        XCTAssertEqual(r.stage(at: at(1)), .toBoard(0))
        XCTAssertEqual(r.stage(at: at(6)), .riding(0, next: 1))
        XCTAssertEqual(r.stage(at: at(14)), .riding(0, next: 5))
        XCTAssertEqual(r.stage(at: at(16)), .toBoard(1))
        XCTAssertEqual(r.stage(at: at(22)), .riding(1, next: 1))
        XCTAssertEqual(r.stage(at: at(26)), .walking)
        XCTAssertEqual(r.stage(at: at(28)), .over)
        XCTAssertNil(RideAlong(Journey(from: "a", to: "b", steps: [.walk(.init(from: "a", to: "b", metres: 5, seconds: 5, path: []))], leaves: start, arrives: start), now: start))
    }

    func testRemindersComeOneStopBeforeAndNeverTwice() {
        var r = along()
        let first = r.reminders(now: at(0))
        XCTAssertEqual(first.map(\.id), ["ride-0", "ride-1"])
        // Bus stops r and s are half a minute apart, which is too short a warning.
        XCTAssertEqual(minutes(first.map(\.time)), [13, 22.5])
        XCTAssertEqual(first[0].title, "Get off at Stop f")
        XCTAssertTrue(first[0].body.hasPrefix("It should be the next stop, at about"), first[0].body)
        XCTAssertTrue(first[0].body.contains("Then take 7 toward Far Loop from Stop p. Live times from"), first[0].body)
        XCTAssertTrue(first[1].body.hasPrefix("It should be about 2 min away"), first[1].body)
        XCTAssertTrue(first[1].body.contains("walk to Work. Scheduled, not live."), first[1].body)
        XCTAssertEqual(r.reminders(now: at(13.1)).map(\.id), ["ride-1"], "the first has gone off")
        XCTAssertEqual(r.reminders(now: at(14)).map(\.id), ["ride-1"])
        // Started late: the stop is already near, so it goes off at once.
        var late = along()
        XCTAssertEqual(late.reminders(now: at(14))[0].time, at(14) + 1)
    }

    func testAOneStopRideRemindsAtTheStart() {
        let short = Journey(from: "a", to: "b", steps: [.ride(ride("7", ["p", "q"], [5, 6]))], leaves: at(4), arrives: at(6))
        var r = along(short)
        XCTAssertEqual(r.reminders(now: start).map(\.time), [at(5)])
    }

    func testFollowsALateTrainBeforeAndAfterGettingOn() {
        var r = along()
        XCTAssertEqual(r.platforms(at: at(1)), ["a", "b", "c"])
        // First look in over a minute, so its time is taken as it is: due at 6.5. Another follows at 9.5.
        r.update(trains: ["a": [5, 8]], vehicles: nil, now: at(1))
        XCTAssertEqual(minutes(r.legs[0].times), [6.5, 8.5, 10.5, 12.5, 14.5, 16.5])
        XCTAssertEqual(r.stage(at: at(6)), .toBoard(0), "still coming")
        // The countdown jumps from 0 to 3, so the train left between the two checks.
        r.update(trains: ["a": [0, 3], "b": [2, 6]], vehicles: nil, now: at(6.6))
        r.update(trains: ["a": [3, 9], "b": [2, 5]], vehicles: nil, now: at(7))
        XCTAssertEqual(minutes(r.legs[0].times), [6.8, 8.8, 10.8, 12.8, 14.8, 16.8])
        XCTAssertEqual(r.stage(at: at(7)), .riding(0, next: 1))
        XCTAssertEqual(r.platforms(at: at(7)), ["b", "c", "d"])
        XCTAssertEqual(minutes([r.reminders(now: at(7))[0].time]), [14.8])
        XCTAssertEqual(r.tracking(0), .seen(at(7)))
    }

    func testATrainAheadOrBehindIsNotOurs() {
        var r = along()
        r.update(trains: ["a": [0, 3], "b": [1, 5], "c": [0, 3, 7]], vehicles: nil, now: at(5))
        // The train in front leaves c, and the one behind is at a. Neither moves ours, due at c at 8.5.
        r.update(trains: ["a": [2, 9], "b": [1, 5], "c": [3, 6]], vehicles: nil, now: at(5.4))
        XCTAssertEqual(minutes(r.legs[0].times)[2], 8.6)
    }

    func testSaysWhenTheTrainIsLost() {
        var r = along()
        r.update(trains: ["b": [2], "c": [4], "d": [6]], vehicles: nil, now: at(6))
        let before = r.legs[0].times
        // No answer, no trains, and only trains much too far away.
        r.update(trains: [:], vehicles: nil, now: at(6.4))
        r.update(trains: ["b": [], "c": [], "d": []], vehicles: nil, now: at(6.7))
        XCTAssertEqual(r.tracking(0), .seen(at(6)), "one or two misses are normal")
        r.update(trains: ["b": [6], "c": [8], "d": [10]], vehicles: nil, now: at(7))
        XCTAssertEqual(r.tracking(0), .lost(at(6)))
        XCTAssertEqual(r.legs[0].times, before, "it never jumps to another train")
        XCTAssertTrue(r.source(0).hasPrefix("Lost the train at"))
        r.update(trains: ["b": [1], "c": [3], "d": [5]], vehicles: nil, now: at(7.4))
        XCTAssertEqual(r.tracking(0), .seen(at(7.4)))
    }

    func testALateArrivalTakesTheNextBus() {
        var r = along(trip(wait: 1)) // the bus leaves at 18, and they get there at 17
        r.update(trains: ["a": [4]], vehicles: [bus(("p", 18.5), ("q", 20), number: "1"), bus(("p", 30), ("q", 32), number: "2")], now: at(2.5)) // train due at 7
        XCTAssertEqual(r.stage(at: at(18)), .toBoard(1))
        XCTAssertEqual(r.legs[1].vehicle, "2", "the first bus leaves at 18.5, and they get there at 19")
        XCTAssertEqual(minutes(r.legs[1].times), [30, 32, 33, 33.5], "planned running times after the last prediction")
        // Without live buses it says that the connection may be missed, and does not promise a time to get off.
        var blind = along(trip(wait: 1))
        blind.update(trains: ["a": [4]], vehicles: nil, now: at(2.5))
        XCTAssertEqual(blind.stage(at: at(18)), .missed(1))
        XCTAssertEqual(blind.reminders(now: at(18)), [])
        XCTAssertEqual(blind.stage(at: at(40)), .missed(1), "it does not count as done")
        XCTAssertEqual(blind.glance(at: at(18))?.now.title, "Plan again from Stop p")
    }

    func testFollowsOneBus() {
        var r = along()
        r.update(trains: [:], vehicles: [bus(("p", 22), ("r", 25))], now: at(16))
        XCTAssertEqual(minutes(r.legs[1].times), [22, 23.5, 25, 25.5], "stop q is left out of the feed")
        // On board. Another bus is closer to the old times, and is not ours.
        r.update(trains: [:], vehicles: [bus(("q", 23.5), ("r", 25), ("s", 25.5), number: "9"), bus(("q", 26), ("r", 28), ("s", 29))], now: at(23))
        XCTAssertEqual(minutes(r.legs[1].times), [22, 26, 28, 29])
        XCTAssertEqual(r.stage(at: at(23)), .riding(1, next: 1))
        // It is early at the end, and only lists stops after theirs.
        r.update(trains: [:], vehicles: [bus(("z", 29))], now: at(27.5))
        XCTAssertEqual(r.stage(at: at(27.5)), .walking)
    }

    func testIgnoresABusThatTurnsOff() {
        var r = along()
        r.update(trains: [:], vehicles: [bus(("p", 20), ("other", 21), ("s", 25))], now: at(16))
        XCTAssertNil(r.legs[1].vehicle)
        XCTAssertEqual(r.tracking(1), .scheduled)
    }

    func testThePersonCanPutItRight() {
        var r = along()
        _ = r.reminders(now: at(13)) // goes off
        r.left(0, of: 0, now: at(14)) // but they only got on now
        XCTAssertEqual(minutes(r.legs[0].times), [14, 16, 18, 20, 22, 24])
        XCTAssertEqual(r.tracking(0), .told(at(14)))
        XCTAssertEqual(r.reminders(now: at(14))[0].time, at(22))
        r.update(trains: ["b": [2], "c": [4], "d": [6]], vehicles: nil, now: at(14))
        XCTAssertEqual(r.tracking(0), .seen(at(14)))
        // Already on the bus, whatever the app thinks of the train.
        r.left(1, of: 1, now: at(20))
        XCTAssertEqual(r.stage(at: at(20.1)), .riding(1, next: 2))
        XCTAssertEqual(minutes(Array(r.legs[1].times[1...])), [20, 21, 21.5])
    }

    func testUsualWaitsMoveWithTheTripBeforeThem() {
        var r = along(trip(second: .average))
        r.update(trains: ["a": [4]], vehicles: nil, now: at(2.5)) // 2 minutes late
        XCTAssertEqual(minutes(r.legs[1].times), [23, 25, 26, 26.5])
        XCTAssertEqual(r.source(1), "Estimated from usual times, not live")
    }

    func testTheLockScreenStaysTrueWithoutTheApp() throws {
        let r = along()
        let waiting = try XCTUnwrap(r.glance(at: at(1)))
        XCTAssertEqual([waiting.now.title, waiting.later?.title], ["Get on at Stop a", "Get off at Stop f"])
        XCTAssertEqual(waiting.turns, at(5), "it changes by itself when the train leaves")
        let riding = try XCTUnwrap(r.glance(at: at(6)))
        XCTAssertEqual([riding.now.title, riding.later?.title], ["Get off at Stop f", "Get off soon: Stop f"])
        XCTAssertEqual(riding.turns, at(13))
        XCTAssertEqual(riding.number, "1")
        XCTAssertNil(r.glance(at: at(26)))
        XCTAssertLessThan(try JSONEncoder().encode(riding).count, 4096, "Apple's limit")
    }

    func testSurvivesARestart() throws {
        var r = along()
        r.update(trains: ["a": [5]], vehicles: nil, now: at(1))
        XCTAssertEqual(try JSONDecoder().decode(RideAlong.self, from: JSONEncoder().encode(r)), r)
    }

    func testAsksTheTTCForItsOwnPlatformsOnly() async throws {
        let network = CoreTests.network, line = network.pattern("4:0")!
        let calls = line.platforms.indices.map { Journey.Ride.Call(name: line.stations[$0], code: line.platforms[$0], coordinate: nil, time: Date() + Double($0 * 120 - 60)) }
        let trip = Journey(from: "a", to: "b", steps: [.ride(.init(route: "4", sign: "x", line: .four, calls: calls, source: .live))], leaves: Date() - 60, arrives: Date() + 600)
        let client = TransitClient(network: network, stops: [], lines: .allLive) { url in
            XCTAssertEqual(url.lastPathComponent.split(separator: "|").map(String.init).sorted(), line.platforms[1...3].sorted())
            return try JSONEncoder().encode(line.platforms[1...3].map { ["stopCode": $0, "nextTrains": "1, 9"] })
        }
        let answer = await client.sightings(for: RideAlong(trip, now: Date())!)
        XCTAssertEqual(answer.trains, Dictionary(uniqueKeysWithValues: line.platforms[1...3].map { ($0, [1, 9]) }))
        XCTAssertNil(answer.vehicles)
    }
}
