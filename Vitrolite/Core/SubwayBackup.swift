import Foundation

/// The TTC's official subway feed, used when the usual source fails. It often answers with no trains at all,
/// so an empty answer is asked again and never reported as "no trains".
actor SubwayBackup {
    private let feed: @Sendable () async throws -> Data
    private let pause: TimeInterval
    private let recent: ShortCache<GTFSRealtime.Subway>
    private var last: GTFSRealtime.Subway?
    /// Times are refused once the feed's own clock is this far behind.
    static let oldest: TimeInterval = 90

    init(pause: TimeInterval, life: TimeInterval = 15, feed: @escaping @Sendable () async throws -> Data) {
        self.pause = pause
        self.feed = feed
        recent = ShortCache(life: life)
    }

    /// Minutes to the next trains. Platforms the feed says nothing about are left out, because its gaps are not "no trains".
    func minutes(at platforms: [String]) async throws -> [String: [Int]] {
        let answer = try await recent.value("subway") { try await self.ask() }, now = Date()
        var found: [String: [Int]] = [:]
        for platform in platforms {
            let next = (answer.times[platform] ?? []).filter { $0 > now.addingTimeInterval(-30) }
            if !next.isEmpty { found[platform] = next.prefix(3).map { max(0, Int($0.timeIntervalSince(now) / 60)) } }
        }
        return found
    }

    private func ask() async throws -> GTFSRealtime.Subway {
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(pause * 1_000_000_000)) }
            // A feed that cannot be reached or read is not worth two more tries. An empty one is.
            guard let answer = try? GTFSRealtime.subway(try await feed(), now: Date()) else { break }
            if usable(answer) { last = answer; return answer }
        }
        if let last, usable(last) { return last }
        throw TransitError.noAnswer
    }

    private func usable(_ answer: GTFSRealtime.Subway) -> Bool {
        !answer.times.isEmpty && Date().timeIntervalSince(answer.made) < Self.oldest
    }
}

/// Remembers when the usual subway source failed, so the app stops waiting for it, and when the backup last filled in.
actor SubwaySourceStatus {
    private var failed = Date.distantPast, backup = Date.distantPast
    private let rest: TimeInterval
    init(rest: TimeInterval) { self.rest = rest }

    func mainFailed() { failed = Date() }
    func backupAnswered() { backup = Date() }
    var mainIsResting: Bool { Date().timeIntervalSince(failed) < rest }
    /// Times stay on screen for up to half a minute after they were fetched, so this outlasts them.
    var showsBackup: Bool { Date().timeIntervalSince(backup) < 60 }
}
