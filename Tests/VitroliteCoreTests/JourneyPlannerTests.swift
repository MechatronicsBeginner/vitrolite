import XCTest
@testable import VitroliteCore

/// A made-up town on a grid, so that every time here can be checked by hand. Stops a, b and c are 2 km apart along one street.
final class JourneyPlannerTests: XCTestCase {
    private static func stop(_ code: String, _ x: Double, _ y: Double = 0, _ name: String? = nil) -> Stop {
        Stop(code: code, name: name ?? "Stop \(code)", coordinate: Coordinate(lat: 43.9 + y / 111_195, lon: -79.2 + x / 80_120))
    }
    private let stops = [stop("1", 0), stop("2", 2000), stop("3", 4000), stop("4", 2000, 50), stop("5", 2000, 3000), stop("6", 4000, 20, "Kennedy Station at Bus Bay 1")]
    private let morning = ISO8601DateFormatter().date(from: "2027-01-11T08:00:00-05:00")!
    private func at(_ minutes: Double) -> Date { morning + minutes * 60 }

    private func pattern(_ route: String, _ stops: [Int], _ run: [Int], _ starts: [Int], sign: String = "East - 7 Main towards Far Loop", access: Int = 1) -> [String: Any] {
        ["route": route, "kind": 3, "way": 0, "sign": sign, "access": access, "stops": zip(stops, [0] + stops).map { $0 - $1 }, "runs": [run],
         "trips": ["week": zip(starts, [0] + starts).flatMap { [$0 - $1, 0] }]]
    }
    /// Starts are minutes after 08:00.
    private func planner(_ patterns: [[String: Any]], access: String = "111111") throws -> JourneyPlanner {
        let period: [String: Any] = ["from": "20270103", "to": "20270213", "published": "x", "stops": ["1", "2", "3", "4", "5", "6"], "access": access, "patterns": patterns,
                                     "services": ["week": ["days": "1111100", "from": "20270103", "to": "20270213", "add": [], "drop": []] as [String: Any]]]
        let table = try TripTable(checking: JSONSerialization.data(withJSONObject: ["periods": [period]]), now: morning)
        return JourneyPlanner(network: CoreTests.network) { table }
    }
    private func clock(_ minutes: Int...) -> [Int] { minutes.map { 8 * 3600 + $0 * 60 } }
    private func find(_ planner: JourneyPlanner, _ from: Int, _ to: Int, at minutes: Double = 0, stepFree: Bool = false, outages: Set<String> = [], live: LiveTimes? = nil) async throws -> [JourneyPlanner.Option] {
        guard case .found(let options, let avoided) = await planner.plan(from: .stop(stops[from]), to: .stop(stops[to]), stops: stops, at: at(minutes), stepFree: stepFree, outages: outages, live: live)
        else { XCTFail("no answer"); return [] }
        self.avoided = avoided
        return options
    }
    private var avoided: [String] = []
    private func bus(_ calls: (String, Double)..., route: String = "7") -> SurfaceTrip { SurfaceTrip(route: route, vehicle: "1", calls: calls.map { ($0.0, at($0.1)) }) }

    func testATripWithAChange() async throws {
        // Route 7 along the street, then route 8 north from a stop 50 metres away.
        let p = try planner([pattern("7", [0, 1, 2], [300, 300], clock(5, 10, 15, 25)), pattern("8", [3, 4], [600], clock(12, 30))])
        let options = try await find(p, 0, 4)
        XCTAssertEqual(options.map(\.label), ["Earliest Arrival, Fewest Transfers"])
        let trip = options[0].journey
        XCTAssertEqual(trip.rides.map(\.route), ["7", "8"])
        XCTAssertEqual(trip.rides[1].from.time, at(30), "two minutes is not enough to change at 8:12")
        XCTAssertEqual(trip.rides[0].from.time, at(15), "the 8:25 bus would leave no time to spare, and the 8:05 only a longer wait")
        XCTAssertEqual([trip.leaves, trip.arrives], [at(14), at(40)])
        XCTAssertEqual(trip.walks.count, 1)
        XCTAssertEqual(trip.metresWalked, 65, accuracy: 1)
        XCTAssertEqual(trip.wait(before: trip.rides[1]), 9, accuracy: 1)
    }

