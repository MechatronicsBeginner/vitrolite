import XCTest
@testable import VitroliteCore

final class StationBoardTests: XCTestCase {
    private static func resource(_ name: String) -> Data {
        try! Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Vitrolite/Resources/\(name)"))
    }
    private let network = try! TransitNetwork(json: resource("network.json"))
    private let timetable = try! JSONDecoder().decode(Timetable.self, from: resource("timetable.json"))
    private let monday = ISO8601DateFormatter().date(from: "2027-01-04T08:30:00-05:00")!
    private let night = ISO8601DateFormatter().date(from: "2027-01-05T03:00:00-05:00")!

    private func make(_ id: String, _ answers: [String: [Int]?], stopped: Set<TransitLine> = [], backup: Bool = false, timetable: Timetable?,
                      at now: Date) -> (boards: [StationBoard], next: Date) {
        StationBoard.timeline(BoardChoice(id: id, in: network)!, in: network, answers: answers, stopped: stopped, onBackup: backup, timetable: timetable, now: now)
    }

    func testTrainsLeaveTheWidgetAsTheyPassAndThenTheTimetableTakesOver() {
        let (boards, next) = make("Union", ["1:0": [1, 6], "1:1": [3, 9]], timetable: timetable, at: monday)
        XCTAssertEqual(boards[0].note, .live(gaps: false, mixed: false))
        XCTAssertEqual(boards[0].rows[0].times, [1.5, 6.5].map { monday.addingTimeInterval($0 * 60) })
        XCTAssertEqual(boards[1].date, monday.addingTimeInterval(90))
        XCTAssertEqual(boards[1].rows[0].times?.count, 1)
        let change = boards.first { $0.note != boards[0].note }
        XCTAssertEqual(change?.note, .scheduled)
        XCTAssertEqual(change?.date, monday.addingTimeInterval(6.5 * 60), "the first direction to run out takes its whole line with it")
        XCTAssertTrue(change!.rows.allSatisfy { $0.scheduled && !$0.times!.isEmpty })
        XCTAssertEqual(next, monday.addingTimeInterval(900))
    }

    func testNoBoardShowsATimeThatHasPassed() {
        let (boards, _) = make("St George", ["1:0": [2, 7], "1:1": [0, 4], "2:0": [3], "2:1": []], timetable: timetable, at: monday)
        XCTAssertLessThanOrEqual(boards.count, StationBoard.most)
        XCTAssertEqual(boards.last?.note, .expired, "iOS may leave the last board up for hours")
        XCTAssertEqual(boards.last?.rows, [])
        for (board, after) in zip(boards, boards.dropFirst()) {
            XCTAssertLessThan(board.date, after.date)
            for time in board.rows.compactMap(\.times).joined() {
                XCTAssertGreaterThan(time, board.date)
                XCTAssertGreaterThanOrEqual(time, after.date, "a train that has gone must not wait for the next board")
            }
        }
    }

    func testStoppedLineIsScheduledBesideALiveOne() {
        let (boards, _) = make("Finch West", ["1:0": [2, 7, 12], "1:1": [4, 9, 15], "6:0": nil, "6:1": nil], stopped: [.six], timetable: timetable, at: monday)
        XCTAssertEqual(boards[0].note, .live(gaps: false, mixed: true))
        XCTAssertEqual(Dictionary(grouping: boards[0].rows, by: \.line).mapValues { $0.map(\.scheduled) }, [.one: [false, false], .six: [true]])
        let unknown = make("Finch West", ["1:0": [2], "1:1": [4]], stopped: [.six], timetable: nil, at: monday).boards[0]
        XCTAssertEqual(unknown.note, .live(gaps: false, mixed: false), "no scheduled time to explain")
        // Even if something still answers for it.
        let alone = make("Humber College", ["6:0": [3]], stopped: [.six], timetable: timetable, at: monday).boards[0]
        XCTAssertEqual(alone.note, .scheduled)
        XCTAssertFalse(alone.rows[0].times!.contains(monday.addingTimeInterval(3.5 * 60)))
    }

