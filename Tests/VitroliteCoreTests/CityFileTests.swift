import XCTest
@testable import VitroliteCore

final class CityFileTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let now = Timetable.date("20270212")!
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private static let bundled = CoreTests.resource("surface.json")
    private static let period = (try! JSONSerialization.jsonObject(with: bundled) as! [String: Any]).periods.last!
    private func surface(_ from: String = "20270103", _ to: String = "20270213", published: String = "2026-12-31", _ edit: (inout [String: Any]) -> Void = { _ in }) -> [String: Any] {
        var p = Self.period
        (p["from"], p["to"], p["published"]) = (from, to, published)
        edit(&p)
        return p
    }
    private func file(_ periods: [String: Any]...) -> Data { try! JSONSerialization.data(withJSONObject: ["periods": periods]) }

    func testNewStopsAndRoutesWaitForTheirFirstDay() throws {
        let next = surface("20270214", "20270327", published: "2027-02-11") { p in
            p["stops"] = (p["stops"] as! [[Any]]) + [["", "99999", "New St at Newer Ave", 43.7, -79.4]]
            p["routes"] = (p["routes"] as! [String: String]).merging(["999": "New Route"]) { _, b in b }
        }
        let store = CityStore<SurfaceFile>("surface.json", in: folder)
        _ = try store.adopt(file(surface(), next), now: now)
        let saved = try XCTUnwrap(store.load(bundled: file(surface()), now: now))
        for (day, changed) in [("20270101", false), ("20270213", false), ("20270214", true), ("20270401", true)] {
            let network = saved.network(on: Timetable.date(day)!)
            XCTAssertEqual(network.stops.contains { $0.code == "99999" }, changed, day)
            XCTAssertEqual(network.routeNames["999"] != nil, changed, day)
        }
    }

    func testTheNewerCopyWinsAndADamagedOneIsIgnored() throws {
        let store = CityStore<SurfaceFile>("surface.json", in: folder)
        func published(_ bundled: String) -> String? { store.load(bundled: file(surface(published: bundled)), now: now)?.version.published }
        XCTAssertEqual(published("2026-12-31"), "2026-12-31", "nothing downloaded yet")
        _ = try store.adopt(file(surface(published: "2027-01-10")), now: now)
        XCTAssertEqual(published("2026-12-31"), "2027-01-10")
        XCTAssertEqual(published("2027-01-20"), "2027-01-20", "the app was updated since")
        try Data("{".utf8).write(to: store.file)
        XCTAssertEqual(published("2026-12-31"), "2026-12-31")
    }

    func testBadSurfaceFilesAreRefused() throws {
        let good = file(surface()), store = CityStore<SurfaceFile>("surface.json", in: folder)
        _ = try store.adopt(good, now: now)
        func stops(_ edit: (inout [[Any]]) -> Void) -> Data { file(surface { p in var all = p["stops"] as! [[Any]]; edit(&all); p["stops"] = all }) }
        let bad: [String: Data] = [
            "a web page": Data("<html>404</html>".utf8), "cut short": good.dropLast(40), "nothing in it": file(),
            "out of order": file(surface("20270214", "20270327"), surface()), "impossible date": file(surface("20270231")),
            "most stops missing": stops { $0.removeLast($0.count - 100) }, "the same pole twice": stops { $0.append($0[0]) },
            "a stop at sea": stops { $0[0][3] = 0.0 }, "no routes": file(surface { $0["routes"] = [String: String]() }),
            "a night stop nobody knows": file(surface { $0["night"] = ($0["night"] as! [[Any]]) + [["399", "Eastbound", ["nowhere"]]] }),
            "no streetcar lines": file(surface { $0["streetcars"] = [String: Any]() }),
        ]
        for (name, data) in bad { XCTAssertThrowsError(try store.adopt(data, now: now), name) }
        XCTAssertEqual(try Data(contentsOf: store.file), good)
    }

    // MARK: Trips

    /// One bus every weekday at 08:00 and 25:10, calling at stops 10, 30 and 20.
    private func trips(_ edit: (inout [String: Any]) -> Void = { _ in }) -> Data {
        var pattern: [String: Any] = ["route": "7", "kind": 3, "way": 0, "sign": "North - 7 Bathurst", "access": 2, "stops": [0, 2, -1], "runs": [[60, 90]],
                                      "trips": ["week": [28800, 0, 61800, 0]], "noLeaving": [1]]
        edit(&pattern)
        return file(["from": "20270103", "to": "20270213", "published": "2026-12-31", "stops": ["10", "20", "30"], "access": "120", "patterns": [pattern],
                     "services": ["week": ["days": "1111100", "from": "20270103", "to": "20270213", "add": [], "drop": []] as [String: Any]]])
    }

    func testTripsAreReadBackFromTheirDifferences() throws {
        let table = try TripTable(checking: trips(), now: now), period = table.periods[0], pattern = period.patterns[0]
        XCTAssertEqual(pattern.stops.map { period.stops[$0] }, ["10", "30", "20"])
        XCTAssertEqual(pattern.runs, [[0, 60, 150]])
        XCTAssertEqual(pattern.trips["week"], [.init(start: 28800, run: 0), .init(start: 90600, run: 0)])
        XCTAssertEqual(period.access, [.yes, .no, .unknown])
        XCTAssertFalse(pattern.accessible)
        XCTAssertEqual([pattern.noBoarding, pattern.noLeaving], [[], [1]])
        // Early on Saturday 9 January, Friday's last bus is still to come.
        let days = table.days(at: ISO8601DateFormatter().date(from: "2027-01-09T01:00:00-05:00")!)
        XCTAssertEqual(days.map(\.services), [["week"], [], []])
        XCTAssertEqual(days[0].start, ISO8601DateFormatter().date(from: "2027-01-08T00:00:00-05:00")!)
    }

    func testBadTripFilesAreRefused() {
        let bad: [String: (inout [String: Any]) -> Void] = [
            "unknown stop": { $0["stops"] = [0, 3, -1] }, "before the first stop": { $0["stops"] = [0, 2, -3] }, "a run too short": { $0["runs"] = [[60]] },
            "runs backwards": { $0["runs"] = [[60, -1]] }, "unknown run": { $0["trips"] = ["week": [28800, 1]] }, "half a trip": { $0["trips"] = ["week": [28800]] },
            "unknown service": { $0["trips"] = ["x": [28800, 0]] }, "after the day ends": { $0["trips"] = ["week": [28800, 0, 129000, 0]] },
        ]
        for (name, edit) in bad { XCTAssertThrowsError(try TripTable(checking: trips(edit), now: now), name) }
    }

    /// Both files come from the same zip by different routes, so every subway departure in one must be in the other.
    func testBundledTripsMatchTheSubwayTimetable() throws {
        let data = CoreTests.resource("trips.json"), started = Date()
        let table = try TripTable(checking: data, now: Date())
        print("trips.json read in", Date().timeIntervalSince(started), "seconds")
        let period = try XCTUnwrap(table.periods.last), timetable = try JSONDecoder().decode(Timetable.self, from: CoreTests.resource("timetable.json"))
        let subway = try XCTUnwrap(timetable.periods.last { $0.from == period.from })
        XCTAssertEqual(table.version, try SurfaceFile(checking: CoreTests.resource("surface.json"), now: Date()).version)
        // By platform, then service: every departure in trips.json.
        let platforms = Set(CoreTests.network.patterns.flatMap(\.platforms))
        var departures: [String: [String: [Int]]] = [:]
        for p in period.patterns where platforms.contains(period.stops[p.stops[0]]) {
            for (i, stop) in p.stops.enumerated().dropLast() where !p.noBoarding.contains(i) {
                for (service, trips) in p.trips {
                    departures[period.stops[stop], default: [:]][service, default: []] += trips.map { Int($0.start + p.runs[Int($0.run)][i]) }
                }
            }
        }
        for line in CoreTests.network.patterns {
            for (index, platform) in line.platforms.enumerated().dropLast() {
                for service in period.services.keys {
                    var board: [Int] = []
                    let runs = subway.patterns[line.id]!.runs, list = subway.patterns[line.id]!.trips[service] ?? []
                    for i in stride(from: 0, to: list.count, by: 2) { if let ride = runs[list[i + 1]][index] { board.append(list[i] + ride) } }
                    XCTAssertEqual((departures[platform]?[service] ?? []).sorted(), board.sorted(), "\(line.id) \(platform) \(service)")
                }
            }
        }
    }

    func testEveryBundledTripStopIsOnTheMap() throws {
        let period = try XCTUnwrap(TripTable(checking: CoreTests.resource("trips.json"), now: Date()).periods.last)
        let known = Set(CoreTests.stops.map(\.code)).union(CoreTests.network.patterns.flatMap(\.platforms))
        XCTAssertEqual(period.stops.filter { !known.contains($0) }, [])
        XCTAssertGreaterThan(Set(period.patterns.map(\.route)).count, 150)
        XCTAssertGreaterThan(period.patterns.reduce(0) { $0 + $1.trips.values.reduce(0) { $0 + $1.count } }, 50_000)
    }
}

private extension [String: Any] {
    var periods: [[String: Any]] { self["periods"] as! [[String: Any]] }
}
