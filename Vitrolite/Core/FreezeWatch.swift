import Foundation

/// Notices on the phone itself that a line's live times stopped changing, or that they change again, from the answers the
/// app gets anyway. The check in this repo (live-lines.yml) looks from outside, but GitHub does not always run it.
struct FreezeWatch: Codable, Sendable {
    enum Verdict: String, Codable, Sendable { case stopped, moving }

    private struct Reading: Codable {
        var text: String
        /// When this text was first and last seen, and how often.
        var since: Date, last: Date, count = 1
        /// It replaced another text, so this platform is known to change.
        var changed = false

        var isStill: Bool { count >= 3 && last.timeIntervalSince(since) >= FreezeWatch.long }
        /// Further trains are counted from a timetable and say less, so only a platform with a train soon is evidence.
        var isSoon: Bool { TrainEstimator.parse(text).first.map { $0 <= 30 } ?? false }
    }
    private struct Finding: Codable { let verdict: Verdict, made: Date }

    /// Every countdown with a train soon changes well within this.
    private static let long: TimeInterval = 100
    /// A line is judged on platforms read this recently, and never on fewer than four: a few can stand still, or move, by chance.
    private static let recent: TimeInterval = 60, enough = 4
    /// How long a verdict lasts once the line is no longer watched. Trust in a line fades sooner than distrust.
    private static let life: [Verdict: TimeInterval] = [.stopped: 6 * 3600, .moving: 600]

    private var readings: [TransitLine: [String: Reading]] = [:]
    private var findings: [TransitLine: Finding] = [:]

    /// - Parameter answer: what the TTC said for each platform of one line.
    mutating func saw(_ answer: [String: String], on line: TransitLine, at now: Date) {
        var known = (readings[line] ?? [:]).filter { (0...Self.life[.stopped]!).contains(now.timeIntervalSince($0.value.last)) }
        for (platform, text) in answer {
            if var old = known[platform], old.text == text {
                old.last = now
                old.count += 1
                known[platform] = old
            } else {
                known[platform] = Reading(text: text, since: now, last: now, changed: known[platform] != nil)
            }
        }
        readings[line] = known
        let seen = known.values.filter { now.timeIntervalSince($0.last) <= Self.recent && $0.isSoon }
        guard seen.count >= Self.enough else { return }
        if seen.filter(\.isStill).count * 2 >= seen.count {
            findings[line] = Finding(verdict: .stopped, made: now)
        } else if seen.filter({ $0.changed && !$0.isStill }).count * 10 >= seen.count * 7 {
            findings[line] = Finding(verdict: .moving, made: now)
        }
    }

    /// Nil when this phone has not seen enough to say.
    func verdict(on line: TransitLine, at now: Date) -> Verdict? {
        guard let found = findings[line], (0...Self.life[found.verdict]!).contains(now.timeIntervalSince(found.made)) else { return nil }
        return found.verdict
    }
}