    func testFailureIsNeverShownAsNoTrains() {
        let withTimetable = make("Union", ["1:0": nil, "1:1": nil], timetable: timetable, at: monday).boards
        XCTAssertEqual(withTimetable[0].note, .scheduled)
        let without = make("Union", ["1:0": nil, "1:1": nil], timetable: nil, at: monday).boards
        XCTAssertEqual(without.map(\.note), [.noAnswer])
        XCTAssertEqual(without[0].rows.map(\.times), [nil, nil])
        XCTAssertEqual(make("Union", ["1:0": [4], "1:1": nil], backup: true, timetable: nil, at: monday).boards[0].note, .live(gaps: true, mixed: false))
    }

    func testOldPredictionsRunOut() {
        let boards = make("Union", ["1:0": [5, 50], "1:1": []], timetable: nil, at: monday).boards
        XCTAssertEqual(boards.map(\.date), [0, 5.5, 30].map { monday.addingTimeInterval($0 * 60) })
        XCTAssertEqual(boards.last?.note, .expired)
    }

    func testClosedSubwayShowsTheFirstTrainsAndWaitsForThem() {
        let (boards, next) = make("Union", ["1:0": [], "1:1": []], timetable: timetable, at: night)
        XCTAssertEqual(boards[0].note, .closed)
        let first = boards[0].rows.compactMap { $0.times?.first }.min()!
        XCTAssertEqual(next, first.addingTimeInterval(-600))
        XCTAssertNotEqual(boards[1].note, .closed)
    }

    func testShortTimesMatchFullOnes() {
        for date in [monday, night, monday.addingTimeInterval(5 * 3600)] {
            XCTAssertTrue(Clock.text(date).hasPrefix(Clock.short(date)), "\(Clock.short(date)) is not how \(Clock.text(date)) starts")
        }
    }

    func testChoices() {
        XCTAssertEqual(BoardChoice.all(at: "Union", in: network).map(\.id), ["Union", "Union|1:0", "Union|1:1"])
        XCTAssertEqual(BoardChoice.all(at: "Kipling", in: network).map(\.id), ["Kipling"], "one direction needs no choice")
        XCTAssertEqual(BoardChoice(id: "Union|1:1", in: network)?.detail(in: network), "Line 1 toward Finch")
        XCTAssertNil(BoardChoice(id: "Union|2:0", in: network))
        XCTAssertNil(BoardChoice(id: "Atlantis", in: network))
        for station in network.stationNames { XCTAssertEqual(BoardChoice.station(in: BoardChoice(station: station).link), station) }
        XCTAssertNil(BoardChoice.station(in: URL(string: "https://example.com/station?name=Union")!))
    }

    func testLoaderAsksOnceAndSurvivesARefusal() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        func loader(_ answer: @escaping TransitClient.Fetch) -> BoardLoader {
            BoardLoader(network: network, client: TransitClient(network: network, stops: [], lines: .allLive, cooldown: 0.01, retry: 0.01, fetch: answer),
                        timetables: TimetableStore(network: network, file: file), bundled: nil)
        }
        let choice = BoardChoice(station: "Union")
        let good = await loader { url in
            guard url.host == "ntas.ttc.ca" else { throw URLError(.cannotConnectToHost) }
            return try JSONEncoder().encode(url.lastPathComponent.split(separator: "|").map { ["stopCode": String($0), "nextTrains": "2, 7"] })
        }.timeline(choice).boards
        XCTAssertEqual(good[0].rows.map { $0.times?.count }, [2, 2])
        let bad = await loader { _ in throw URLError(.cannotConnectToHost) }.timeline(choice).boards
        XCTAssertEqual(bad.map(\.note), [.noAnswer])
    }
}
