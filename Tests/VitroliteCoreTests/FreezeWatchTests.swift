import XCTest
@testable import VitroliteCore

final class FreezeWatchTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_800_000)
    private var watch = FreezeWatch()
    override func setUp() { watch = FreezeWatch() }

    /// Polls a line, with one text per platform for a given number of seconds since the start.
    private func poll(_ seconds: some Sequence<Int>, platforms: Int = 12, _ text: (Int, Int) -> String) {
        for second in seconds {
            let answer = Dictionary(uniqueKeysWithValues: (0..<platforms).map { ("\($0)", text($0, second)) })
            watch.saw(answer, on: .one, at: start.addingTimeInterval(Double(second)))
        }
    }
    private func verdict(_ second: Int) -> FreezeWatch.Verdict? { watch.verdict(on: .one, at: start.addingTimeInterval(Double(second))) }
    /// Trains every five minutes, each platform a little further along.
    private func live(_ platform: Int, _ second: Int) -> String {
        let first = (platform * 47 + 3000 - second) % 300
        return [first, first + 300, first + 600].map { String($0 / 60) }.joined(separator: ", ")
    }

    func testFrozenLineIsFound() {
        poll(stride(from: 0, through: 80, by: 20)) { p, _ in "\(p), 20" }
        XCTAssertNil(verdict(80), "too soon to say")
        poll([100]) { p, _ in "\(p), 20" }
        XCTAssertEqual(verdict(100), .stopped)
    }

    func testAFewMovingPlatformsDoNotHideAFreeze() { // Line 6 on 1 January 2027
        poll(stride(from: 0, through: 300, by: 20)) { p, second in p < 3 ? "\(second % 29)" : "\(p), 20" }
        XCTAssertEqual(verdict(300), .stopped)
    }

    func testWorkingLineIsNeverCalledStopped() {
        for second in stride(from: 0, through: 3600, by: 20) {
            poll([second], live)
            XCTAssertNotEqual(verdict(second), .stopped, "\(second)")
        }
        XCTAssertEqual(verdict(3600), .moving)
    }

    func testLineThatMovesAgainIsCleared() {
        poll(stride(from: 0, through: 200, by: 20)) { p, _ in "\(p), 20" }
        poll(stride(from: 220, through: 300, by: 20), live)
        XCTAssertEqual(verdict(300), .moving)
    }

    func testShortVisitsAddUp() throws {
        poll([0, 20]) { p, _ in "\(p), 20" }
        watch = try JSONDecoder().decode(FreezeWatch.self, from: JSONEncoder().encode(watch))
        poll([3000]) { p, _ in "\(p), 20" }
        XCTAssertEqual(verdict(3000), .stopped)
    }

    func testNightAndFewPlatformsProveNothing() {
        poll(stride(from: 0, through: 400, by: 20)) { _, _ in "" }
        XCTAssertNil(verdict(400))
        poll(stride(from: 400, through: 800, by: 20)) { _, _ in "310, 325" }
        XCTAssertNil(verdict(800))
        watch = FreezeWatch()
        poll(stride(from: 0, through: 400, by: 20), platforms: 3) { _, _ in "4, 9" }
        XCTAssertNil(verdict(400), "three platforms")
    }

    func testVerdictsFade() {
        poll(stride(from: 0, through: 100, by: 20)) { p, _ in "\(p), 20" }
        XCTAssertEqual(verdict(5 * 3600), .stopped)
        XCTAssertNil(verdict(7 * 3600))
        poll(stride(from: 8 * 3600, through: 8 * 3600 + 100, by: 20), live)
        XCTAssertEqual(verdict(8 * 3600 + 200), .moving)
        XCTAssertNil(verdict(8 * 3600 + 800), "a new freeze could have begun")
    }

    /// What the phone saw beats an old published file, both ways, and lasts through a restart.
    func testPhoneOverrulesThePublishedFile() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("watch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let check = LineCheck(file: folder.appendingPathComponent("live-lines.json")), now = Date()
        for second in stride(from: -120.0, through: 0, by: 20) {
            let at = now.addingTimeInterval(second)
            let six = (0..<8).map { ("6\($0)", live($0, Int(second) + 600)) }, two = (0..<8).map { ("2\($0)", "4, 9") }
            await check.saw([.six: Dictionary(uniqueKeysWithValues: six), .two: Dictionary(uniqueKeysWithValues: two)], at: at)
        }
        let published: @Sendable () async throws -> Data = { Data(#"{"stopped":["6"]}"#.utf8) }
        let lines = await check.stopped(ask: published)
        XCTAssertEqual(lines, [.two])
        let restarted = await LineCheck(file: folder.appendingPathComponent("live-lines.json")).stopped(ask: published)
        XCTAssertEqual(restarted, [.two])
    }
}
