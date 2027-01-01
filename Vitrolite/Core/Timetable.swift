import Foundation

/// The TTC's published subway and LRT timetable. Used only when no live source answers, and always labelled as scheduled.
struct Timetable: Codable, Sendable {
    /// One published timetable. The City posts the next one before it starts, so two can be here at once.
    struct Period: Codable, Sendable {
        struct Service: Codable, Sendable {
            /// Seven characters from Monday to Sunday, "1" where it runs.
            let days: String
            let from: String, to: String
            /// Dates it also runs, and dates it does not: how the TTC publishes holidays.
            let add: [String], drop: [String]

            func runs(on date: String, weekday: Int) -> Bool {
                if add.contains(date) { return true }
                if drop.contains(date) { return false }
                return from <= date && date <= to && Array(days)[weekday] == "1"
            }
        }
        struct Departures: Codable, Sendable {
            /// Seconds from the start of a trip to each boarding station. Nil where the trip does not stop.
            let runs: [[Int?]]
            /// By service: start of a trip in seconds, then the number of its run, then the next trip.
            let trips: [String: [Int]]
        }
        let from: String, to: String
        /// The day the City posted it.
        let published: String?
        let services: [String: Service]
        let patterns: [String: Departures]
    }
    let periods: [Period]

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        return calendar
    }()

    /// A day in Toronto the way the file writes it, such as "20270103".
    static func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", parts.year!, parts.month!, parts.day!)
    }

    /// Noon in Toronto on a day written that way, or nil if there is no such day.
    static func date(_ day: String) -> Date? {
        guard let number = Int(day) else { return nil }
        let parts = DateComponents(year: number / 10000, month: number / 100 % 100, day: number % 100, hour: 12)
        return calendar.date(from: parts).flatMap { self.day($0) == day ? $0 : nil }
    }

    /// The last day any timetable here covers.
    var lastDay: Date? { periods.map(\.to).max().flatMap(Self.date) }

    /// Scheduled times only stand in when nothing live answered, so the two never share a list.
    static func standsIn(for answers: some Collection<[Int]?>) -> Bool { !answers.isEmpty && answers.allSatisfy { $0 == nil } }

    /// The next departures from one station of a pattern, soonest first. Nil when the timetable does not say.
    func departures(_ pattern: String, at index: Int, after now: Date, limit: Int = 3) -> [Date]? {
        let calendar = Self.calendar
        var found: [Date] = []
        for offset in -1...1 {
            // Trains after midnight belong to the day before, so yesterday counts too. Timetable times are counted from
            // 12 hours before noon, which is not midnight on the two days a year when the clocks change.
            let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: offset, to: now)!)!
            let date = Self.day(noon), weekday = (calendar.component(.weekday, from: noon) + 5) % 7
            guard let period = periods.last(where: { $0.from <= date && date <= $0.to }), let board = period.patterns[pattern] else {
                // Without yesterday's timetable, last night's trains would be missing and the morning's would look like the next ones.
                if offset == -1, calendar.component(.hour, from: now) < 4 { return nil }
                if offset == 0, found.isEmpty { return nil }
                continue
            }
            let start = noon.addingTimeInterval(-12 * 3600)
            for (name, trips) in board.trips where period.services[name]?.runs(on: date, weekday: weekday) == true {
                for i in stride(from: 0, to: trips.count - 1, by: 2) {
                    let run = board.runs[trips[i + 1]]
                    guard run.indices.contains(index), let ride = run[index] else { continue }
                    let time = start.addingTimeInterval(Double(trips[i] + ride))
                    if time >= now { found.append(time) }
                }
            }
        }
        return found.isEmpty ? nil : Array(found.sorted().prefix(limit))
    }
}
