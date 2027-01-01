import Foundation

/// A train whose position was worked out from arrival predictions.
///
/// The TTC publishes no GPS for rail. It only says "next train in 4, 8, 12 min" at
/// each platform. So we run the timetable backwards: if a platform is 30 minutes
/// along the line and a train is 4 minutes away, it is at the 26 minute mark.
/// Position is therefore measured in minutes of running time, and moving a train
/// forward in time is simple addition.
struct Train: Identifiable, Hashable, Sendable {
    let id: Int
    let pattern: String
    fileprivate(set) var position: Double
    fileprivate(set) var updated: Date
    fileprivate(set) var seen: Date
    /// How far the old estimate was from the new one. Fades out, so markers glide instead of jumping.
    fileprivate var residual: Double = 0

    func position(at now: Date) -> Double {
        let elapsed = now.timeIntervalSince(updated)
        return max(0, position + elapsed / 60 + residual * exp(-max(0, elapsed) / 3))
    }
}

enum TrainEstimator {
    /// "4, 8, 12" becomes [4, 8, 12].
    static func parse(_ text: String) -> [Int] {
        text.split(separator: ",").compactMap {
            let word = $0.trimmingCharacters(in: .whitespaces).lowercased()
            if ["due", "arriving", "now"].contains(word) { return 0 }
            return Double(word).flatMap { $0 >= 0 && $0 < 600 ? Int($0) : nil }
        }
    }

    /// Which platforms to ask. Every third is enough, because each reports three
    /// trains. The last stop is always included, so the end of the line is covered.
    static func sample(count: Int, step: Int = 3) -> [Int] {
        Array(stride(from: count - 1, to: 0, by: -step)).reversed()
    }

    /// Turns platform readings into train positions. Every platform ahead of a train
    /// reports it, so each one counts only trains between itself and the previous platform asked.
    static func locate(minutes: [Double], readings: [(index: Int, next: [Int])]) -> [Double] {
        var found: [Double] = [], from = 0.0
        for reading in readings.sorted(by: { $0.index < $1.index }) {
            let to = minutes[reading.index]
            // "4 min" means 4.0 to 4.99, so aim for the middle.
            found += reading.next.map { to - Double($0) - 0.5 }.filter { $0 >= from }
            from = to
        }
        found.sort()
        // Rounding can show a train on both sides of a boundary.
        var kept: [Double] = []
        for position in found where kept.last.map({ position - $0 >= 1.2 }) ?? true { kept.append(position) }
        return kept
    }
}

/// Keeps each train's identity between polls and smooths whole-minute jitter:
/// new = predicted + gain * (measured - predicted).
struct TrainTracker: Sendable {
    let gain: Double, gate: Double
    private let patience = 75.0
    private var nextID = 1
    private(set) var trains: [Train] = []

    /// The replay tests try other values than the app's.
    init(gain: Double = 0.35, gate: Double = 2.2) { self.gain = gain; self.gate = gate }

    mutating func update(pattern: Pattern, measured: [Double], now: Date) {
        var left = measured, kept: [Train] = []
        for var train in trains.sorted(by: { $0.position > $1.position }) {
            let shown = train.position(at: now)
            let predicted = train.position + now.timeIntervalSince(train.updated) / 60
            let best = left.indices.min { abs(left[$0] - predicted) < abs(left[$1] - predicted) }
            if let best, abs(left[best] - predicted) <= gate {
                let measured = left.remove(at: best)
                train.position = min(pattern.length, max(train.position, predicted + gain * (measured - predicted)))
                train.seen = now
            } else if now.timeIntervalSince(train.seen) < patience, predicted < pattern.length {
                train.position = predicted // missed once: coast
            } else {
                continue
            }
            train.updated = now
            train.residual = shown - train.position
            kept.append(train)
        }
        for position in left {
            kept.append(Train(id: nextID, pattern: pattern.id, position: position, updated: now, seen: now))
            nextID += 1
        }
        trains = kept.sorted { $0.position < $1.position }
    }
}
