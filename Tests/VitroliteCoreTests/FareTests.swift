import XCTest
@testable import VitroliteCore

final class FareTests: XCTestCase {
    private let start = ISO8601DateFormatter().date(from: "2027-01-11T08:00:00-05:00")!
    private func at(_ minutes: Double) -> Date { start + minutes * 60 }
    private func ride(_ from: Double, _ to: Double, line: TransitLine? = nil) -> Journey.Step {
        func call(_ minutes: Double) -> Journey.Ride.Call { .init(name: "x", code: "1", coordinate: nil, time: at(minutes)) }
        return .ride(.init(route: line?.rawValue ?? "7", sign: "", line: line, calls: [call(from), call(to)], source: .scheduled))
    }
    private func walk(_ minutes: Double, inside: Bool = false) -> Journey.Step {
        .walk(.init(from: "A", to: inside ? "A" : "B", metres: inside ? 0 : 80 * minutes, seconds: minutes * 60, path: []))
    }
    private func trip(_ steps: Journey.Step...) -> Journey { Journey(from: "A", to: "B", steps: steps, leaves: start, arrives: at(300)) }

    /// Copied by hand from ttc.ca on the date in `TTCFare.checked`. Change both together.
    func testPricesMatchThePublishedTable() {
        let table: [Rider: [Int]] = [.adult: [330, 330, 335], .youth: [235, 330, 240], .senior: [225, 330, 230], .fairPass: [210, 330, 335], .child: [0, 0, 0]]
        for rider in Rider.allCases { XCTAssertEqual(Payment.allCases.map { TTCFare.cents(rider, $0) }, table[rider], rider.label) }
        XCTAssertEqual(TTCFare.text(205), "$2.05")
    }

    func testChangesWithinTwoHoursCostOneFare() {
        let trip = trip(walk(5), ride(10, 40), walk(3), ride(50, 80, line: .one), ride(129, 200))
        XCTAssertEqual(trip.mostFares, 1, "the first tap is at 10 minutes, so 129 is inside the window")
        XCTAssertEqual(trip.fareText(.senior), "$2.25 with PRESTO")
        XCTAssertEqual(trip.fareText(.child), "Free for children 12 and under")
    }

    func testATapAfterTwoHoursMayCostAnother() {
        XCTAssertEqual(trip(ride(10, 40), ride(130, 200)).mostFares, 1, "exactly two hours")
        let late = trip(ride(10, 40), ride(131, 200))
        XCTAssertEqual(late.mostFares, 2)
        XCTAssertEqual(late.fareText(.adult), "$3.30 with PRESTO, or up to $6.60 if you tap again after two hours")
        XCTAssertEqual(trip(ride(0, 10), ride(121, 130), ride(240, 250)).mostFares, 2, "the second fare opens a window of its own")
    }

    func testStationsAreTappedBeforeTheWaitAndOnlyOnTheWayIn() {
        XCTAssertEqual(trip(walk(5), ride(20, 60, line: .one), ride(126, 140)).mostFares, 2, "tapped in at 5 minutes, not at 20")
        XCTAssertEqual(trip(ride(0, 119, line: .one), walk(3, inside: true), ride(125, 140, line: .two)).mostFares, 1, "no tap between trains")
        XCTAssertEqual(trip(ride(0, 119, line: .one), walk(6), ride(130, 140, line: .two)).mostFares, 2, "walking to another station needs a tap")
    }

    func testAWalkHasNoFare() {
        XCTAssertEqual(trip(walk(12)).mostFares, 0)
        XCTAssertNil(trip(walk(12)).fareText(.adult))
    }
}
