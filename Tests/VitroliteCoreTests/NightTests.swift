import XCTest
@testable import VitroliteCore

final class NightTests: XCTestCase {
    static let night = try! NightNetwork(json: CoreTests.resource("night.json"), stops: CoreTests.stops)
    private let timetable = try! JSONDecoder().decode(Timetable.self, from: CoreTests.resource("timetable.json"))
    private func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private var everywhere: [(pattern: String, index: Int?)] { CoreTests.network.patterns.map { ($0.id, nil) } }

    func testAFailedFeedIsNeverAClosedSubway() {
        let opening = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(SubwayState(live: [nil, nil], hours: .closed(until: opening)), .failed(closedUntil: opening))
        XCTAssertEqual(SubwayState(live: [nil, nil], hours: .open), .failed(closedUntil: nil))
        XCTAssertEqual(SubwayState(live: [nil], hours: nil), .failed(closedUntil: nil))
        XCTAssertFalse(SubwayState.failed(closedUntil: nil).offersNightBuses)
    }

    func testClosedNeedsBothTheLiveAnswerAndTheTimetable() {
        let opening = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(SubwayState(live: [[], []], hours: .closed(until: opening)), .closed(until: opening))
        XCTAssertEqual(SubwayState(live: [[], [170, 180]], hours: .closed(until: opening)), .closed(until: opening), "the morning's first train")
        XCTAssertEqual(SubwayState(live: [[], [4]], hours: .closed(until: opening)), .running, "a last train running late")
        XCTAssertEqual(SubwayState(live: [[], []], hours: .open), .missing)
        XCTAssertEqual(SubwayState(live: [[], []], hours: nil), .noTrains)
        XCTAssertFalse(SubwayState.missing.offersNightBuses)
    }

    func testTheBundledTimetableClosesOvernight() throws {
        let weekday = try XCTUnwrap(timetable.hours(everywhere, at: at("2027-01-05T03:30:00-05:00")))
        guard case .closed(let opening) = weekday else { return XCTFail("open at 3:30 a.m.") }
        XCTAssertTrue((at("2027-01-05T04:30:00-05:00")...at("2027-01-05T06:30:00-05:00")).contains(opening), "\(opening)")
        // Sunday trains start about two hours later.
        guard case .closed(let sunday)? = timetable.hours(everywhere, at: at("2027-01-10T06:45:00-05:00")) else { return XCTFail("open on Sunday at 6:45 a.m.") }
        XCTAssertTrue((at("2027-01-10T07:00:00-05:00")...at("2027-01-10T08:30:00-05:00")).contains(sunday), "\(sunday)")
        for open in ["2027-01-05T12:00:00-05:00", "2027-01-05T23:30:00-05:00", "2027-01-06T00:45:00-05:00"] {
            XCTAssertEqual(timetable.hours(everywhere, at: at(open)), .open, open)
        }
        for unknown in ["2027-01-02T03:30:00-05:00", "2027-02-14T03:30:00-05:00", "2027-03-01T12:00:00-05:00"] {
            XCTAssertNil(timetable.hours(everywhere, at: at(unknown)), unknown)
        }
    }

    /// Every route on the TTC's Blue Night Network map of 10 December 2026, with both directions.
    func testBundledNightRoutes() {
        XCTAssertEqual(Self.night.routes.count, 35)
        XCTAssertEqual(Self.night.routes.first, "300")
        for (name, place) in CoreTests.network.stations {
            let options = Self.night.options(near: place)
            XCTAssertEqual(options.isEmpty, name == "Vaughan Metropolitan Centre", "\(name)")
        }
        let kennedy = Self.night.options(near: CoreTests.network.stations["Kennedy"]!).map(\.route)
        for route in ["300", "334", "343", "386"] { XCTAssertTrue(kennedy.contains(route), route) }
    }

    /// The nearest stop can be out of use, and a day bus at the same stop is not a night bus.
    func testLiveTimesComeFromTheNearestStopInUse() async throws {
        let now = Date(timeIntervalSince1970: 1_798_784_100), here = CoreTests.network.stations["Spadina"]!
        let option = try XCTUnwrap(Self.night.options(near: here).first { $0.stops.count > 1 })
        let used = option.stops[1]
        let served = StopTimes(ids: .new, byStop: [
            option.stops[0].stop.feedID(.new)!: [Arrival(route: "510", time: now.addingTimeInterval(60), vehicle: "1")],
            used.stop.feedID(.new)!: [5, 35].map { Arrival(route: option.route, time: now.addingTimeInterval($0 * 60 + 5), vehicle: "2") },
        ])
        let found = option.live(now: now) { served.byStop[$0.feedID(.new)!] ?? [] }
        XCTAssertEqual(found, NightTimes(place: used, minutes: [5, 35]))
        XCTAssertNil(option.live(now: now) { _ in [] })
    }
}
