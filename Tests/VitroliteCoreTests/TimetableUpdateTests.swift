import XCTest
@testable import VitroliteCore

final class TimetableUpdateTests: XCTestCase {
    private let network = CoreTests.network
    private let now = ISO8601DateFormatter().date(from: "2027-02-12T12:00:00-05:00")!
    private lazy var store = TimetableStore(network: network, file: FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString).appendingPathComponent("timetable.json"))

    override func tearDown() { try? FileManager.default.removeItem(at: store.file.deletingLastPathComponent()) }

    /// A timetable with one trip a day on every line, leaving at `hour`.
    private func period(_ from: String, _ to: String, published: String = "2027-01-01", hour: Int = 8) -> [String: Any] {
        let boards = network.patterns.map { p in
            (p.id, ["runs": [Array(0..<p.stations.count - 1).map { $0 * 60 }], "trips": ["all": [hour * 3600, 0]]] as [String: Any])
        }
        return ["from": from, "to": to, "published": published, "patterns": Dictionary(uniqueKeysWithValues: boards),
                "services": ["all": ["days": "1111111", "from": from, "to": to, "add": [String](), "drop": [String]()] as [String: Any]]]
    }
    private func file(_ periods: [String: Any]...) -> Data { try! JSONSerialization.data(withJSONObject: ["periods": periods]) }
    private var running: [String: Any] { period("20270103", "20270213") }
    private var next: [String: Any] { period("20270214", "20270327", published: "2027-02-11", hour: 9) }

    private func firstTrain(_ timetable: Timetable?, _ day: String) -> Int? {
        let midnight = Timetable.date(day)!.addingTimeInterval(-6 * 3600)
        return timetable?.departures("1:0", at: 0, after: midnight, limit: 1)?.first.map { Int($0.timeIntervalSince(midnight) / 3600) + 6 }
    }

    func testDownloadedTimetableTakesOverOnItsFirstDayAndNotBefore() throws {
        // The file holds only the next timetable, so the running one must survive from the app's own copy.
        let bundled = store.load(bundled: file(running), now: now)
        XCTAssertNil(firstTrain(bundled, "20270214"), "the bundled one has ended")
        for timetable in [try store.adopt(file(next), over: bundled, now: now), store.load(bundled: nil, now: now)] {
            XCTAssertEqual(firstTrain(timetable, "20270213"), 8)
            XCTAssertEqual(firstTrain(timetable, "20270214"), 9)
            XCTAssertNil(firstTrain(timetable, "20270328"), "no times after the last one ends")
        }
    }

    func testEndedTimetablesAreDroppedButLastNightsIsKept() throws {
        let both = try XCTUnwrap(store.load(bundled: file(running), now: now))
        let later = try Timetable(checking: file(next), for: network, now: now)
        XCTAssertEqual(both.combined(with: later, now: Timetable.date("20270214")!).periods.count, 2)
        XCTAssertEqual(both.combined(with: later, now: Timetable.date("20270215")!).periods.count, 1)
    }

    func testOlderDownloadNeverReplacesANewerCopy() throws {
        _ = try store.adopt(file(running), over: nil, now: now)
        XCTAssertEqual(firstTrain(store.load(bundled: file(running, next), now: now), "20270214"), 9, "the app was updated since")
        let corrected = period("20270103", "20270213", published: "2027-01-20", hour: 7)
        XCTAssertEqual(firstTrain(store.load(bundled: file(corrected), now: now), "20270213"), 7)
        XCTAssertEqual(firstTrain(try store.adopt(file(corrected), over: store.load(bundled: nil, now: now), now: now), "20270213"), 7)
        XCTAssertEqual(firstTrain(try store.adopt(file(running), over: store.load(bundled: nil, now: now), now: now), "20270213"), 7)
    }

    func testBadDownloadsAreRefusedAndChangeNothing() throws {
        let current = try store.adopt(file(running), over: nil, now: now), saved = try Data(contentsOf: store.file)
        func change(_ edit: (inout [String: Any]) -> Void) -> Data { var p = next; edit(&p); return file(p) }
        func board(_ edit: (inout [String: Any]) -> Void) -> Data {
            change { p in
                var all = p["patterns"] as! [String: Any], one = all["2:0"] as! [String: Any]
                edit(&one); all["2:0"] = one; p["patterns"] = all
            }
        }
        let stations = network.patterns.first { $0.id == "2:0" }!.stations.count - 1
        let bad: [String: Data] = [
            "a web page": Data("<html>404</html>".utf8), "cut short": file(next).dropLast(40), "no timetables": file(),
            "impossible date": change { $0["from"] = "20270231" }, "ends before it starts": change { $0["to"] = "20270101" },
            "wrong year": change { $0["from"] = "20970214"; $0["to"] = "20970327" }, "out of order": file(next, running),
            "short week": change { $0["services"] = ["all": ["days": "11", "from": "20270214", "to": "20270327", "add": [], "drop": []] as [String: Any]] },
            "missing line": change { p in var all = p["patterns"] as! [String: Any]; all["2:0"] = nil; p["patterns"] = all },
            "another map": board { $0["runs"] = [Array(0...stations)] }, "no trips": board { $0["trips"] = ["all": [Int]()] },
            "unknown run": board { $0["trips"] = ["all": [28800, 5]] }, "half a trip": board { $0["trips"] = ["all": [28800]] },
            "unknown service": board { $0["trips"] = ["x": [28800, 0]] }, "runs backwards": board { $0["runs"] = [Array((0..<stations).reversed())] },
            "station never served": board { $0["runs"] = [[NSNull()] + Array(1..<stations)] as [Any] },
        ]
        for (name, data) in bad { XCTAssertThrowsError(try store.adopt(data, over: current, now: now), name) }
        XCTAssertEqual(try Data(contentsOf: store.file), saved)
    }

    func testDamagedSavedCopyFallsBackToTheBundledOne() throws {
        _ = try store.adopt(file(next), over: nil, now: now)
        try Data("{".utf8).write(to: store.file)
        XCTAssertEqual(firstTrain(store.load(bundled: file(running), now: now), "20270213"), 8)
        XCTAssertNil(store.load(bundled: nil, now: now))
    }

    func testBundledFilePassesItsOwnChecks() throws {
        let data = CoreTests.resource("timetable.json")
        let first = try XCTUnwrap(try JSONDecoder().decode(Timetable.self, from: data).periods.first)
        XCTAssertNoThrow(try Timetable(checking: data, for: network, now: Timetable.date(first.from)!))
    }

    func testChecksTwiceADayAndHourlyAfterAFailure() {
        func due(_ good: Double?, _ tried: Double?) -> Bool {
            TimetableStore.isDue(lastGood: good.map { now.addingTimeInterval(-$0 * 3600) }, lastTry: tried.map { now.addingTimeInterval(-$0 * 3600) }, now: now)
        }
        XCTAssertTrue(due(nil, nil)); XCTAssertTrue(due(13, nil)); XCTAssertTrue(due(13, 2)); XCTAssertTrue(due(-5, nil), "the clock was moved back")
        XCTAssertFalse(due(2, nil)); XCTAssertFalse(due(13, 0.5))
    }

    func testAsksForThePublishedFile() async throws {
        let client = TransitClient(network: network, stops: [], lines: .allLive) { Data($0.absoluteString.utf8) }
        let address = String(decoding: try await client.timetableFile(), as: UTF8.self)
        let script = try String(contentsOf: CoreTests.root.appendingPathComponent("Tools/publish_timetable.sh"), encoding: .utf8)
        XCTAssertTrue(address.hasSuffix("/MechatronicsBeginner/vitrolite/timetable-data/timetable.json"))
        XCTAssertTrue(script.contains("BRANCH=timetable-data\n") && script.contains("\\ttimetable.json"), "the script publishes somewhere else")
    }
}
