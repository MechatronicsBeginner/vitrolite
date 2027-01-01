import XCTest
@testable import VitroliteCore

final class CoreTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static func resource(_ name: String) -> Data { try! Data(contentsOf: root.appendingPathComponent("Vitrolite/Resources/\(name)")) }
    static func fixture(_ name: String) -> Data { try! Data(contentsOf: root.appendingPathComponent("Tests/VitroliteCoreTests/Fixtures/\(name)")) }
    static let network = try! TransitNetwork(json: resource("network.json"))
    static let surface = try! SurfaceFile(checking: resource("surface.json"), now: Date()).network(on: Date())
    static let stops = surface.stops
    /// The City's real timetable for 3 January to 13 February 2027. Tests that name a date use this, because the bundled one is replaced.
    static let january = try! JSONDecoder().decode(Timetable.self, from: Data(contentsOf: root.appendingPathComponent("Tests/VitroliteCoreTests/Fixtures/timetable-2027-01.json")))
    let now = Date(timeIntervalSince1970: 1_798_784_100)
    var network: TransitNetwork { Self.network }

    // MARK: Feeds, written by Google's own library

    func testVehicles() throws {
        let list = try GTFSRealtime.vehicles(Self.fixture("vehicles.pb"))
        XCTAssertEqual(list.map(\.id), ["3640", "4504"], "the parked streetcar is dropped")
        let car = list[1]
        XCTAssertEqual(car.route, "504")
        XCTAssertTrue(car.isStreetcar)
        XCTAssertFalse(list[0].isStreetcar)
        XCTAssertEqual(car.room, "Few seats")
        XCTAssertEqual(car.coordinate.lat, 43.644344, accuracy: 1e-5)
        XCTAssertEqual(car.coordinate.lon, -79.40078, accuracy: 1e-5)
        XCTAssertEqual(car.seen, now.addingTimeInterval(-4))
    }

    func testArrivals() throws {
        let trips = try GTFSRealtime.surfaceTrips(Self.fixture("trips.pb"))
        XCTAssertEqual(trips.map(\.route), ["504", "304"])
        XCTAssertEqual(trips.map(\.vehicle), ["4504", ""])
        XCTAssertEqual(trips.map { $0.calls.map(\.stop) }, [["11187", "10442"], ["11187"]], "stops without data are dropped")
        XCTAssertEqual(trips.map { $0.calls[0].time.timeIntervalSince(now) }, [400, 100])
    }

    func testAlerts() throws {
        let list = try GTFSRealtime.alerts(Self.fixture("alerts.pb"), now: now)
        XCTAssertEqual(list.map(\.title), ["Line 2: slow near Broadview", "Finch: elevator out"])
        XCTAssertEqual(list.map(\.effect), ["Delays", "Accessibility"])
        XCTAssertTrue(list[0].affects(.two))
    }

    /// Titles and platform numbers as the TTC sent them on 1 January 2027, except those marked "invented".
    private func accessibility(_ title: String, _ stops: [String]) -> ServiceAlert {
        ServiceAlert(id: title, routes: [], stops: stops, effect: "Accessibility", title: title, detail: "")
    }

    func testAlertPlatformsAreRead() throws {
        let list = try GTFSRealtime.alerts(Self.fixture("alerts.pb"), now: now)
        XCTAssertEqual(list[1].stops, ["14111"])
        XCTAssertEqual(network.elevatorOutages(in: list).keys.sorted(), ["Finch"])
    }

    func testEscalatorsDoNotBlockStepFreeTrips() {
        let escalator = accessibility("Laird: Escalator 4 out of service between concourse and service level (landing) due to a technical problem.", ["16075", "16076"])
        XCTAssertEqual(network.elevatorOutages(in: [escalator]), [:])
        XCTAssertEqual(escalator.heading, "Escalator Outage")
        let both = accessibility("Laird: Escalator 4 and elevator 1 out of service.", ["16075"]) // invented
        let neither = accessibility("Laird: Entrance closed.", ["16075"]) // invented
        XCTAssertEqual(network.elevatorOutages(in: [both, neither])["Laird"]?.count, 2)
    }

    /// The TTC tags Museum's alerts with the platforms of Aga Khan Park & Museum too.
    func testAlertBelongsToTheStationItNames() {
        let museum = accessibility("Museum: Escalator 2Y1E out of service from concourse to Line 1 platform while we perform maintenance.", ["16218", "16219", "13825", "13826"])
        XCTAssertEqual(network.stations(for: museum), ["Museum"])
        let dupont = accessibility("Dupont: Escalator 2S1E out of service from Line 1 Finch via Union platform to concourse while we perform maintenance.", ["13828", "13827"])
        XCTAssertEqual(network.alerts([dupont], at: "Union"), [])
        XCTAssertEqual(network.alerts([dupont], at: "Finch"), [])
        XCTAssertEqual(network.alerts([dupont], at: "Dupont"), [dupont])
        let unnamed = accessibility("Elevator out of service.", ["13815"]) // invented
        XCTAssertEqual(network.stations(for: unnamed), ["Union"])
        let lost = accessibility("Somewhere: Elevator out of service.", ["1"]) // invented
        XCTAssertEqual(network.unplacedElevatorOutages(in: [lost, unnamed, dupont]), [lost])
        let delay = ServiceAlert(id: "d", routes: ["1"], effect: "Delays", title: "Line 1: slow near Union", detail: "") // invented
        XCTAssertEqual(network.alerts([delay, unnamed], at: "Union"), [unnamed, delay], "elevators first")
        XCTAssertEqual(network.alerts([ServiceAlert(id: "b", routes: ["4"], effect: "Delays", title: "Bayview: slow", detail: "")], at: "Bay"), [], "invented")
    }

    /// The first real elevator alert seen, word for word. It was in effect from 8:05 a.m. on 1 January 2027.
    func testRealElevatorOutageMovesTheTransfer() {
        let alert = accessibility("Cedarvale: Elevator ELV02-B out of service between Line 5 platform, Line 1 northbound platform/east concourse, and upper concourse while we perform maintenance.", ["16069", "13832", "13831", "16070"])
        XCTAssertEqual(alert.heading, "Elevator Outage")
        let outages = network.elevatorOutages(in: [alert])
        XCTAssertEqual(outages, ["Cedarvale": [alert]])
        XCTAssertEqual(network.alerts([alert], at: "Cedarvale"), [alert])
        func plan(_ from: String, _ to: String) -> (options: [TripPlanner.Option], avoided: [String]) {
            TripPlanner(network: network).stepFreeOptions(from: from, to: to, outages: Set(outages.keys), firstWait: nil)
        }
        let detour = plan("Dupont", "Keelesdale")
        XCTAssertEqual(detour.avoided, ["Cedarvale"])
        XCTAssertEqual(detour.options.first?.trip.legs.last?.from, "Eglinton", "the only other change between Lines 1 and 5")
        XCTAssertTrue(plan("Cedarvale", "Union").options.isEmpty)
        XCTAssertEqual(plan("Dupont", "Wilson").avoided, [], "riding through Cedarvale is fine")
    }

    func testEmptyAnswerIsNotNoAlerts() { XCTAssertThrowsError(try GTFSRealtime.alerts(Data(), now: now)) }

    func testDamagedFeedThrows() {
        let whole = Self.fixture("vehicles.pb")
        for cut in [1, 5, 60, whole.count - 1] { XCTAssertThrowsError(try GTFSRealtime.vehicles(whole.prefix(cut)), "cut at \(cut)") }
        XCTAssertThrowsError(try GTFSRealtime.vehicles(Data("<html>busy</html>".utf8)))
    }

    // MARK: Bundled data

    func testNetwork() {
        XCTAssertEqual(network.patterns.count, 10)
        XCTAssertTrue((8000...11000).contains(Self.stops.count))
        for p in network.patterns {
            XCTAssertEqual(p.stations.count, p.minutes.count)
            XCTAssertEqual(p.stations.count, p.platforms.count)
            XCTAssertTrue(zip(p.minutes, p.minutes.dropFirst()).allSatisfy(<))
            XCTAssertTrue(p.stations.allSatisfy { network.stations[$0] != nil })
        }
        XCTAssertTrue(Place.all.allSatisfy { network.stations[$0.station] != nil })
        XCTAssertEqual(Set(Place.all.map(\.id)).count, Place.all.count)
    }

    func testStationSearchKnowsFormerNames() {
        XCTAssertEqual(network.search("eglinton west"), ["Cedarvale"])
        XCTAssertEqual(network.search("dundas"), ["Dundas West", "TMU"])
        XCTAssertEqual(network.search("").count, 109)
        XCTAssertTrue(TransitNetwork.formerNames.keys.allSatisfy { network.stations[$0] != nil })
    }

    /// Passing through a station without elevators is fine. Only boarding, leaving and changing trains need one.
    func testStepFreeTripsMayPassThroughOtherStations() {
        let planner = TripPlanner(network: network)
        XCTAssertEqual(planner.trip(from: "Kipling", to: "Kennedy", stepFree: true)?.legs.count, 1)
        XCTAssertEqual(planner.trip(from: "Queen", to: "Wellesley", stepFree: true)?.legs.count, 1)
    }

    func testStopSearch() {
        XCTAssertEqual(Stop.search("15648", in: Self.stops).map(\.id), ["15648"])
        XCTAssertTrue(Stop.search("king spadina", in: Self.stops).contains { $0.id == "15648" })
        XCTAssertTrue(Stop.search("  ", in: Self.stops).isEmpty)
    }

    func testPlaceOnLine() {
        let p = network.pattern("1:0")!
        for (i, name) in p.stations.enumerated() {
            XCTAssertLessThan(network.place(p, at: p.minutes[i]).coordinate.distance(to: network.stations[name]!), 1, name)
        }
        XCTAssertLessThan(network.place(p, at: 999).coordinate.distance(to: network.stations[p.terminus]!), 1)
    }

    // MARK: Trains

    func testParse() {
        XCTAssertEqual(TrainEstimator.parse("4, 8, 12"), [4, 8, 12])
        XCTAssertEqual(TrainEstimator.parse("Due, 5"), [0, 5])
        XCTAssertEqual(TrainEstimator.parse(""), [])
        XCTAssertEqual(TrainEstimator.parse("nan, -3, 1e99, x"), [])
    }

    /// Hides trains at known positions behind whole-minute predictions, then checks they are found.
    func testTrainsAreRecovered() {
        for (id, headway) in [("1:0", 2.5), ("1:1", 4), ("2:0", 4.5), ("4:0", 5.5), ("5:1", 6), ("6:0", 8)] {
            let p = network.pattern(id)!, asked = TrainEstimator.sample(count: p.stations.count)
            var tracker = TrainTracker(), errors: [Double] = [], missed = 0, doubled = 0
            for step in 0...80 {
                let minute = Double(step) / 2, clock = now.addingTimeInterval(minute * 60)
                let all: [Double] = (-40..<40).map { (n: Int) -> Double in minute - Double(n) * headway + 0.37 }
                let real: [Double] = all.filter { $0 > -15 && $0 <= p.length }
                let readings = asked.map { (i: Int) -> (index: Int, next: [Int]) in
                    let ahead: [Double] = real.map { p.minutes[i] - $0 }.filter { $0 >= 0 }.sorted()
                    return (index: i, next: ahead.prefix(3).map { Int($0) })
                }
                tracker.update(pattern: p, measured: TrainEstimator.locate(minutes: p.minutes, readings: readings), now: clock)
                guard minute >= 5 else { continue }
                let inside = 1..<(p.length - 1), found = tracker.trains.map(\.position)
                for r in real where inside.contains(r) {
                    let miss = found.map { abs($0 - r) }.min() ?? 99
                    if miss < 2 { errors.append(miss) } else { missed += 1 }
                }
                let owners: [Double] = found.filter { inside.contains($0) }.map { (f: Double) -> Double in real.min { abs($0 - f) < abs($1 - f) }! }
                doubled += owners.count - Set(owners).count
            }
            let mean = errors.reduce(0, +) / Double(errors.count)
            print("  \(id) every \(headway) min: mean error \((mean * 60).rounded()) s, worst \((errors.max()! * 60).rounded()) s, missed \(missed), doubled \(doubled) of \(errors.count)")
            XCTAssertLessThan(mean, 0.25, id)
            XCTAssertEqual(missed, 0, id)
            XCTAssertEqual(doubled, 0, id)
        }
    }

    func testMarkersGlide() {
        let p = network.pattern("2:0")!
        var tracker = TrainTracker()
        tracker.update(pattern: p, measured: [10], now: now)
        let later = now.addingTimeInterval(30), before = tracker.trains[0].position(at: later)
        tracker.update(pattern: p, measured: [11.5], now: later)
        XCTAssertEqual(tracker.trains.count, 1)
        XCTAssertEqual(tracker.trains[0].id, 1, "same train, same identity")
        XCTAssertEqual(tracker.trains[0].position(at: later), before, accuracy: 1e-9, "no jump at the moment of update")
    }

    // MARK: Trips

    func testEveryPairHasATrip() {
        let planner = TripPlanner(network: network), names = network.stationNames
        for a in names { for b in names where a != b {
            guard let trip = planner.trip(from: a, to: b) else { return XCTFail("\(a) to \(b)") }
            guard trip.legs.first?.from == a, trip.legs.last?.to == b, trip.legs.allSatisfy({ $0.stops > 0 }),
                  zip(trip.legs, trip.legs.dropFirst()).allSatisfy({ $0.to == $1.from && $0.pattern.line != $1.pattern.line })
            else { return XCTFail("broken trip \(a) to \(b)") }
        } }
    }

    func testKnownTrip() {
        let trip = TripPlanner(network: network).trip(from: "Union", to: "Aga Khan Park & Museum")!
        XCTAssertEqual(trip.legs.map(\.pattern.line), [.one, .five])
        XCTAssertEqual(trip.legs.map(\.stops), [11, 6])
        XCTAssertEqual(trip.legs[0].to, "Eglinton")
    }

    /// Read off the TTC's rail map of 10 December 2026: every other station has the accessible symbol.
    func testStepFreeStationsMatchTheOfficialMap() {
        XCTAssertEqual(network.stationNames.filter { network.stepFree($0) != .yes }, ["Islington", "King", "Old Mill"])
        XCTAssertNotNil(TripPlanner(network: network).trip(from: "Museum", to: "College", stepFree: true))
    }

    /// Every route on the TTC's Blue Night Network map of 10 December 2026.
    func testBlueNightRoutesHaveNames() throws {
        let names = Self.surface.routeNames
        let night = [300, 301, 304, 305, 306, 307, 310, 312, 315, 316, 320, 322, 324, 325, 329, 334, 335, 336, 337, 339, 340, 341,
                     343, 345, 352, 353, 354, 363, 365, 373, 384, 385, 386, 395, 396].map(String.init)
        XCTAssertEqual(night.filter { names[$0] == nil }, [])
        XCTAssertEqual(night.filter(Route.isStreetcar), ["301", "304", "305", "306", "310", "312"], "307 is a bus")
    }

    func testStepFreeTripsAvoidStationsWithoutElevators() {
        let planner = TripPlanner(network: network)
        XCTAssertNil(planner.trip(from: "King", to: "Union", stepFree: true))
        XCTAssertNil(planner.trip(from: "Union", to: "Old Mill", stepFree: true))
        XCTAssertNotNil(planner.trip(from: "Kipling", to: "Dupont", stepFree: true))
    }

    func testStepFreeTripsAvoidElevatorOutages() {
        let planner = TripPlanner(network: network)
        func plan(_ from: String, _ to: String, _ outages: Set<String>) -> (options: [TripPlanner.Option], avoided: [String]) {
            planner.stepFreeOptions(from: from, to: to, outages: outages, firstWait: nil)
        }
        for end in ["Union", "Queen"] {
            let blocked = plan("Union", "Queen", [end])
            XCTAssertTrue(blocked.options.isEmpty)
            XCTAssertEqual(blocked.avoided, [end])
        }
        let through = plan("Union", "Wellesley", ["Queen"])
        XCTAssertEqual(through.options.first?.trip.legs.count, 1, "riding through is fine")
        XCTAssertEqual(through.avoided, [], "stations that do not matter are not mentioned")

        let usual = plan("Dupont", "Kipling", []).options[0].trip.legs[0].to
        let detour = plan("Dupont", "Kipling", [usual])
        XCTAssertEqual(detour.avoided, [usual])
        XCTAssertFalse(detour.options.isEmpty)
        XCTAssertTrue(detour.options.allSatisfy { $0.trip.legs.allSatisfy { $0.from != usual && $0.to != usual } })
    }

    func testLiveWaitsAreUsed() {
        let planner = TripPlanner(network: network)
        let trip = planner.trip(from: "Union", to: "Queen", firstWait: ["1:1": 9, "1:0": 1])!
        XCTAssertEqual(trip.legs[0].wait, 9)
        XCTAssertNil(planner.trip(from: "Union", to: "Queen", firstWait: [:]), "no trains, no trip")
    }

    // MARK: Client, with a pretend TTC

    private actor Log { var urls: [String] = []; func add(_ u: URL) { urls.append(u.absoluteString) }; var count: Int { urls.count } }

    func testClient() async throws {
        let log = Log(), network = network, now = now
        let pb = ["vehicles/position": Self.fixture("vehicles.pb"), "alerts/all": Self.fixture("alerts.pb")]
        let client = TransitClient(network: network, stops: [], lines: .allLive) { url in
            await log.add(url)
            if url.host == "ntas.ttc.ca" {
                return Self.trains("2, 7, 12", at: url)
            }
            if url.path.hasSuffix("station_information") { return Data(#"{"data":{"stations":[{"station_id":"7000","name":"Fort York","lat":43.6,"lon":-79.4,"capacity":47}]}}"#.utf8) }
            if url.path.hasSuffix("station_status") { return Data(#"{"data":{"stations":[{"station_id":"7000","num_bikes_available":12,"num_bikes_disabled":2,"num_bikes_available_types":{"mechanical":10,"ebike":2},"num_docks_available":33,"is_installed":1,"is_renting":1,"is_returning":1}]}}"#.utf8) }
            return pb[String(url.path.dropFirst())]!
        }
        let union = await client.departures(at: "Union")
        XCTAssertEqual(union, ["1:0": [2, 7, 12], "1:1": [2, 7, 12]])
        _ = await client.departures(at: "Union")
        let asked = await log.count
        XCTAssertEqual(asked, 1, "one request for both platforms, and the answer is remembered")
        let positions = try await client.trainPositions(on: network.patterns)
        XCTAssertEqual(positions.count, 10)
        let all = await log.count
        XCTAssertLessThanOrEqual(all - asked, 2, "the TTC refuses phones that send a request per platform")
        let board = await client.board(network.pattern("4:0")!)
        XCTAssertEqual(board, [[2, 7, 12], [2, 7, 12], [2, 7, 12], [2, 7, 12], nil])
        let bikes = try await client.bikes()
        XCTAssertEqual(bikes.map { [$0.bikes, $0.ebikes, $0.docks] }, [[10, 2, 33]])
        let vehicles = try await client.vehicles(now: now)
        XCTAssertEqual(vehicles.count, 2)
    }

    /// The TTC's answer for every platform in the address, which are separated by "|".
    private static func trains(_ next: String, at url: URL) -> Data {
        let rows = url.lastPathComponent.split(separator: "|").map { #"{"line":"1","nextTrains":"\#(next)","stopCode":"\#($0)"}"# }
        return Data("[\(rows.joined(separator: ","))]".utf8)
    }

    func testPlatformLeftOutIsNoAnswerNotNoTrains() async {
        let vaughan = network.pattern("1:0")!, platform = vaughan.platforms[vaughan.boardingIndex("Union")!]
        let client = TransitClient(network: network, stops: [], lines: .allLive) { _ in Data(#"[{"line":"1","nextTrains":"","stopCode":"\#(platform)"}]"#.utf8) }
        let union = await client.departures(at: "Union")
        XCTAssertEqual(union, ["1:0": [], "1:1": nil])
    }

    func testRefusalPausesThenTriesOnceMore() async {
        let start = Date()
        let recovering = TransitClient(network: network, stops: [], lines: .allLive, cooldown: 0.3) { url in
            if Date().timeIntervalSince(start) < 0.2 { throw TransitError.server("ntas.ttc.ca", 403) }
            return Self.trains("3", at: url)
        }
        let union = await recovering.departures(at: "Union")
        XCTAssertEqual(union, ["1:0": [3], "1:1": [3]])

        let refusing = TransitClient(network: network, stops: [], lines: .allLive, cooldown: 0.01) { _ in throw TransitError.server("ntas.ttc.ca", 403) }
        do { _ = try await refusing.trainPositions(on: network.patterns(on: .four)); XCTFail("should throw") } catch {
            guard case TransitError.refused = error else { return XCTFail("the screen should say why: \(error)") }
        }
    }

    func testDeadFeedIsReportedNotHidden() async {
        let client = TransitClient(network: network, stops: [], lines: .allLive) { _ in throw URLError(.notConnectedToInternet) }
        do { _ = try await client.trainPositions(on: network.patterns); XCTFail("should throw") } catch { XCTAssertTrue(error is TransitError) }
        let union = await client.departures(at: "Union")
        XCTAssertEqual(union, ["1:0": nil, "1:1": nil])
    }

    /// Apple's contrast minimum for text up to 17 points, in light mode, dark mode, and with Increase Contrast on.
    func testTextColoursMeetApplesContrastMinimum() throws {
        XCTAssertEqual(Contrast.ratio(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
        for palette in LinePalette.allCases {
            for line in TransitLine.allCases {
                XCTAssertGreaterThanOrEqual(Contrast.ratio(palette.fillHex(line), palette.textHex(line)), 4.5, "\(palette.label), line \(line.rawValue)")
            }
        }
        for pair in [Contrast.live, Contrast.warning] {
            for behind: UInt32 in [0xFFFFFF, 0xF2F2F7] { XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.light, behind), 4.5) }
            for behind: UInt32 in [0x000000, 0x1C1C1E] { XCTAssertGreaterThanOrEqual(Contrast.ratio(pair.dark, behind), 4.5) }
        }
        struct Asset: Decodable {
            struct Entry: Decodable { let appearances: [[String: String]]?, color: Value }
            struct Value: Decodable { let components: [String: String] }
            let colors: [Entry]
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Vitrolite/Resources/Assets.xcassets/AccentColor.colorset/Contents.json")
        let entries = try JSONDecoder().decode(Asset.self, from: Data(contentsOf: file)).colors
        XCTAssertEqual(entries.count, 4)
        for entry in entries {
            let looks = (entry.appearances ?? []).compactMap { $0["value"] }
            let hex = ["red", "green", "blue"].reduce(UInt32(0)) { $0 << 8 | UInt32(((Double(entry.color.components[$1] ?? "") ?? 0) * 255).rounded()) }
            // The grey and near-black behind grouped lists, which are harder than plain white and black.
            let behind: UInt32 = looks.contains("dark") ? 0x1C1C1E : 0xF2F2F7
            XCTAssertGreaterThanOrEqual(Contrast.ratio(hex, behind), looks.contains("high") ? 7 : 4.5, "accent \(looks)")
        }
    }
}