    func testALateBusReplacesItsScheduledTime() async throws {
        let p = try planner([pattern("7", [0, 1, 2], [300, 300], clock(5, 20, 35))])
        let scheduled = try await find(p, 0, 2, live: LiveTimes())
        XCTAssertEqual(scheduled[0].journey.rides[0].source, .scheduled, "no live time for it, so it says so")
        XCTAssertEqual(scheduled[0].journey.arrives, at(15))
        // The 8:05 is nine minutes late. The feed looks no further than stop 2.
        let late = try await find(p, 0, 2, live: LiveTimes(trips: [bus(("1", 14), ("2", 20))]))
        XCTAssertEqual(late[0].journey.rides[0].source, .live)
        XCTAssertEqual(late[0].journey.rides[0].calls.map(\.time), [at(14), at(20), at(25)])
        // Someone who starts at 8:16 has missed it, and takes the next one in the timetable.
        let missed = try await find(p, 0, 2, at: 16, live: LiveTimes(trips: [bus(("1", 14), ("2", 20))]))
        XCTAssertEqual(missed[0].journey.rides[0].from.time, at(20))
        XCTAssertEqual(missed[0].journey.rides[0].source, .scheduled)
    }

    func testLiveTimesNeverReachTheSecondRide() async throws {
        let p = try planner([pattern("7", [0, 1], [300], clock(5)), pattern("8", [3, 4], [600], clock(20))])
        let trip = try await find(p, 0, 4, live: LiveTimes(trips: [bus(("1", 6), ("2", 11)), bus(("4", 15), ("5", 25), route: "8")]))[0].journey
        XCTAssertEqual(trip.rides.map(\.source), [.live, .scheduled])
        XCTAssertEqual(trip.arrives, at(30))
    }

    func testSaysWhenTheBranchIsNotKnown() async throws {
        // 7A turns north after stop 2, and 7B goes on to stop 3.
        let p = try planner([pattern("7", [0, 1, 4], [300, 300], clock(5), sign: "East - 7A Main towards North"), pattern("7", [0, 1, 2], [300, 300], clock(9), sign: "East - 7B Main towards Far Loop")])
        let live = LiveTimes(trips: [bus(("1", 10), ("2", 15))])
        let far = try await find(p, 0, 2, live: live)[0].journey.rides[0]
        XCTAssertEqual([far.number, far.toward], ["7B", "Far Loop"])
        XCTAssertTrue(far.branchUnclear)
        let near = try await find(p, 0, 1, live: live)[0].journey.rides[0]
        XCTAssertFalse(near.branchUnclear, "both branches go there")
    }

    private func arrive(_ planner: JourneyPlanner, _ from: Int, _ to: Int, by minutes: Double, now: Double = -60, live: LiveTimes? = nil) async -> [JourneyPlanner.Option] {
        guard case .found(let options, _) = await planner.plan(from: .stop(stops[from]), to: .stop(stops[to]), stops: stops, at: at(now), arriveBy: at(minutes), live: live) else { return [] }
        return options
    }

    func testArriveByLeavesAsLateAsItCan() async throws {
        // Buses at 8:05, 8:20 and 8:35 take ten minutes to stop 3.
        let p = try planner([pattern("7", [0, 1, 2], [300, 300], clock(5, 20, 35))])
        let some = await arrive(p, 0, 2, by: 40), exact = await arrive(p, 0, 2, by: 45), early = await arrive(p, 0, 2, by: 14)
        XCTAssertEqual(some.map(\.journey.rides[0].from.time), [at(20)])
        XCTAssertEqual(some[0].label, "Latest Departure, Fewest Transfers")
        XCTAssertEqual([some[0].journey.leaves, some[0].journey.arrives], [at(19), at(30)])
        XCTAssertEqual(exact[0].journey.arrives, at(45), "arriving on the minute is in time")
        XCTAssertEqual(early.count, 0)
        let tooLate = await arrive(p, 0, 2, by: 30, now: 21), past = await arrive(p, 0, 2, by: 30, now: 31)
        XCTAssertEqual([tooLate.count, past.count], [0, 0], "the 8:20 has gone")
    }

