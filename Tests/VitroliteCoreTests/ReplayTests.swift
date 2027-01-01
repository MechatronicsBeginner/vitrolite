import XCTest
@testable import VitroliteCore

final class ReplayTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let network = try! TransitNetwork(json: Data(contentsOf: root.appendingPathComponent("Vitrolite/Resources/network.json")))
    private var network: TransitNetwork { Self.network }

    /// Score a real recording: REPLAY_LOG=trains.jsonl swift test --filter testReplayRecording
    func testReplayRecording() throws {
        guard let path = ProcessInfo.processInfo.environment["REPLAY_LOG"] else { throw XCTSkip("Set REPLAY_LOG to a recording") }
        print(Replay.report(try TrainLog(String(contentsOfFile: path, encoding: .utf8), network: network), network: network))
    }

    /// A recording of made-up trains, one every 6 minutes, in the logger's format. `hold` stops every train for that
    /// many minutes on reaching platform 12, and the countdowns know nothing of it until then.
    static func recording(_ p: Pattern, minutes: Int = 60, hold: Double = 0) throws -> TrainLog {
        var lines: [String] = []
        for tick in 0..<(minutes * 4) {
            let now = Double(tick) / 4
            var set: [String: String] = [:]
            for i in p.stations.indices {
                let next = (-30..<30).compactMap { train -> Double? in
                    let start = Double(train) * 6, delay = now >= start + p.minutes[12] && i > 12 ? hold : 0
                    return start + p.minutes[i] + delay - now
                }.filter { $0 > 0 }.sorted().prefix(3)
                set[p.platforms[i]] = next.map { String(Int($0)) }.joined(separator: ", ")
            }
            let json = String(decoding: try JSONEncoder().encode(set), as: UTF8.self)
            lines.append("{\"t\":\(1_000_000 + now * 60),\"took\":1,\"lines\":[\"\(p.line.rawValue)\"],\"set\":\(json)}")
        }
        return try TrainLog(lines.joined(separator: "\n"), network: network)
    }

    func testReplayFindsRealArrivals() throws {
        let p = network.pattern("2:0")!, log = try Self.recording(p)
        let runs = Truth.runs(p, log.readings[p.id]!)
        XCTAssertGreaterThan(runs.count, 10)
        for run in runs {
            for stop in run.stops {
                // Trains leave every 6 minutes, so each arrival is a whole number of sixes after the running time.
                let late = ((stop.time - 1_000_000) / 60 - p.minutes[stop.index]).remainder(dividingBy: 6)
                XCTAssertLessThan(abs(late), 0.26)
            }
            XCTAssertEqual(run.stops.map(\.index), Array(run.stops[0].index..<(run.stops[0].index + run.stops.count)), "a train skipped a platform")
        }
    }

    func testReplayScoresPunctualTrainsWell() throws {
        let p = network.pattern("2:0")!, score = Replay.score(p, try Self.recording(p).readings[p.id]!)
        XCTAssertGreaterThan(score.errors.count, 500)
        XCTAssertLessThan(Score.middle(score.errors.map { abs($0) }, 0.9), 0.5)
        XCTAssertLessThan(score.phantom, 0.05)
        XCTAssertLessThan(score.missing, 0.05)
        XCTAssertLessThan(Score.middle(score.countdown.map { abs($0) }, 0.9), 0.7)
    }

    /// The point of the replay: if trains come later than promised, the score has to say so, and by how much.
    func testReplayNoticesLateTrains() throws {
        let p = network.pattern("2:0")!, score = Replay.score(p, try Self.recording(p, hold: 2).readings[p.id]!)
        XCTAssertEqual(Score.middle(score.errors, 0.95), 2, accuracy: 0.5)
        XCTAssertLessThan(abs(Score.middle(score.errors, 0.3)), 0.5)
    }

    func testLogKeepsNoAnswerApartFromNoTrains() throws {
        let p = network.pattern("4:0")!, a = p.platforms[0], b = p.platforms[1]
        let log = try TrainLog("""
        {"t":1,"took":1,"lines":["4"],"set":{"\(a)":"1, 5","\(b)":""}}
        {"t":16,"lines":["4"],"error":"403"}
        {"t":31,"took":1,"lines":["4"],"set":{"\(a)":null}}
        """, network: network)
        let readings = log.readings["4:0"]!
        XCTAssertEqual(readings.map(\.next), [[a: [1, 5], b: []], [b: []]])
        XCTAssertEqual(log.failures, 1)
    }
}
