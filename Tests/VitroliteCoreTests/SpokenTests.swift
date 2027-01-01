import XCTest
@testable import VitroliteCore

/// What Siri says. A sentence can be all someone gets, so each has to be true without the screen.
final class SpokenTests: XCTestCase {
    private let network = CoreTests.network, stops = CoreTests.stops, names = CoreTests.surface.routeNames
    private let monday = ISO8601DateFormatter().date(from: "2027-01-04T08:30:00-05:00")!
    private func route(_ id: String) -> RouteChoice { RouteChoice(id: id, names: names)! }
    private func board(_ station: String, _ answers: [String: [Int]?], stopped: Set<TransitLine> = [], backup: Bool = false, timetable: Timetable? = CoreTests.january) -> StationBoard {
        StationBoard.timeline(BoardChoice(station: station), in: network, answers: answers, stopped: stopped, onBackup: backup, timetable: timetable, now: monday).boards[0]
    }
    /// Apple puts a narrow space before AM.
    private func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }
    private func alert(_ id: String, _ routes: [String], _ effect: String, _ title: String) -> ServiceAlert { ServiceAlert(id: id, routes: routes, effect: effect, title: title, detail: "") }

    func testLiveTrains() {
        XCTAssertEqual(Spoken.trains(board("Pape", ["2:0": [3, 8, 14], "2:1": [0, 5]]).only(.two)),
                       "Line 2 toward \(network.pattern("2:0")!.terminus) in 3 and 8 minutes. Toward \(network.pattern("2:1")!.terminus) now and in 5 minutes.")
    }

    func testAFailedSourceIsNeverNoTrains() {
        let scheduled = plain(Spoken.trains(board("Pape", [:])))
        XCTAssertTrue(scheduled.hasPrefix("There are no live times for Pape now."), scheduled)
        XCTAssertTrue(scheduled.contains("AM, scheduled."), scheduled)
        XCTAssertEqual(Spoken.trains(board("Pape", [:], timetable: nil)), "The TTC's train times are not answering for Pape, and the app has no timetable for now.")
        XCTAssertTrue(Spoken.trains(board("Pape", ["2:0": [3], "2:1": [5]], backup: true)).contains("leaves some trains out"))
    }

    func testOneLineOfAStationWhereTheOtherStopped() {
        let all = board("Finch West", ["1:0": [2], "1:1": [4]], stopped: [.six])
        XCTAssertEqual(all.only(.six).note, .scheduled, "Line 1's live times say nothing about Line 6")
        XCTAssertFalse(Spoken.trains(all.only(.six)).contains("minute"))
        XCTAssertEqual(all.only(.one).note, .live(gaps: false, mixed: false))
    }

    func testRoutesAsPeopleSayThem() {
        XCTAssertEqual(RouteChoice.search("Line 2", names: names).map(\.title), ["Line 2 Bloor-Danforth"])
        XCTAssertEqual(RouteChoice.search("the 72c bus", names: names).map(\.id), ["72C"])
        XCTAssertEqual(RouteChoice.search("501 streetcar", names: names).map(\.title), ["501 Queen"])
        XCTAssertTrue(RouteChoice.search("bloor-danforth line", names: names).contains { $0.line == .two })
        XCTAssertNil(RouteChoice(id: "3", names: names), "the Line 3 shuttle is not a line")
        XCTAssertNil(RouteChoice(id: "9999", names: names))
        XCTAssertNil(RouteChoice(id: "2C", names: names))
        XCTAssertEqual(RouteChoice.search("line", names: names), [])
    }

    func testAStationsOwnStops() {
        let pape = network.stops(of: "Pape", in: stops).map(\.name)
        XCTAssertTrue(pape.contains("Pape Station at Bus Bay 1"))
        XCTAssertTrue(pape.allSatisfy { $0.contains("Pape Station") })
        XCTAssertTrue(network.stops(of: "Lawrence", in: stops).allSatisfy { !$0.name.contains("Lawrence West") && !$0.name.contains("Lawrence East") })
        XCTAssertFalse(network.stops(of: "TMU", in: stops).isEmpty, "the stops still say Dundas Station")
        XCTAssertTrue(network.stops(of: "TMU", in: stops).allSatisfy { !$0.name.contains("Dundas West Station") })
    }

    func testBuses() throws {
        let bay = try XCTUnwrap(stops.first { $0.name == "Pape Station at Bus Bay 1" })
        let live = [StopDepartures(stop: bay, route: "72", times: [monday + 250, monday + 900])]
        XCTAssertEqual(Spoken.buses(route("72"), at: "Pape", live: live, scheduled: nil, now: monday), "The 72 leaves Bus Bay 1 in 4 and 15 minutes.")
        XCTAssertEqual(Spoken.buses(route("72C"), at: "Pape", live: live, scheduled: nil, now: monday),
                       "The 72 leaves Bus Bay 1 in 4 and 15 minutes. The live times do not say which ones are 72C, so check the sign.")
        XCTAssertEqual(plain(Spoken.buses(route("72C"), at: "Pape", live: nil, scheduled: live, now: monday)),
                       "The TTC's live times are not answering. The 72C leaves Bus Bay 1 at 8:34 AM and 8:45 AM, scheduled.")
        XCTAssertEqual(Spoken.buses(route("72"), at: "Pape", live: nil, scheduled: nil, now: monday), "The TTC's live times are not answering for the 72 at Pape.")
        XCTAssertEqual(Spoken.buses(route("72"), at: "Pape", live: [], scheduled: nil, now: monday), "The TTC shows no live times for the 72 at Pape.")
    }

    func testScheduledBusesFollowTheBranchAndNobodyBoardsAtTheEnd() throws {
        let a = Stop(code: "1", name: "A", coordinate: Coordinate(lat: 43.7, lon: -79.4)), b = Stop(code: "2", name: "B", coordinate: Coordinate(lat: 43.71, lon: -79.4))
        func pattern(_ sign: String, _ starts: [Int]) -> [String: Any] {
            ["route": "72", "sign": sign, "access": 1, "stops": [0, 1], "runs": [[300]], "trips": ["week": zip(starts, [0] + starts).flatMap { [$0 - $1, 0] }]]
        }
        let service: [String: Any] = ["days": "1111100", "from": "20270103", "to": "20270213", "add": [String](), "drop": [String]()]
        let period: [String: Any] = ["from": "20270103", "to": "20270213", "published": "x", "stops": ["1", "2"], "access": "11", "services": ["week": service],
                                     "patterns": [pattern("South - 72C Pape towards Commissioners", [31_000, 32_000]), pattern("South - 72 Pape towards Union", [30_700])]]
        let table = try TripTable(checking: JSONSerialization.data(withJSONObject: ["periods": [period]]), now: monday)
        XCTAssertEqual(table.departures(of: "72", branch: "C", from: [a, b], after: monday)?.map { $0.times.map { $0.timeIntervalSince(monday) } }, [[400.0, 1400.0, 86_800.0]])
        XCTAssertEqual(table.departures(of: "72", branch: "", from: [a], after: monday, limit: 1)?.first?.times, [monday + 100])
        XCTAssertEqual(table.departures(of: "72", branch: "", from: [b], after: monday), [], "B is where every trip ends")
        XCTAssertNil(table.departures(of: "72", branch: "", from: [a], after: monday - 30 * 86_400), "no timetable is not the same as no buses")
    }

    func testAlerts() {
        let list = [alert("1", ["2"], "Detour", "Line 2: shuttle at Keele"), alert("2", ["2"], "No service", "Line 2 Bloor-Danforth: No service between Jane and Ossington."),
                    alert("3", ["2"], "Accessibility", "Pape: Elevator out"), alert("4", ["501"], "Delays", "501 Queen: Delays")]
        XCTAssertEqual(Spoken.alerts(list, for: route("2")),
                       "The TTC lists 2 alerts for Line 2. The most serious says: Line 2 Bloor-Danforth: No service between Jane and Ossington.")
        XCTAssertEqual(Spoken.alerts(list, for: route("501")), "The TTC says: 501 Queen: Delays.")
        XCTAssertEqual(Spoken.alerts([], for: route("1")), "The TTC lists no service alerts for Line 1 right now.")
        XCTAssertEqual(Spoken.alerts(nil, for: route("1")), "The TTC's service alerts are not answering, so Line 1 could not be checked.")
    }

    func testPlacesSurviveBeingKeptByShortcuts() throws {
        let bay = try XCTUnwrap(stops.first { $0.code == "15150" })
        let address = TripEnd(kind: .address, name: "12 Main St: Rear, Unit 4", coordinate: Coordinate(lat: 43.66, lon: -79.33))
        for end in [TripEnd.station("Pape", in: network), .stop(bay), address] {
            XCTAssertEqual(TripEnd(key: try XCTUnwrap(end.key), network: network, stops: stops), end)
        }
        XCTAssertNil(TripEnd.here.key)
        XCTAssertNil(TripEnd(key: "station:Atlantis", network: network, stops: stops))
        XCTAssertEqual(TripEnd.search("Pape Station", network: network, stops: stops).first?.name, "Pape")
        XCTAssertEqual(TripEnd.search("finch", network: network, stops: stops).first?.name, "Finch")
    }

    func testGivingUpDoesNotWaitForTheWork() async {
        let began = Date()
        let late = await within(0.1) { () -> Int in
            // Deaf to being cancelled, like a request that other callers share.
            await withCheckedContinuation { done in DispatchQueue.global().asyncAfter(deadline: .now() + 2) { done.resume(returning: 1) } }
        }
        XCTAssertNil(late)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
        let quick = await within(5) { 2 }
        XCTAssertEqual(quick, 2)
    }
}
