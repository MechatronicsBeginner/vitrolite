import XCTest
@testable import VitroliteCore

/// The TTC's new stop IDs of 3 January 2027, tried on 30 real trips from the City's timetable (`city-trips.json`, new IDs).
final class StopNumberTests: XCTestCase {
    private static let stops = CoreTests.stops
    private static let numbers = StopNumbers(stops)
    private static let byNewID = Dictionary(uniqueKeysWithValues: stops.map { ($0.feedID(.new)!, $0) })
    private let now = Date()

    /// Real trips as the feed would send them, with stops a minute apart. A stop with no known old ID gets one nobody knows.
    private func trips(_ ids: StopIDs) throws -> [SurfaceTrip] {
        struct Row: Decodable {
            let route: String, stops: [String]
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                route = try c.decode(String.self)
                stops = try c.decode([String].self)
            }
        }
        return try JSONDecoder().decode([Row].self, from: CoreTests.fixture("city-trips.json")).enumerated().map { n, row in
            SurfaceTrip(route: row.route, vehicle: "\(n)", calls: row.stops.enumerated().map { i, id in
                (ids == .new ? id : Self.byNewID[id]!.oldID ?? "?\(id)", now.addingTimeInterval(Double(i + 1) * 60))
            })
        }
    }

    private func client(_ trips: [SurfaceTrip]) -> TransitClient {
        let data = Self.feed(trips)
        return TransitClient(network: CoreTests.network, stops: Self.stops, lines: .allLive) { _ in data }
    }

    static func feed(_ trips: [SurfaceTrip]) -> Data {
        func varint(_ n: Int) -> [UInt8] { n < 128 ? [UInt8(n)] : [UInt8(n & 127 | 128)] + varint(n >> 7) }
        func bytes(_ field: Int, _ b: [UInt8]) -> [UInt8] { varint(field << 3 | 2) + varint(b.count) + b }
        var message = bytes(1, bytes(1, Array("2.0".utf8)))
        for (i, trip) in trips.enumerated() {
            let calls = trip.calls.flatMap { call in
                bytes(2, bytes(2, varint(2 << 3) + varint(Int(call.time.timeIntervalSince1970))) + bytes(4, Array(call.stop.utf8)))
            }
            message += bytes(2, bytes(1, Array("\(i)".utf8)) + bytes(3, bytes(1, bytes(5, Array(trip.route.utf8))) + calls + bytes(3, bytes(1, Array(trip.vehicle.utf8)))))
        }
        return Data(message)
    }

    /// One real request: `LIVE_TTC=1 swift test --filter testLiveStopIDs`, or "[live]" in a commit message.
    func testLiveStopIDs() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_TTC"] != nil)
        let trips = try GTFSRealtime.surfaceTrips(try await TransitClient.live(URL(string: "https://gtfsrt.ttc.ca/trips/update?format=binary")!))
        let votes = trips.map { Self.numbers.ids(for: $0.calls.map(\.stop)) }, read = Self.numbers.read(trips)
        let sent = Set(trips.flatMap { $0.calls.map(\.stop) })
        let old = sent.subtracting(Self.stops.compactMap { $0.feedID(.old) }), new = sent.subtracting(Self.stops.compactMap { $0.feedID(.new) })
        print("LIVE", Date(), "in use:", read.ids.map { "\($0)" } ?? "cannot tell", "| trips", trips.count, "old", votes.filter { $0 == .old }.count,
              "new", votes.filter { $0 == .new }.count, "| stops", sent.count, "not in old list", old.count, "not in new list", new.count,
              "| unknown:", (read.ids == .new ? new : old).sorted().prefix(20))
        XCTAssertNotNil(read.ids)
    }

    func testEveryTripIsReadWithTheRightIDs() throws {
        for ids in [StopIDs.old, .new] {
            for trip in try trips(ids) {
                let stops = trip.calls.map(\.stop)
                XCTAssertEqual(Self.numbers.ids(for: stops), ids, "route \(trip.route)")
                // Near the end of its trip a bus may be unable to tell, but it must not be wrong.
                XCTAssertNotEqual(Self.numbers.ids(for: Array(stops.suffix(2))), ids == .old ? .new : .old, "route \(trip.route)")
            }
        }
    }

    /// Trip plans know stops by pole number, whichever IDs the feed uses.
    func testVehiclesKeepTheirStopsAsPoleNumbers() throws {
        let poles = Set(Self.stops.map(\.code))
        for ids in [StopIDs.old, .new] {
            let sent = try trips(ids), read = Self.numbers.read(sent)
            XCTAssertEqual(read.ids, ids)
            XCTAssertGreaterThan(read.trips.count * 10, sent.count * 9)
            XCTAssertTrue(read.trips.allSatisfy { $0.calls.allSatisfy { poles.contains($0.stop) } })
            let first = try XCTUnwrap(read.trips.first), match = try XCTUnwrap(sent.first { $0.vehicle == first.vehicle && $0.route == first.route })
            XCTAssertEqual(first.calls.map(\.stop), match.calls.compactMap { call in Self.stops.first { $0.feedID(ids) == call.stop }?.code })
        }
    }

    /// The dangerous case: every ID is in both sets, so only the distance between the stops can tell.
    func testDistanceDecidesWhenBothSetsKnowTheIDs() throws {
        let inBoth = Set(Self.stops.compactMap(\.oldID)).intersection(Self.byNewID.keys)
        for ids in [StopIDs.old, .new] {
            let hops = try trips(ids).flatMap { trip in zip(trip.calls, trip.calls.dropFirst()).map { [$0.stop, $1.stop] } }.filter(inBoth.isSuperset)
            let votes = hops.map(Self.numbers.ids(for:))
            XCTAssertGreaterThan(hops.count, 50)
            XCTAssertGreaterThan(votes.filter { $0 == ids }.count * 10, hops.count * 9)
        }
    }

    /// The same bus at the same stop, whichever IDs the TTC sends, and nothing at the stop that shares the ID.
    func testTimesStayWithTheirStop() async throws {
        let first = try trips(.new)[0]
        let stop = try XCTUnwrap(first.calls.lazy.compactMap { Self.byNewID[$0.stop] }.first { s in
            s.oldID != nil && Self.stops.contains { $0.oldID == s.newID ?? s.code }
        })
        for ids in [StopIDs.old, .new] {
            let sent = try trips(ids), client = client(sent)
            let expected = sent.filter { $0.calls.contains { $0.stop == stop.feedID(ids) } }.map(\.route).sorted()
            let here = try await client.arrivals(at: stop, now: now)
            XCTAssertEqual(Set(here.map(\.route)), Set(expected))
            XCTAssertTrue(here.contains { $0.vehicle == "0" })
            let other = ids == .new ? Self.stops.first { $0.oldID == stop.feedID(.new) }! : Self.byNewID[stop.oldID!]
            if let other, !sent.contains(where: { $0.calls.contains { $0.stop == other.feedID(ids) } }) {
                let there = try await client.arrivals(at: other, now: now)
                XCTAssertEqual(there, [], "\(other.name) has the other meaning of this ID")
            }
        }
    }

    func testNoTimesWhenTheIDsCannotBeTold() async throws {
        let old = try trips(.old), new = try trips(.new)
        let unknown = new.map { trip in SurfaceTrip(route: trip.route, vehicle: trip.vehicle, calls: trip.calls.map { ("x" + $0.stop, $0.time) }) }
        for (feed, why) in [(Array(old.prefix(15)) + new.suffix(15), "half changed"), (unknown, "a third set of IDs"), (Array(new.prefix(4)), "too few trips"), ([], "no trips")] {
            do {
                _ = try await client(feed).arrivals(at: Self.stops[0], now: now)
                XCTFail(why)
            } catch { guard case TransitError.stopNumbersUnclear = error else { return XCTFail("\(why): \(error)") } }
        }
    }

    func testATripWithTheOtherIDsIsLeftOut() throws {
        let new = try trips(.new), straggler = try trips(.old)[0]
        let short = SurfaceTrip(route: "1", vehicle: "short", calls: Array(new[1].calls.suffix(1)))
        let mixed = Self.numbers.read(Array(new.dropFirst()) + [straggler, short])
        XCTAssertEqual(mixed.ids, .new)
        let vehicles = Set(mixed.byStop.values.joined().map(\.vehicle))
        XCTAssertFalse(vehicles.contains("0"))
        XCTAssertFalse(vehicles.contains("short"), "one stop cannot show which IDs it uses")
        XCTAssertTrue(Self.numbers.read(new + [short]).byStop.values.joined().contains { $0.vehicle == "short" }, "fine when every trip agrees")
    }

    func testStopPagesUseANewListWithoutARestart() async throws {
        let data = Self.feed(try trips(.new)), client = TransitClient(network: CoreTests.network, stops: [], lines: .allLive) { _ in data }, stop = Self.stops[0]
        do { _ = try await client.arrivals(at: stop, now: now); XCTFail("should throw") } catch { XCTAssertTrue(error is TransitError) }
        await client.use(Self.stops)
        _ = try await client.arrivals(at: stop, now: now)
    }

    func testStopWithoutAnIDSaysSo() async throws {
        let stop = try XCTUnwrap(Self.stops.first { $0.oldID == nil })
        do { _ = try await client(trips(.old)).arrivals(at: stop, now: now); XCTFail("should throw") } catch {
            guard case TransitError.stopNotCovered = error else { return XCTFail("\(error)") }
        }
        _ = try await client(trips(.new)).arrivals(at: stop, now: now)
    }

    /// As the app saved them before: the old ID, and no mention of a new one.
    func testSavedStopsSurviveTheChange() throws {
        let json = #"[{"id":"11187","code":"15648","name":"King","coordinate":{"lat":43.64551,"lon":-79.3943}},{"id":"9","code":"gone","name":"Gone","coordinate":{"lat":43.6,"lon":-79.4}}]"#
        let saved = Stop.refresh(try JSONDecoder().decode([Stop].self, from: Data(json.utf8)), from: Self.stops)
        XCTAssertEqual(saved.map(\.code), ["15648", "gone"])
        XCTAssertEqual(saved[0], Self.stops.first { $0.code == "15648" })
        XCTAssertEqual(saved[0].feedID(.old), "11187")
        XCTAssertEqual(saved[0].feedID(.new), "15648")
        XCTAssertEqual(try JSONDecoder().decode([Stop].self, from: JSONEncoder().encode(saved)), saved)
    }

    func testAFewNewIDsAreNotThePoleNumber() throws {
        let odd = Self.stops.filter { $0.newID != nil }
        XCTAssertLessThan(odd.count, Self.stops.count / 100)
        let row = try JSONDecoder().decode(Stop.Row.self, from: Data(#"["","4265","A St at B Ave",43.7,-79.4,"43285"]"#.utf8))
        XCTAssertEqual(row.stop.feedID(.new), "43285")
        let platforms = Set(CoreTests.network.patterns.flatMap(\.platforms))
        XCTAssertTrue(platforms.isDisjoint(with: Self.stops.compactMap { $0.feedID(.new) }), "an alert for a stop must not land on a station")
    }
}