    func testArriveByOffersFewerTransfers() async throws {
        // Two quick buses leave at 8:20, and a slow one that goes all the way at 8:00.
        let p = try planner([pattern("7", [0, 1], [300], clock(20)), pattern("8", [3, 4], [300], clock(30)), pattern("9", [0, 4], [1800], clock(-20, 0))])
        let options = await arrive(p, 0, 4, by: 40)
        XCTAssertEqual(options.map(\.label), ["Latest Departure", "Fewest Transfers"])
        XCTAssertEqual(options.map { $0.journey.rides.map(\.route) }, [["7", "8"], ["9"]])
        XCTAssertEqual(options[1].journey.rides[0].from.time, at(0), "not the one before")
    }

    func testSiriSaysTheLastTripThatMakesIt() async throws {
        // Two ways to stop 5. The order they are listed in must not decide.
        let p = try planner([pattern("7", [0, 1], [300], clock(20)), pattern("8", [3, 4], [300], clock(30)), pattern("9", [0, 4], [1800], clock(-20, 0))])
        let options = await arrive(p, 0, 4, by: 40)
        XCTAssertEqual(JourneyPlanner.best(options.reversed(), arriveBy: at(40))?.rides.map(\.route), ["7", "8"], "leaves latest")
        XCTAssertEqual(JourneyPlanner.best(options)?.rides.map(\.route), ["9"], "arrives first")
        XCTAssertNil(JourneyPlanner.best([], arriveBy: at(40)))
        XCTAssertEqual(Spoken.noTrip(to: "Pape", by: at(40), stepFree: true), "No step-free trip gets to Pape by \(Clock.text(at(40))).")
        XCTAssertEqual(Spoken.noTrip(to: "Pape", by: nil, stepFree: false), "No trip to Pape was found in the next 6 hours.")
    }

    func testArriveByUsesLiveTimesOnlyNearNow() async throws {
        let p = try planner([pattern("7", [0, 1, 2], [300, 300], clock(5, 20, 35))])
        // The 8:20 runs nine minutes late, so it no longer makes 8:35.
        let late = LiveTimes(trips: [bus(("1", 5), ("3", 15)), bus(("1", 29), ("3", 39))])
        let options = await arrive(p, 0, 2, by: 35, now: 0, live: late)
        XCTAssertEqual(options[0].journey.rides[0].from.time, at(5))
        XCTAssertEqual(options[0].journey.rides[0].source, .live)
    }

    /// The same trip, started from the time that Arrive By found, gets there. Started two minutes later, it does not.
    func testArriveByMatchesTheForwardSearch() async throws {
        let p = JourneyPlanner(network: CoreTests.network) { TripSearchTests.table }
        let from = TripEnd(kind: .address, name: "High Park", coordinate: Coordinate(lat: 43.6465, lon: -79.4637))
        let to = TripEnd(kind: .address, name: "Leslieville", coordinate: Coordinate(lat: 43.6626, lon: -79.3357))
        for hour in [9.5, 26.5] {
            let deadline = TripSearchTests.time(day: 8, hour), began = Date()
            guard case .found(let options, _) = await p.plan(from: from, to: to, stops: CoreTests.stops, at: deadline - 8 * 3600, arriveBy: deadline) else { return XCTFail() }
            print("ARRIVE \(Int(Date().timeIntervalSince(began) * 1000)) ms")
            let best = try XCTUnwrap(options.first).journey
            XCTAssertTrue(options.allSatisfy { $0.journey.arrives <= deadline && $0.journey.leaves <= best.leaves + 60 })
            func soonest(_ start: Date) async -> Date? {
                guard case .found(let found, _) = await p.plan(from: from, to: to, stops: CoreTests.stops, at: start) else { return nil }
                return found.map(\.journey.arrives).min()
            }
            let same = await soonest(best.leaves), later = await soonest(best.leaves + 120)
            XCTAssertLessThanOrEqual(try XCTUnwrap(same), deadline + 60)
            XCTAssertGreaterThan(try XCTUnwrap(later), deadline)
        }
    }

