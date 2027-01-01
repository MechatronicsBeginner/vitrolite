import XCTest
@testable import VitroliteCore

/// High Park by Line 2 to Pape, then southbound bus 72, with a walk at each end.
final class TripFocusTests: XCTestCase {
    private let network = CoreTests.network
    private let start = ISO8601DateFormatter().date(from: "2027-01-11T08:00:00-05:00")!
    private func at(_ minutes: Double) -> Date { start + minutes * 60 }
    private var east: Pattern { network.patterns(on: .two).first { $0.boardingIndex("High Park")! < $0.boardingIndex("Pape")! }! }
    private var west: Pattern { network.patterns(on: .two).first { $0.id != east.id }! }

    /// Gets on the train at 8:20 and off at 8:43, then on the bus at 8:50 and off at 8:59.
    private func trip(busStop: Coordinate? = nil) -> Journey {
        let p = east, from = p.stations.firstIndex(of: "High Park")!, to = p.stations.firstIndex(of: "Pape")!
        let train = Journey.Ride(route: "2", sign: "Bloor-Danforth Line towards Kennedy Station", line: .two, calls: (from...to).map {
            .init(name: p.stations[$0], code: p.platforms[$0], coordinate: network.stations[p.stations[$0]], time: at(20 + 23 * Double($0 - from) / Double(to - from)))
        }, source: .scheduled)
        let pape = network.stations["Pape"]!, bay = busStop ?? pape
        let bus = Journey.Ride(route: "72", sign: "South - 72C Pape towards Commissioners", line: nil, calls: (0..<4).map {
            .init(name: $0 == 0 ? "Pape Station at Bus Bay 1" : "Stop \($0)", code: "p\($0)", coordinate: Coordinate(lat: bay.lat - 0.004 * Double($0), lon: bay.lon), time: at(50 + 3 * Double($0)))
        }, source: .scheduled)
        let home = Coordinate(lat: 43.6465, lon: -79.4637), work = Coordinate(lat: 43.6626, lon: -79.3357)
        func walk(_ path: [Coordinate]) -> Journey.Step { .walk(.init(from: "", to: "", metres: 500, seconds: 400, path: path)) }
        return Journey(from: "Home", to: "Work", steps: [walk([home, network.stations["High Park"]!]), .ride(train), walk([pape, bay]), .ride(bus), walk([bus.to.coordinate!, work])],
                       leaves: at(0), arrives: at(66))
    }

    private func trains(_ pattern: Pattern, _ positions: [Double]) -> [Train] {
        var tracker = TrainTracker()
        tracker.update(pattern: pattern, measured: positions, now: start)
        return tracker.trains
    }
    private func bus(_ vehicle: String, _ calls: [(String, Double)], route: String = "72") -> SurfaceTrip {
        SurfaceTrip(route: route, vehicle: vehicle, calls: calls.map { ($0.0, at($0.1)) })
    }

    func testMarksTheEndsAndOneTransfer() {
        let points = TripFocus(trip()).points
        XCTAssertEqual(points.map(\.kind), [.start, .board, .change, .leave, .end])
        XCTAssertEqual(points.map(\.label), ["Home", "High Park", "Change at Pape", "Stop 3", "Work"])
        XCTAssertEqual(points.map(\.station), [nil, "High Park", "Pape", nil, nil])
    }

    func testAChangeWithAWalkIsTwoPlaces() {
        let points = TripFocus(trip(busStop: Coordinate(lat: 43.677, lon: -79.345))).points
        XCTAssertEqual(points.map(\.kind), [.start, .board, .leave, .board, .leave, .end])
        XCTAssertEqual(points[2].name, "Pape")
        XCTAssertEqual(points[3].name, "Pape Station at Bus Bay 1")
    }

    func testATripBetweenStationsHasOnePinAtEachEnd() {
        let ride = trip().rides[0]
        let points = TripFocus(Journey(from: "High Park", to: "Pape", steps: [.ride(ride)], leaves: at(20), arrives: at(43))).points
        XCTAssertEqual(points.map(\.kind), [.start, .end])
        XCTAssertEqual(points.map(\.station), ["High Park", "Pape"])
    }

    func testKnowsItsOwnStops() {
        let focus = TripFocus(trip())
        XCTAssertTrue(focus.stations.isSuperset(of: ["High Park", "St George", "Pape"]))
        XCTAssertFalse(focus.stations.contains("Kipling") || focus.stations.contains("Union") || focus.stations.contains("Stop 3"))
        XCTAssertTrue(focus.codes.contains("p2"))
    }

    func testVehiclesOnlyCountNearTheTimeOfTheRide() {
        let focus = TripFocus(trip())
        XCTAssertEqual(focus.watched(at: at(-60)), [])
        XCTAssertEqual(focus.moment(at: at(-60)), .early)
        XCTAssertEqual(focus.watched(at: at(-30)).map(\.ride.route), ["2"])
        XCTAssertEqual(focus.watched(at: at(0)).map(\.ride.route), ["2", "72"])
        XCTAssertEqual(focus.watched(at: at(30)).map(\.started), [true, false])
        XCTAssertEqual(focus.watched(at: at(80)).map(\.ride.route), ["72"], "off the train half an hour ago")
        XCTAssertEqual(focus.moment(at: at(80)), .watching)
        XCTAssertEqual(focus.moment(at: at(200)), .over)
        XCTAssertNil(TripFocus(Journey(from: "a", to: "b", steps: [], leaves: start, arrives: start)).moment(at: start))
    }

    func testShowsTheNextTrainsGoingTheRightWay() {
        let focus = TripFocus(trip()), here = east.minutes[east.stations.firstIndex(of: "High Park")!]
        XCTAssertGreaterThan(here, 9)
        let coming = trains(east, [here - 9, here - 6, here - 4, here - 1, here + 5]), others = trains(west, [3, 20]) + trains(network.pattern("1:0")!, [10])
        func shown(_ minute: Double) -> [Double] {
            let found = TripFocus.trains(for: focus.watched(at: at(minute)), among: coming + others, in: network, clock: start)
            XCTAssertTrue(found.allSatisfy { $0.pattern == east.id })
            return found.map { (($0.position(at: start) - here) * 10).rounded() / 10 }.sorted()
        }
        XCTAssertEqual(shown(0), [-6, -4, -1], "the three nearest, and not the one that has left")
        XCTAssertEqual(shown(25), [-6, -4, -1, 5], "the rider may be on the one that has left")
        XCTAssertEqual(shown(-120), [], "two hours early")
    }

    func testShowsOnlyBusesThatStopForTheRider() {
        let focus = TripFocus(trip())
        let trips = [
            bus("coming", [("x", 2), ("p0", 5), ("p1", 8)]),
            bus("aboard", [("p2", 1), ("p3", 3)]),
            bus("otherWay", [("q3", 4), ("q0", 9)]),
            bus("otherBranch", [("p0", 6), ("z", 9)]),
            bus("otherRoute", [("p0", 4), ("p1", 7)], route: "25"),
            bus("", [("p0", 3), ("p1", 6)]),
            bus("second", [("p0", 12)]), bus("third", [("p0", 18)]), bus("fourth", [("p0", 24)]),
        ]
        XCTAssertEqual(TripFocus.vehicles(for: focus.watched(at: at(0)), among: trips, clock: start), ["coming", "second", "third"])
        XCTAssertEqual(TripFocus.vehicles(for: focus.watched(at: at(52)), among: trips, clock: start), ["coming", "second", "third", "aboard"])
        XCTAssertEqual(TripFocus.vehicles(for: focus.watched(at: at(-30)), among: trips, clock: start), [], "the train comes first")
    }
}
