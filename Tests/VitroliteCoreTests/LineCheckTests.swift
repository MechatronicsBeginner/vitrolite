import XCTest
@testable import VitroliteCore

extension LineCheck {
    /// For tests about something else: every line works, and nothing is asked.
    static var allLive: LineCheck { LineCheck(always: []) }
}

/// The TTC answers for a line, but always with the same times.
final class LineCheckTests: XCTestCase {
    private let network = CoreTests.network
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("lines-\(UUID().uuidString)/live-lines.json")
    override func tearDown() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    private actor Asked {
        var platforms: Set<String> = [], checks = 0
        func add(_ url: URL) { platforms.formUnion(url.lastPathComponent.split(separator: "|").map(String.init)) }
        func check() { checks += 1 }
    }

    /// The TTC says "3, 11" everywhere. `published` is the repo's answer, or nil when GitHub fails.
    private func client(_ published: String?, _ asked: Asked = Asked(), patience: TimeInterval = 4, slow: Double = 0) -> TransitClient {
        TransitClient(network: network, stops: [], lines: LineCheck(file: file, patience: patience)) { url in
            if url.host == "raw.githubusercontent.com" {
                XCTAssertTrue(url.path.hasSuffix("/live-lines/live-lines.json"))
                await asked.check()
                if slow > 0 { try await Task.sleep(nanoseconds: UInt64(slow * 1_000_000_000)) }
                guard let published else { throw TransitError.server("raw.githubusercontent.com", 404) }
                return Data(published.utf8)
            }
            await asked.add(url)
            let rows = url.lastPathComponent.split(separator: "|").map { #"{"nextTrains":"3, 11","stopCode":"\#($0)"}"# }
            return Data("[\(rows.joined(separator: ","))]".utf8)
        }
    }

    func testStoppedLineShowsNoLiveTimesOrTrains() async throws {
        let asked = Asked(), client = client(#"{"stopped":["6"]}"#, asked)
        let finchWest = await client.departures(at: "Finch West")
        XCTAssertEqual(finchWest, ["1:0": [3, 11], "1:1": [3, 11], "6:1": nil], "Line 1 at the same station stays live")
        let trains = try await client.trainPositions(on: network.patterns)
        XCTAssertEqual(Set(trains.keys), ["1:0", "1:1", "2:0", "2:1", "4:0", "4:1", "5:0", "5:1"])
        let alone = try await client.trainPositions(on: network.patterns(on: .six))
        XCTAssertEqual(alone, [:], "a stopped line is not a failing feed")
        let (platforms, checks) = await (asked.platforms, asked.checks)
        XCTAssertFalse(platforms.isDisjoint(with: network.patterns(on: .six).flatMap(\.platforms)), "still watched, to see it move again")
        XCTAssertEqual(checks, 1)
    }

    func testAnyLineCanStopAndLine6CanReturnWithoutAnUpdate() async {
        let client = client(#"{"stopped":["2","99"]}"#)
        let sentinel = await client.departures(at: "Sentinel"), kipling = await client.departures(at: "Kipling")
        XCTAssertEqual(sentinel, ["6:0": [3, 11], "6:1": [3, 11]])
        XCTAssertTrue(Timetable.standsIn(for: kipling.values))
    }

    func testWithoutAnAnswerLine6IsNotTrusted() async {
        for published in [nil, "", "<html>", #"{"lines":[]}"#, #"{"stopped":null}"#] {
            let lines = await client(published).stoppedLines()
            XCTAssertEqual(lines, [.six], published ?? "404")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "a bad answer is not kept")
    }

    func testLastAnswerSurvivesARestart() async {
        _ = await client(#"{"stopped":["1"]}"#).stoppedLines()
        let later = await client(nil).stoppedLines()
        XCTAssertEqual(later, [.one])
    }

    func testSlowAnswerDoesNotHoldUpTrainTimes() async {
        let start = Date(), asked = Asked(), slow = client(#"{"stopped":[]}"#, asked, patience: 0.1, slow: 20)
        _ = await slow.departures(at: "Union")
        let again = await slow.departures(at: "Finch West")
        XCTAssertEqual(again["6:1"], .some(nil))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        let checks = await asked.checks
        XCTAssertEqual(checks, 1, "it is not asked again for a minute")
    }
}