    func testStepFreeNeedsTheStopAndTheVehicle() async throws {
        func arrives(_ route: String, _ stops: String, _ access: Int) async throws -> Date? {
            try await find(planner([pattern(route, [0, 1, 2], [300, 300], clock(5), access: access)], access: stops), 0, 2, stepFree: true).first?.journey.arrives
        }
        let fine = try await arrives("7", "111111", 1), ridesThrough = try await arrives("7", "121111", 1)
        XCTAssertEqual([fine, ridesThrough], [at(15), at(15)])
        // The City marks every streetcar as not accessible, and the TTC says they all are.
        let streetcar = try await arrives("504", "111111", 2)
        XCTAssertEqual(streetcar, at(15))
        for (route, marks, access) in [("7", "111111", 2), ("7", "112111", 1), ("504", "112111", 2), ("7", "110111", 1)] {
            let none = try await arrives(route, marks, access)
            XCTAssertNil(none, "\(route) \(marks) \(access)")
        }
    }

    func testAnElevatorOutageRulesOutTheStationAndNamesIt() async throws {
        let p = try planner([pattern("7", [0, 5], [300], clock(5)), pattern("9", [0, 2], [1200], clock(5))])
        let usual = try await find(p, 0, 2, stepFree: true)
        XCTAssertEqual(usual[0].journey.rides[0].route, "7", "by the station's bus bay, next to stop 3")
        XCTAssertEqual(avoided, [])
        let out = try await find(p, 0, 2, stepFree: true, outages: ["Kennedy", "Union"])
        XCTAssertEqual(out.map { $0.journey.rides[0].route }, ["9"])
        XCTAssertEqual(avoided, ["Kennedy"], "Union was never on the way")
        let others = try await find(p, 0, 2, outages: ["Kennedy"])
        XCTAssertEqual(others[0].journey.rides[0].route, "7")
    }

    func testAShortTripIsWalked() async throws {
        let p = try planner([pattern("7", [0, 1, 2], [300, 300], clock(40))])
        let near = TripEnd(kind: .address, name: "Home", coordinate: Self.stop("", 2000, 700).coordinate)
        guard case .found(let options, _) = await p.plan(from: near, to: .stop(stops[1]), stops: stops, at: morning) else { return XCTFail() }
        XCTAssertEqual(options.map(\.label), ["Walk"])
        XCTAssertEqual(options[0].journey.metresWalked, 910, accuracy: 2)
        XCTAssertEqual(options[0].journey.minutes, 12, accuracy: 0.5)
    }

    func testDaysTheTimetableDoesNotCover() async throws {
        let p = try planner([pattern("7", [0, 1], [300], clock(5))])
        func starts(_ time: String) async -> Date?? {
            let answer = await p.plan(from: .stop(stops[0]), to: .stop(stops[1]), stops: stops, at: ISO8601DateFormatter().date(from: time)!)
            if case .notCovered(let starts) = answer { return .some(starts) }
            return nil
        }
        let first = Timetable.date("20270103")
        let before = await starts("2027-01-01T12:00:00-05:00"), firstNight = await starts("2027-01-03T02:00:00-05:00")
        XCTAssertEqual(before, .some(first))
        XCTAssertEqual(firstNight, .some(first), "last night's buses are in the old timetable, so the first bus here is not the next one")
        let after = await starts("2027-03-01T12:00:00-05:00"), covered = await starts("2027-01-03T06:00:00-05:00")
        XCTAssertEqual(after, .some(nil))
        XCTAssertNil(covered)
    }

