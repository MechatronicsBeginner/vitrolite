import XCTest
@testable import VitroliteCore

/// The usual subway source (ntas) fails, and the TTC's official feed (gtfsrt) takes over.
final class SubwayBackupTests: XCTestCase {
    private let network = CoreTests.network
    private var platforms: [String] { network.pattern("4:0")!.platforms }

    private actor TTC {
        var mainWorks = false, mainAsked = 0, backupAsked = 0, feeds: [Data]
        init(_ feeds: [Data]) { self.feeds = feeds }
        func repair() { mainWorks = true }
        /// Hands out the feeds in order, then repeats the last one.
        func answer(_ url: URL) throws -> Data {
            if url.host == "ntas.ttc.ca" {
                mainAsked += 1
                guard mainWorks else { throw TransitError.server("ntas.ttc.ca", 500) }
                let rows = url.lastPathComponent.split(separator: "|").map { #"{"nextTrains":"9","stopCode":"\#($0)"}"# }
                return Data("[\(rows.joined(separator: ","))]".utf8)
            }
            XCTAssertEqual(url.absoluteString, "https://gtfsrt.ttc.ca/trips/subway?format=binary")
            backupAsked += 1
            return feeds.count > 1 ? feeds.removeFirst() : feeds[0]
        }
    }

    private func client(_ ttc: TTC, rest: TimeInterval = 30) -> TransitClient {
        TransitClient(network: network, stops: [], lines: .allLive, cooldown: 0.01, rest: rest, retry: 0.01) { try await ttc.answer($0) }
    }

    /// A GTFS-Realtime message: one list of (platform, minutes from now) per train.
    private func feed(_ trains: [[(String, Double)]], age: TimeInterval = 0) -> Data {
        func varint(_ n: Int) -> [UInt8] { n < 128 ? [UInt8(n)] : [UInt8(n & 127 | 128)] + varint(n >> 7) }
        func number(_ field: Int, _ n: Int) -> [UInt8] { varint(field << 3) + varint(n) }
        func bytes(_ field: Int, _ b: [UInt8]) -> [UInt8] { varint(field << 3 | 2) + varint(b.count) + b }
        let now = Date().timeIntervalSince1970
        var message = bytes(1, number(3, Int(now - age)))
        for (i, calls) in trains.enumerated() {
            let stops = calls.flatMap { stop, minutes in bytes(2, bytes(2, number(2, Int(now + minutes * 60))) + bytes(4, Array(stop.utf8))) }
            message += bytes(2, bytes(1, Array("\(i)".utf8)) + bytes(3, bytes(1, bytes(5, [52])) + stops))
        }
        return Data(message)
    }

    func testBackupTakesOverAndGapsAreNoAnswer() async {
        let p = platforms, ttc = TTC([feed([[(p[1], 8.5)], [(p[0], 3.5), (p[0], 4.5), (p[1], 5.5)], [(p[2], -45_000)]])])
        let client = client(ttc), board = await client.board(network.pattern("4:0")!)
        XCTAssertEqual(board, [[3], [5, 8], nil, nil, nil], "a repeated platform counts once; old or missing times are not \"no trains\"")
        let note = await client.showsBackupTimes
        XCTAssertTrue(note, "the screen has to say so")
    }

    /// The backup feed has no Line 6, so its stations need the timetable even while other lines have live times.
    func testLineMissingFromTheBackupGetsTheTimetable() async {
        let client = client(TTC([feed([[(platforms[0], 3.5)]])]))
        let sentinel = await client.departures(at: "Sentinel"), sheppard = await client.departures(at: "Sheppard-Yonge")
        XCTAssertEqual(Set(sentinel.keys), ["6:0", "6:1"])
        XCTAssertTrue(Timetable.standsIn(for: sentinel.values))
        XCTAssertFalse(Timetable.standsIn(for: sheppard.values), "part of the station is live")
    }

    func testEmptyBackupIsAskedAgain() async {
        let p = platforms, full = feed([[(p[0], 3.5)]]), ttc = TTC([feed([]), feed([]), full])
        let board = await client(ttc).board(network.pattern("4:0")!), asked = await ttc.backupAsked
        XCTAssertEqual(board[0], [3])
        XCTAssertEqual(asked, 3)
    }

    func testEmptyOrStaleBackupIsAFailureNotNoTrains() async {
        for useless in [feed([]), feed([[(platforms[0], 3.5)]], age: 600), feed([[(platforms[0], -45_000)]])] {
            let client = client(TTC([useless])), board = await client.board(network.pattern("4:0")!)
            XCTAssertEqual(board, [nil, nil, nil, nil, nil])
            do { _ = try await client.trainPositions(on: network.patterns); XCTFail("should throw") } catch {
                XCTAssertTrue(error is TransitError)
            }
            let note = await client.showsBackupTimes
            XCTAssertFalse(note)
        }
    }

    func testRecentAnswerBridgesAnEmptyOne() async throws {
        let p = platforms, ttc = TTC([feed([[(p[0], 3.5)]]), feed([])])
        let backup = SubwayBackup(pause: 0.01, life: 0) { try await ttc.answer(URL(string: "https://gtfsrt.ttc.ca/trips/subway?format=binary")!) }
        for _ in 0..<2 {
            let next = try await backup.minutes(at: p)
            XCTAssertEqual(next, [p[0]: [3]])
        }
        let asked = await ttc.backupAsked
        XCTAssertEqual(asked, 4, "one good answer, then three empty ones")
    }

    func testUsualSourceRestsAfterFailingThenReturns() async throws {
        let p = platforms, ttc = TTC([feed([[(p[0], 3.5)]])]), client = client(ttc, rest: 0.3)
        _ = await client.board(network.pattern("4:0")!)
        _ = await client.board(network.pattern("4:1")!)
        let (main, backup) = await (ttc.mainAsked, ttc.backupAsked)
        XCTAssertEqual(main, 1, "no second wait for a source that just failed")
        XCTAssertEqual(backup, 1, "one answer covers every line")
        await ttc.repair()
        try await Task.sleep(nanoseconds: 350_000_000)
        let union = await client.departures(at: "Union")
        XCTAssertEqual(union, ["1:0": [9], "1:1": [9]])
    }

    func testBackupIsLeftAloneWhileTheUsualSourceWorks() async {
        let ttc = TTC([feed([])])
        await ttc.repair()
        let client = client(ttc)
        _ = await client.departures(at: "Union")
        let asked = await ttc.backupAsked, note = await client.showsBackupTimes
        XCTAssertEqual(asked, 0)
        XCTAssertFalse(note)
    }

    func testSilentDirectionIsPlannedWithAnAverage() {
        let planner = TripPlanner(network: network)
        let (waits, averaged) = planner.firstWaits(["1:0": nil, "1:1": [4, 9], "2:0": []])
        XCTAssertEqual(waits, ["1:0": TransitLine.one.headway / 2, "1:1": 4])
        XCTAssertEqual(averaged, ["1:0"])
        XCTAssertNotNil(planner.trip(from: "Union", to: "King", firstWait: waits))
        XCTAssertNotNil(planner.trip(from: "Union", to: "St Andrew", firstWait: waits))
    }

    /// The real TTC, only when asked: LIVE_TTC=1 swift test --filter testLive
    func testLiveBackupAgreesWithUsualSource() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_TTC"] != nil, "needs the TTC")
        let usual = TransitClient(network: network, stops: [], lines: .allLive)
        let broken = TransitClient(network: network, stops: [], lines: .allLive) { url in
            if url.host == "ntas.ttc.ca" { throw TransitError.server("ntas.ttc.ca", 500) }
            return try await TransitClient.live(url)
        }
        for pattern in network.patterns {
            let a = await usual.board(pattern), b = await broken.board(pattern)
            var both = 0, close = 0, onlyUsual = 0, none = 0
            for (x, y) in zip(a, b).dropLast() {
                guard let first = y?.first else { if x?.isEmpty == false { onlyUsual += 1 } else { none += 1 }; continue }
                both += 1
                if (x ?? []).contains(where: { abs($0 - first) <= 2 }) { close += 1 }
            }
            print("LIVE \(pattern.id): backup next train within 2 min of a usual one at \(close) of \(both); only usual \(onlyUsual); neither \(none)")
        }
        let positions = try await broken.trainPositions(on: network.patterns), note = await broken.showsBackupTimes
        print("LIVE trains placed from the backup:", positions.mapValues(\.count).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" })
        XCTAssertTrue(note)
    }
}
