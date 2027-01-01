import Foundation

/// Every trip in the TTC's timetable: buses, streetcars, subway and LRT. For trip planning, so these are scheduled times, never live.
/// Read from trips.json, made by Tools/refresh.py. Reading it takes a moment: do it away from the main thread, and only when planning.
struct TripTable: CityFile {
    /// Trips of one route that call at the same stops.
    struct Pattern: Sendable {
        let route: String
        /// What the front of the vehicle says, such as "East - 504B King towards Broadview Station".
        let sign: String
        /// Whether the TTC marks these trips as wheelchair accessible. On 1 January 2027 it marked every streetcar trip as not
        /// accessible, which looks like a mistake in the data, so do not rely on this alone.
        let accessible: Bool
        /// In order, as positions in `Period.stops`. A stop can come twice, on a route that loops.
        let stops: [Int]
        /// Places in `stops` where nobody can get on, or get off. Nobody gets on at the last one either.
        let noBoarding: Set<Int>, noLeaving: Set<Int>
        /// Seconds from the start of a trip to each stop.
        let runs: [[Int32]]
        /// By service, in order of their start.
        let trips: [String: [Trip]]
    }
    struct Trip: Sendable, Equatable {
        /// Seconds from the start of the service day. Past 24:00 after midnight.
        let start: Int32
        let run: Int32
    }
    enum StepFree: Sendable { case yes, no, unknown }

    /// One published timetable.
    struct Period: Sendable {
        let from: String, to: String, published: String
        let services: [String: Timetable.Period.Service]
        /// Pole numbers, or the platform IDs of TransitNetwork for the subway and LRT. No number is used for both.
        let stops: [String]
        /// Whether the TTC marks each stop as wheelchair accessible. Stations go by `TransitNetwork.stepFree` instead.
        let access: [StepFree]
        let patterns: [Pattern]
    }
    let periods: [Period]
    var version: FileVersion { periods.last.map { FileVersion(from: $0.from, published: $0.published) }! }

    /// A service day that can still have trips on the road, and what runs on it.
    struct Day: Sendable {
        let period: Period
        /// Trip times count from here.
        let start: Date
        let services: Set<String>
    }

    /// Yesterday, whose night trips run on past midnight, today, and tomorrow. A day no timetable covers is left out.
    func days(at now: Date) -> [Day] {
        [-1, 0, 1].compactMap { offset in
            let day = Timetable.serviceDay(offset, from: now)
            guard let period = periods.last(where: { $0.from <= day.date && day.date <= $0.to }) else { return nil }
            return Day(period: period, start: day.start, services: Set(period.services.filter { $0.value.runs(on: day.date, weekday: day.weekday) }.keys))
        }
    }

    // MARK: Reading

    private struct File: Decodable {
        struct P: Decodable {
            let from: String, to: String, published: String?
            let services: [String: Timetable.Period.Service]
            let stops: [String], access: String, patterns: [R]
        }
        struct R: Decodable {
            let route: String, sign: String, access: Int
            let stops: [Int], runs: [[Int32]], trips: [String: [Int32]]
            let noBoarding: [Int]?, noLeaving: [Int]?
        }
        let periods: [P]
    }

    init(checking data: Data, now: Date) throws {
        let file = try JSONDecoder().decode(File.self, from: data).periods
        try Timetable.checkDates(file.map { ($0.from, $0.to) }, now: now)
        periods = try file.map { p in
            guard p.services.values.allSatisfy(\.isSound) else { throw CityFileProblem.services }
            guard Set(p.stops).count == p.stops.count, p.access.utf8.count == p.stops.count, !p.patterns.isEmpty else { throw CityFileProblem.stops }
            return Period(from: p.from, to: p.to, published: p.published ?? "", services: p.services, stops: p.stops,
                          access: p.access.map { $0 == "1" ? .yes : $0 == "2" ? .no : .unknown },
                          patterns: try p.patterns.enumerated().map { i, r in
                guard let pattern = Self.pattern(r, stops: p.stops.count, services: p.services) else { throw CityFileProblem.pattern(i) }
                return pattern
            })
        }
    }

    /// The file holds each number as its difference from the one before. Nil if they do not make sense.
    private static func pattern(_ r: File.R, stops count: Int, services: [String: Timetable.Period.Service]) -> Pattern? {
        guard let stops = sums(r.stops, in: 0...count - 1), stops.count > 1, !r.runs.isEmpty, !r.trips.isEmpty else { return nil }
        var runs: [[Int32]] = [], trips: [String: [Trip]] = [:]
        runs.reserveCapacity(r.runs.count)
        for run in r.runs {
            guard run.count == stops.count - 1, run.allSatisfy({ $0 >= 0 }), let times = sums([0] + run, in: 0...6 * 3600) else { return nil }
            runs.append(times)
        }
        for (service, list) in r.trips {
            guard services[service] != nil, !list.isEmpty, list.count.isMultiple(of: 2) else { return nil }
            var made: [Trip] = [], start: Int32 = 0
            made.reserveCapacity(list.count / 2)
            for i in stride(from: 0, to: list.count, by: 2) {
                guard (0...36 * 3600).contains(list[i]), runs.indices.contains(Int(list[i + 1])) else { return nil }
                start += list[i]
                guard start <= 36 * 3600 else { return nil }
                made.append(Trip(start: start, run: list[i + 1]))
            }
            trips[service] = made
        }
        return Pattern(route: r.route, sign: r.sign, accessible: r.access == 1, stops: stops, noBoarding: Set(r.noBoarding ?? []),
                       noLeaving: Set(r.noLeaving ?? []), runs: runs, trips: trips)
    }

    private static func sums<N: FixedWidthInteger>(_ steps: [N], in range: ClosedRange<N>) -> [N]? {
        var total: N = 0, made: [N] = []
        made.reserveCapacity(steps.count)
        for step in steps {
            let (next, overflow) = total.addingReportingOverflow(step)
            guard !overflow, range.contains(next) else { return nil }
            total = next
            made.append(next)
        }
        return made
    }
}
