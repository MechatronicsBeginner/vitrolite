import Foundation

/// A downloaded timetable is only used after these checks. Without them a damaged file could crash the app or show wrong times.
enum TimetableProblem: Error, Equatable {
    case service(String), pattern(String)
}

extension Timetable {
    /// Reads a file and refuses it unless it fits this app's stations.
    init(checking data: Data, for network: TransitNetwork, now: Date) throws {
        self = try JSONDecoder().decode(Timetable.self, from: data)
        try Self.checkDates(periods.map { ($0.from, $0.to) }, now: now)
        for period in periods {
            for (name, service) in period.services where !service.isSound { throw TimetableProblem.service(name) }
            // A station added to a line moves every later one along, so a file made for another version of the map is useless.
            for pattern in network.patterns {
                guard let board = period.patterns[pattern.id], board.fits(stations: pattern.stations.count - 1, services: period.services) else {
                    throw TimetableProblem.pattern(pattern.id)
                }
            }
        }
    }

    /// The dates of the timetables in any of the City files: real days, in order, and not years ahead.
    static func checkDates(_ periods: [(from: String, to: String)], now: Date) throws {
        guard !periods.isEmpty else { throw CityFileProblem.empty }
        // A mistyped year would otherwise count as the newest timetable for good.
        let horizon = day(now.addingTimeInterval(200 * 86400))
        guard periods.allSatisfy({ isDay($0.from) && isDay($0.to) && $0.from <= $0.to && $0.from < horizon }),
              zip(periods, periods.dropFirst()).allSatisfy({ $0.from < $1.from }) else { throw CityFileProblem.dates }
    }

    /// The newer file's timetables, plus any from the older one that were still running before they start.
    /// Which one is used on a given day is decided by the dates, in `departures`.
    func combined(with other: Timetable, now: Date) -> Timetable {
        let (old, new) = isOlder(than: other) ? (self, other) : (other, self)
        guard let start = new.periods.first?.from else { return old }
        let yesterday = Self.day(now.addingTimeInterval(-86400)) // trains after midnight belong to the day before
        return Timetable(periods: old.periods.filter { $0.from < start && $0.to >= yesterday } + new.periods)
    }

    private func isOlder(than other: Timetable) -> Bool {
        guard let mine = version, let theirs = other.version else { return periods.isEmpty }
        return mine < theirs
    }
    var version: FileVersion? { periods.last.map { FileVersion(from: $0.from, published: $0.published ?? "") } }

    fileprivate static func isDay(_ text: String) -> Bool {
        guard text.utf8.count == 8, text.utf8.allSatisfy({ (48...57).contains($0) }) else { return false }
        return date(text) != nil
    }
}

extension Timetable.Period.Service {
    var isSound: Bool {
        days.utf8.count == 7 && days.allSatisfy { $0 == "0" || $0 == "1" } && ([from, to] + add + drop).allSatisfy(Timetable.isDay)
    }
}

private extension Timetable.Period.Departures {
    func fits(stations: Int, services: [String: Timetable.Period.Service]) -> Bool {
        guard trips.contains(where: { !$0.value.isEmpty }), trips.keys.allSatisfy({ services[$0] != nil }) else { return false }
        for run in runs {
            let rides = run.compactMap { $0 }
            guard run.count == stations, rides.allSatisfy({ (0...6 * 3600).contains($0) }),
                  zip(rides, rides.dropFirst()).allSatisfy({ $0 <= $1 }) else { return false }
        }
        for list in trips.values {
            guard list.count.isMultiple(of: 2) else { return false }
            for i in stride(from: 0, to: list.count, by: 2) {
                guard (0...36 * 3600).contains(list[i]), runs.indices.contains(list[i + 1]) else { return false }
            }
        }
        return (0..<stations).allSatisfy { i in runs.contains { $0[i] != nil } }
    }
}

/// Keeps the newest good timetable on the phone. The one inside the app always remains as the fallback.
struct TimetableStore: Sendable {
    let network: TransitNetwork
    let file: URL

    static var standardFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("timetable.json")
    }

    /// Twice a day is enough: the City posts a new timetable days before it starts. After a failure, try again in an hour.
    static func isDue(lastGood: Date?, lastTry: Date?, now: Date) -> Bool {
        func passed(_ date: Date?, _ wait: TimeInterval) -> Bool {
            guard let date else { return true }
            return now.timeIntervalSince(date) >= wait || date > now // the phone's clock was moved back
        }
        return passed(lastGood, 12 * 3600) && passed(lastTry, 3600)
    }

    /// The bundled timetable with the downloaded one, if that is still good for this version of the app.
    func load(bundled: Data?, now: Date) -> Timetable? {
        let files = [bundled, try? Data(contentsOf: file)].compactMap { data in data.flatMap { try? Timetable(checking: $0, for: network, now: now) } }
        guard let first = files.first else { return nil }
        return files.dropFirst().reduce(first) { $0.combined(with: $1, now: now) }
    }

    /// Checks a download, then saves and returns what the app should use from now on. Throws, and changes nothing, if it is no good.
    func adopt(_ data: Data, over current: Timetable?, now: Date) throws -> Timetable {
        let new = try Timetable(checking: data, for: network, now: now)
        let result = current?.combined(with: new, now: now) ?? new
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(result).write(to: file, options: .atomic)
        return result
    }
}