    /// The client hands over the feed's buses with pole numbers, and keeps "no answer" apart from "no trains".
    func testLiveTimesFromTheClient() async throws {
        let network = CoreTests.network, platform = network.pattern("1:0")!.platforms[0]
        let down = TransitClient(network: network, stops: CoreTests.stops, lines: .allLive, cooldown: 0, retry: 0) { _ in throw URLError(.timedOut) }
        let silent = await down.liveTimes(near: ["Finch"])
        XCTAssertNil(silent.trips)
        XCTAssertNil(silent.trains)
        let answers = TransitClient(network: network, stops: CoreTests.stops, lines: .allLive) { url in
            guard url.host == "ntas.ttc.ca" else { throw URLError(.timedOut) }
            return Data(#"[{"line":"1","nextTrains":"","stopCode":"\#(platform)"}]"#.utf8)
        }
        let quiet = await answers.liveTimes(near: [network.pattern("1:0")!.stations[0]])
        XCTAssertEqual(quiet.trains?[platform], [])
    }

    func testBusNumbersAreReadable() { XCTAssertGreaterThanOrEqual(Contrast.ratio(Contrast.bus, 0xFFFFFF), 4.5) }

    // MARK: The real timetable

    private func real(_ from: TripEnd, _ to: TripEnd, _ hour: Double, live: LiveTimes? = nil) async -> [Journey] {
        let p = JourneyPlanner(network: CoreTests.network) { TripSearchTests.table }
        guard case .found(let options, _) = await p.plan(from: from, to: to, stops: CoreTests.stops, at: TripSearchTests.time(day: 8, hour), live: live) else { return [] }
        return options.map(\.journey)
    }

    func testNightTripsUseBlueNightRoutes() async throws {
        let trips = await real(.station("Finch", in: CoreTests.network), .station("Union", in: CoreTests.network), 27)
        XCTAssertFalse(trips.isEmpty)
        for ride in trips.flatMap(\.rides) { XCTAssertTrue((300...399).contains(Int(ride.route) ?? 0), "\(ride.route) at 3 a.m.") }
        XCTAssertLessThan(trips[0].minutes, 150)
    }

    func testLiveTrainsReplaceTheTimetable() async throws {
        let finch = TripEnd.station("Finch", in: CoreTests.network), union = TripEnd.station("Union", in: CoreTests.network)
        let platform = try XCTUnwrap(CoreTests.network.patterns.first { $0.stations.first == "Finch" }).platforms[0]
        let trip = await real(finch, union, 12, live: LiveTimes(trains: [platform: [9, 14]]))[0], first = trip.rides[0]
        XCTAssertEqual(first.route, "1")
        XCTAssertEqual(first.source, .live)
        XCTAssertEqual(first.from.time, TripSearchTests.time(day: 8, 12) + 9.5 * 60)
        // It answered with no trains, so none is promised for the next 20 minutes.
        let none = await real(finch, union, 12, live: LiveTimes(trains: [platform: []]))
        for ride in none.compactMap(\.rides.first) where ride.route == "1" && ride.from.name == "Finch" {
            XCTAssertGreaterThan(ride.from.time, TripSearchTests.time(day: 8, 12) + 20 * 60)
        }
    }

    func testWorksWithoutATimetable() {
        let trip = TripPlanner(network: CoreTests.network).trip(from: "Union", to: "Kennedy")!
        let journey = Journey(trip, leaving: morning, liveStart: false, network: CoreTests.network)
        XCTAssertEqual(journey.minutes, trip.minutes, accuracy: 0.01)
        XCTAssertEqual(journey.rides.map(\.source), trip.legs.map { _ in .average })
        XCTAssertEqual(journey.rides.last?.to.name, "Kennedy")
    }
}
