import XCTest
@testable import VitroliteCore

final class AvoidedLinesTests: XCTestCase {
    private let network = CoreTests.network
    private func plan(_ from: String, _ to: String, _ hour: Double, avoiding: AvoidedLines, arriveBy: Bool = false, live: LiveTimes? = nil) async throws -> [Journey] {
        let p = JourneyPlanner(network: network) { TripSearchTests.table }, time = TripSearchTests.time(day: 8, hour)
        let answer = await p.plan(from: .station(from, in: network), to: .station(to, in: network), stops: CoreTests.stops, at: arriveBy ? time - 4 * 3600 : time,
                                  arriveBy: arriveBy ? time : nil, avoiding: avoiding.routes, live: live)
        guard case .found(let options, _) = answer else { XCTFail("no answer"); return [] }
        return options.map(\.journey)
    }
    private func routes(_ trips: [Journey]) -> Set<String> { Set(trips.flatMap(\.rides).map(\.route)) }

    func testATripFindsAnotherWay() async throws {
        let usual = try await plan("Finch", "Union", 12, avoiding: AvoidedLines())
        XCTAssertTrue(routes(usual).contains("1"))
        for arriveBy in [false, true] {
            let other = try await plan("Finch", "Union", 12, avoiding: AvoidedLines(chosen: ["1"]), arriveBy: arriveBy)
            XCTAssertFalse(other.isEmpty)
            XCTAssertFalse(routes(other).contains("1"))
        }
    }

    func testALiveTrainOnAnAvoidedLineIsNotTaken() async throws {
        let platform = try XCTUnwrap(network.patterns.first { $0.stations.first == "Finch" }).platforms[0], live = LiveTimes(trains: [platform: [2, 7]])
        let usual = try await plan("Finch", "Union", 12, avoiding: AvoidedLines(), live: live)
        XCTAssertEqual(usual[0].rides[0].source, .live)
        let other = try await plan("Finch", "Union", 12, avoiding: AvoidedLines(chosen: ["1"]), live: live)
        XCTAssertFalse(other.isEmpty)
        XCTAssertFalse(routes(other).contains("1"))
    }

    func testAStreetcarTakesItsNightRouteWithIt() {
        XCTAssertEqual(AvoidedLines(chosen: ["501", "1"]).routes, ["501", "301", "1"])
        XCTAssertEqual(AvoidedLines(chosen: ["509"]).routes, ["509"], "309 is not a streetcar")
        XCTAssertEqual(AvoidedLines(chosen: ["5"]).routes, ["5"])
    }

    func testWithoutATimetable() throws {
        let planner = TripPlanner(network: network)
        func lines(_ without: Set<TransitLine>) -> [TransitLine]? { planner.trip(from: "Spadina", to: "Bloor-Yonge", without: without)?.legs.map(\.pattern.line) }
        XCTAssertEqual(lines([]), [.two])
        XCTAssertEqual(lines([.two]), [.one])
        XCTAssertNil(lines([.one, .two]))
        let options = planner.options(from: "Spadina", to: "Bloor-Yonge", stepFree: false, without: [.two], firstWait: nil)
        XCTAssertFalse(options.isEmpty)
        XCTAssertTrue(options.allSatisfy { $0.trip.legs.allSatisfy { $0.pattern.line != .two } })
    }

    func testWords() {
        XCTAssertEqual(AvoidedLines().title, "Avoid Lines")
        XCTAssertEqual(AvoidedLines().without, "")
        XCTAssertEqual(AvoidedLines(chosen: ["1"]).title, "Avoiding Line 1")
        XCTAssertEqual(AvoidedLines(chosen: ["501", "2", "1"]).title, "Avoiding 3 Lines")
        XCTAssertEqual(AvoidedLines(chosen: ["501", "2", "1"]).without, " without Line 1, Line 2 or Streetcar 501")
    }

    func testEachStreetcarIsListedOnce() {
        let listed = AvoidedLines.streetcars(CoreTests.surface.streetcars)
        XCTAssertGreaterThan(listed.count, 5)
        XCTAssertEqual(Set(listed.map(\.route)).count, listed.count)
        XCTAssertTrue(listed.allSatisfy { Route.isStreetcar($0.route) })
    }
}
