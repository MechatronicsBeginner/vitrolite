import XCTest
@testable import VitroliteCore

final class TripLookTests: XCTestCase {
    private let eight = ISO8601DateFormatter().date(from: "2027-01-11T08:00:00-05:00")!
    private func at(_ minutes: Double) -> Date { eight + minutes * 60 }
    private func ride(_ route: String, _ from: String, _ on: Double, _ off: Double, line: TransitLine? = nil, source: Journey.Source = .scheduled) -> Journey.Ride {
        let calls = [Journey.Ride.Call(name: from, code: "1", coordinate: nil, time: at(on)), .init(name: "End", code: "2", coordinate: nil, time: at(off))]
        return Journey.Ride(route: route, sign: "South - \(route) Somewhere", line: line, calls: calls, source: source)
    }
    private func walk(_ minutes: Double) -> Journey.Step { .walk(.init(from: "a", to: "b", metres: 80 * minutes, seconds: minutes * 60, path: [])) }
    /// Walk 17 min, Line 2 from 8:18 to 8:41, walk 2 min, then a bus at 8:49 for 11 min, and walk 7 min.
    private var trip: Journey {
        Journey(from: "High Park", to: "Leslieville", steps: [walk(17), .ride(ride("2", "High Park", 18, 41, line: .two)), walk(2), .ride(ride("72", "Pape Station at Bus Bay 1", 49, 60)), walk(7)],
                leaves: eight, arrives: at(67))
    }

    func testWaitsAreTheirOwnLegs() {
        let legs = trip.legs
        XCTAssertEqual(legs.map(\.minutes), [17, 23, 2, 6, 11, 7], "no line for the one spare minute at the start")
        XCTAssertEqual(legs[3], .wait(minutes: 6, before: trip.rides[1]))
        XCTAssertEqual(trip.transferText, "1 transfer, 6 min wait")
        XCTAssertEqual(trip.minutesWalked, 26)
        let long = Journey(from: "", to: "", steps: trip.steps + [.ride(ride("504", "Queen St", 70, 80))], leaves: eight, arrives: at(80))
        XCTAssertEqual(long.transferText, "2 transfers, waits of 6 and 3 min")
    }

    func testBaysComeFromTheStopName() {
        for (name, bay) in [("Pape Station at Bus Bay 1", "Bus Bay 1"), ("Finch Station Bus Bay 12", "Bus Bay 12"), ("Union Station Streetcar Platform", "Streetcar Platform"),
                            ("250 Carlaw Ave", nil), ("Pape Station", nil), ("Station Rd at Bay St", nil), ("Exhibition Station North Side", nil)] {
            XCTAssertEqual(ride("72", name, 0, 1).bay, bay, name)
        }
        XCTAssertNil(ride("2", "Pape Station at Bus Bay 1", 0, 1, line: .two).bay)
    }

    func testOnlyLiveTimesCountDown() {
        XCTAssertNil(ride("2", "a", 12, 20).countdown(at: eight))
        let live = ride("2", "a", 12, 20, source: .live)
        XCTAssertEqual([0, 11.5, 13, -60].map { live.countdown(at: at($0)) }, ["in 12 min", "now", "has left", nil])
    }

    func testAlertsThatTouchATrip() {
        func alert(_ id: String, _ routes: [String], _ effect: String = "Delays", from: Double? = -60, to: Double? = nil) -> ServiceAlert {
            var alert = ServiceAlert(id: id, routes: routes, effect: effect, title: id, detail: "")
            if let from { alert.periods = [.init(start: at(from), end: to.map(at))] }
            return alert
        }
        let all = [alert("other line", ["1"]), alert("survey", ["2"], ServiceAlert.noEffect), alert("elevator", ["2"], "Accessibility"), alert("slow", ["2"]),
                   alert("closed", ["72", "81"], "No service", from: nil), alert("over", ["2"], to: -5), alert("tonight", ["2"], from: 600), alert("old detour", ["72"], "Detour", from: -5000)]
        XCTAssertEqual(trip.alerts(in: all, now: eight).map(\.id), ["closed", "slow", "old detour"])
        // Planned the evening before: today's delay will be over, and the closure that starts in the morning counts.
        let ahead = all + [alert("weekend closure", ["2"], "No service", from: -60, to: 600)]
        XCTAssertEqual(trip.alerts(in: ahead, now: at(-12 * 60)).map(\.id), ["weekend closure", "slow", "old detour"])
        XCTAssertEqual(trip.alerts(in: [alert("delay now", ["2"], from: -13 * 60)], now: at(-12 * 60)), [])
    }

    func testMomentsNameTheDayUnlessItIsToday() {
        XCTAssertEqual(Clock.moment(eight, now: at(60)), Clock.text(eight))
        let ahead = Clock.moment(eight, now: at(-24 * 60)) // the order of day and month depends on the region
        XCTAssertTrue(ahead.contains("Jan") && ahead.contains("11") && ahead.hasSuffix(", " + Clock.text(eight)), ahead)
    }

    func testBarWidths() {
        XCTAssertEqual(BarWidths.share(100, minutes: [10, 30, 10], minimums: [5, 5, 5]), [20, 60, 20])
        XCTAssertEqual(BarWidths.share(100, minutes: [1, 98, 1], minimums: [5, 30, 5]), [5, 90, 5])
        XCTAssertEqual(BarWidths.share(40, minutes: [1, 98, 1], minimums: [20, 40, 20]), [10, 20, 10])
        XCTAssertEqual(BarWidths.share(100, minutes: [0, 0], minimums: [5, 5]), [5, 5])
    }

    func testNearbyPlacesAreSortedByWalkAndNamedOnce() throws {
        let here = CoreTests.network.stations["Pape"]!
        let places = NearbyPlace.around(here, stops: CoreTests.stops, network: CoreTests.network)
        XCTAssertEqual(places[0].end, .station("Pape", in: CoreTests.network))
        XCTAssertEqual(places.map(\.metres), places.map(\.metres).sorted())
        XCTAssertEqual(Set(places.map(\.end.name)).count, 12)
        XCTAssertFalse(places.contains { $0.end.name.hasPrefix("Pape Station") }, "the station stands for its bays")
        XCTAssertTrue(places.contains { $0.end.kind == .stop })
        XCTAssertEqual(NearbyPlace.around(Coordinate(lat: 45, lon: -75), stops: CoreTests.stops, network: CoreTests.network), [])
    }
}
