import XCTest
@testable import VitroliteCore

/// The City's whole timetable, whichever one is bundled: nothing here may depend on its dates or its exact trips.
final class TripSearchTests: XCTestCase {
    static let table = try! TripTable(checking: CoreTests.resource("trips.json"), now: Date())
    static let period = table.periods.last!
    static let board = TripBoard([period], stops: CoreTests.stops, network: CoreTests.network)
    /// A time on the n-th day of the bundled timetable.
    static func time(day: Int, _ hour: Double) -> Date {
        Timetable.serviceDay(day, from: Timetable.date(period.from)!).start + hour * 3600
    }

    /// Tries every trip in the timetable at every stop, once per ride. Nothing is skipped, so it is slow, and hard to get wrong.
    private func bruteForce(_ trips: [(line: Int, start: Int32, run: Int32)], from: [TripSearch.Approach], to: [TripSearch.Approach], start: Int32, usable: [Bool]?) -> [Int32] {
        let board = Self.board, never = Int32.max
        var ready = [Int32](repeating: never, count: board.places.count), answers: [Int32] = []
        for a in from where usable?[a.place] ?? true { ready[a.place] = min(ready[a.place], start + a.walk) }
        for _ in 1...TripSearch.mostRides {
            var reached = [Int32](repeating: never, count: board.places.count)
            for trip in trips {
                let line = board.lines[trip.line], run = line.runs[Int(trip.run)]
                if usable != nil, !line.stepFree { continue }
                var riding = false
                for i in run.indices {
                    let time = trip.start + run[i], place = line.stops[i]
                    if let usable, !usable[place] { continue }
                    if riding, line.canLeave[i], time < reached[place] { reached[place] = time }
                    if line.canBoard[i], ready[place] <= time { riding = true }
                }
            }
            for place in reached.indices where reached[place] < never {
                for link in board.links[place] where usable?[link.to] ?? true { ready[link.to] = min(ready[link.to], reached[place] + link.gap) }
            }
            let best = to.filter { reached[$0.place] < never }.map { reached[$0.place] + $0.walk }.min() ?? never
            answers.append(min(best, answers.last ?? never))
        }
        return answers
    }

    /// 500 trips take minutes, so that is for changes to the search: TRIPS=500 swift test -c release -Xswiftc -enable-testing --filter testMatchesBruteForce
    func testMatchesBruteForce() throws {
        let board = Self.board, count = ProcessInfo.processInfo.environment["TRIPS"].flatMap(Int.init) ?? 6
        var random = Seeded(state: 7), slowest = 0.0, total = 0.0, none = 0, rides: [Int: Int] = [:]
        for n in 0..<count {
            let now = Self.time(day: Int.random(in: 7..<14, using: &random), Double.random(in: 0..<24, using: &random))
            let days = try XCTUnwrap(Self.table.planningDays(at: now)).map { (period: 0, day: $0) }
            func end() -> [TripSearch.Approach] {
                let place = board.places.randomElement(using: &random)!.coordinate!
                let here = Coordinate(lat: place.lat + .random(in: -0.003...0.003, using: &random), lon: place.lon + .random(in: -0.003...0.003, using: &random))
                return JourneyPlanner.approaches(TripEnd(kind: .address, name: "", coordinate: here), here, on: board)
            }
            // Every third trip stays off two lines that many others use.
            let avoiding: Set<String> = n.isMultiple(of: 3) ? ["1", "504"] : []
            let from = end(), to = end(), usable = n.isMultiple(of: 2) ? nil : board.places.map(\.stepFree), began = Date()
            let search = TripSearch(board, days: days, at: now, avoiding: avoiding), paths = search.paths(from: from, to: to, usable: usable, stepFree: usable != nil)
            let took = Date().timeIntervalSince(began)
            slowest = max(slowest, took); total += took

            var trips: [(line: Int, start: Int32, run: Int32)] = []
            for (k, line) in board.lines.enumerated() where !avoiding.contains(line.route) {
                for (_, day) in days {
                    for (service, list) in line.trips where day.services.contains(service) {
                        for trip in list {
                            let start = trip.start + Int32(day.start.timeIntervalSince(search.base))
                            if start <= search.start + TripSearch.span { trips.append((k, start, trip.run)) }
                        }
                    }
                }
            }
            let truth = bruteForce(trips, from: from, to: to, start: search.start, usable: usable)
            var mine: [Int32] = []
            for k in 1...TripSearch.mostRides { mine.append(paths.last { $0.hops.count <= k }?.arrives ?? .max) }
            XCTAssertEqual(mine, truth, "trip \(n) at \(now)")
            if paths.isEmpty { none += 1 }
            rides[paths.last?.hops.count ?? 0, default: 0] += 1
            // The vehicles named really make that trip: same arrival, every change long enough, no time travel.
            for path in paths {
                let timed = try XCTUnwrap(search.timed(path, origins: from, usable: usable))
                XCTAssertEqual(timed.arrives, path.arrives)
                XCTAssertGreaterThanOrEqual(timed.leaves, search.start)
                var clock = search.start + timed.from.walk
                for (k, hop) in timed.hops.enumerated() {
                    let on = search.time(timed.rides[k], hop.line, hop.board, .none)!
                    XCTAssertGreaterThanOrEqual(on, clock)
                    if let usable { XCTAssertTrue(usable[board.lines[hop.line].stops[hop.board]] && usable[board.lines[hop.line].stops[hop.leave]] && board.lines[hop.line].stepFree) }
                    clock = search.time(timed.rides[k], hop.line, hop.leave, .none)!
                    if k + 1 < timed.hops.count { clock += search.link(hop, timed.hops[k + 1]).gap }
                }
            }
        }
        print("PLAN \(count) trips, search average \(Int(total / Double(count) * 1000)) ms, slowest \(Int(slowest * 1000)) ms, no trip \(none), by rides \(rides.sorted { $0.key < $1.key })")
    }

    func testWalksBetweenStopsAreAllFound() {
        let board = Self.board
        for here in stride(from: 0, to: board.places.count, by: 400) {
            let place = board.places[here]
            let near = board.places.indices.filter { $0 != here && board.places[$0].coordinate!.distance(to: place.coordinate!) <= TripBoard.reach }
            XCTAssertEqual(board.links[here].map(\.to).sorted(), (near + [here]).sorted())
        }
    }
}

/// The same numbers on every run.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
