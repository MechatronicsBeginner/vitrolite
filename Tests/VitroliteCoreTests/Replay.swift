import Foundation
@testable import VitroliteCore

/// Replays a recording made by Tools/log_trains.py through the app's own estimator and scores it against what the trains then did.
///
/// What counts as the truth: a train reached a platform when it dropped off that platform's countdown. That comes from the
/// same TTC system as the predictions, so it shows how well the app reads the TTC, not whether the TTC is right.

/// One direction of a line at one moment. A platform the TTC left out is missing, as in the app.
struct Reading { let time: Double, next: [String: [Int]] }

struct TrainLog {
    private(set) var readings: [String: [Reading]] = [:] // by pattern ID, in time order
    private(set) var failures = 0

    init(_ text: String, network: TransitNetwork) throws {
        struct Row: Decodable { let t: Double; let lines: [String]; let set: [String: String?]?; let error: String? }
        var known: [String: [Int]] = [:]
        for line in text.split(separator: "\n") {
            let row = try JSONDecoder().decode(Row.self, from: Data(line.utf8))
            guard let changed = row.set else { failures += 1; continue }
            for (platform, times) in changed { known[platform] = times.map(TrainEstimator.parse) }
            for pattern in network.patterns where row.lines.contains(pattern.line.rawValue) {
                let next = known.filter { pattern.platforms.contains($0.key) }
                readings[pattern.id, default: []].append(Reading(time: row.t, next: next))
            }
        }
    }
}

/// One real train, as the times it reached each platform.
struct Run {
    var stops: [(index: Int, time: Double)]

    func reached(_ index: Int) -> Double? { stops.first { $0.index == index }?.time }

    /// Where it was, in minutes along the line, or nil before its first platform and after its last.
    func position(at time: Double, minutes: [Double]) -> Double? {
        guard let after = stops.firstIndex(where: { $0.time > time }), after > 0 else { return nil }
        let a = stops[after - 1], b = stops[after]
        return minutes[a.index] + (minutes[b.index] - minutes[a.index]) * (time - a.time) / (b.time - a.time)
    }
}

enum Truth {
    /// When the first train on a countdown left it. "0, 5, 9" then "5, 9" is an arrival; "1, 5" then "0, 5" is not.
    static func arrivals(at platform: String, in readings: [Reading]) -> [Double] {
        var found: [Double] = [], last: (time: Double, next: [Int])?
        for reading in readings {
            guard let next = reading.next[platform] else { last = nil; continue }
            defer { last = (reading.time, next) }
            // After a long gap there is no telling when it went.
            guard let last, let first = last.next.first, first <= 1, reading.time - last.time < 90 else { continue }
            let elapsed = (reading.time - last.time) / 60
            func misfit(_ old: ArraySlice<Int>) -> Double {
                let pairs = zip(next, old).map { abs(Double($0) - max(0, Double($1) - elapsed)) }
                return pairs.isEmpty ? .infinity : pairs.reduce(0, +) / Double(pairs.count)
            }
            let left = last.next.count == 1 ? next.first.map { $0 > first + 2 } ?? true : next.isEmpty || misfit(last.next.dropFirst()) < misfit(last.next[...])
            if left { found.append((last.time + reading.time) / 2) }
        }
        return found
    }

    /// Joins arrivals at one platform after another into trains. Trains cannot overtake, so the closest fit wins.
    static func runs(_ pattern: Pattern, _ readings: [Reading]) -> [Run] {
        var runs: [Run] = []
        for index in pattern.stations.indices.dropLast() {
            let times = arrivals(at: pattern.platforms[index], in: readings)
            var links: [(run: Int, time: Int, off: Double)] = []
            for (r, run) in runs.enumerated() {
                guard let last = run.stops.last, index - last.index <= 3 else { continue }
                let expected = last.time + (pattern.minutes[index] - pattern.minutes[last.index]) * 60
                for (t, time) in times.enumerated() where time > last.time && abs(time - expected) < 180 { links.append((r, t, abs(time - expected))) }
            }
            var usedRuns = Set<Int>(), usedTimes = Set<Int>()
            for link in links.sorted(by: { $0.off < $1.off }) where !usedRuns.contains(link.run) && !usedTimes.contains(link.time) {
                usedRuns.insert(link.run); usedTimes.insert(link.time)
                runs[link.run].stops.append((index, times[link.time]))
            }
            for (t, time) in times.enumerated() where !usedTimes.contains(t) { runs.append(Run(stops: [(index, time)])) }
        }
        // Two platforms or fewer is more likely a miscount than a train.
        return runs.filter { $0.stops.count >= 3 }
    }
}

struct Settings { var gain = TrainTracker().gain, gate = TrainTracker().gate, step = 3, every = 15.0 }

struct Score {
    /// Minutes the train came later than we said it would, about 5 minutes ahead. Negative is early.
    var errors: [Double] = []
    /// Minutes the train was behind where we drew it.
    var drawn: [Double] = []
    /// Same as `errors` for a station's own countdown when it says 4 or 5 minutes, to compare with.
    var countdown: [Double] = []
    /// Counted away from the two ends of the line, where a train is only half visible to us.
    var shown = 0, phantoms = 0, real = 0, missed = 0, swaps = 0

    static func + (a: Score, b: Score) -> Score {
        Score(errors: a.errors + b.errors, drawn: a.drawn + b.drawn, countdown: a.countdown + b.countdown,
              shown: a.shown + b.shown, phantoms: a.phantoms + b.phantoms, real: a.real + b.real, missed: a.missed + b.missed, swaps: a.swaps + b.swaps)
    }
    static func middle(_ values: [Double], _ part: Double = 0.5) -> Double {
        values.isEmpty ? .nan : values.sorted()[min(values.count - 1, Int(Double(values.count) * part))]
    }
    static func summary(_ errors: [Double]) -> String {
        let size = errors.map { abs($0) }, near = size.filter { $0 <= 1 }.count
        return String(format: "n %5d  typical %.2f  worst tenth %.2f  lean %+.2f  within 1 min %3.0f%%", errors.count, middle(size), middle(size, 0.9),
                      middle(errors), 100 * Double(near) / Double(max(1, errors.count)))
    }
    var phantom: Double { Double(phantoms) / Double(max(1, shown)) }
    var missing: Double { Double(missed) / Double(max(1, real)) }
    var text: String {
        Self.summary(errors) + String(format: " | drawn off by %.2f  phantom %.0f%%  missing %.0f%%  swaps %d", Self.middle(drawn.map { abs($0) }), 100 * phantom, 100 * missing, swaps)
    }
}

enum Replay {
    static func score(_ pattern: Pattern, _ readings: [Reading], _ settings: Settings = Settings()) -> Score {
        var score = Score(), tracker = TrainTracker(gain: settings.gain, gate: settings.gate)
        guard let first = readings.first?.time, let last = readings.last?.time else { return score }
        let runs = Truth.runs(pattern, readings), minutes = pattern.minutes
        let asked = TrainEstimator.sample(count: pattern.stations.count, step: settings.step)
        var lastPoll = -Double.infinity, owner: [Int: Int] = [:]
        for reading in readings where reading.time - lastPoll >= settings.every - 3 {
            lastPoll = reading.time
            let heard = asked.compactMap { i in reading.next[pattern.platforms[i]].map { (index: i, next: $0) } }
            tracker.update(pattern: pattern, measured: TrainEstimator.locate(minutes: minutes, readings: heard), now: Date(timeIntervalSince1970: reading.time))
            // Judge what is on screen between two polls, once the marker has finished gliding. The start has no
            // tracker history and the end has no later arrivals to check against.
            let now = reading.time + 10
            guard now > first + 180, now < last - 720 else { continue }
            let real = runs.enumerated().compactMap { r, run in run.position(at: now, minutes: minutes).map { (run: r, position: $0) } }
            let shown = tracker.trains.map { (id: $0.id, position: $0.position(at: Date(timeIntervalSince1970: now))) }
            var links: [(id: Int, at: Double, run: Int, off: Double)] = []
            for s in shown { for r in real where abs(s.position - r.position) < 3 { links.append((s.id, s.position, r.run, s.position - r.position)) } }
            links.sort { abs($0.off) < abs($1.off) }
            var ids = Set<Int>(), used = Set<Int>()
            for link in links where !ids.contains(link.id) && !used.contains(link.run) {
                ids.insert(link.id); used.insert(link.run)
                score.drawn.append(link.off)
                if let before = owner[link.run], before != link.id { score.swaps += 1 }
                owner[link.run] = link.id
                let ahead = minutes.indices.dropLast().min { abs(minutes[$0] - link.at - 5) < abs(minutes[$1] - link.at - 5) }!
                if abs(minutes[ahead] - link.at - 5) <= 1.5, let arrived = runs[link.run].reached(ahead) {
                    score.errors.append((arrived - now) / 60 - (minutes[ahead] - link.at))
                }
            }
            let inside = 1...(minutes[minutes.count - 2] - 1)
            for s in shown where inside.contains(s.position) { score.shown += 1; if !ids.contains(s.id) { score.phantoms += 1 } }
            for r in real where inside.contains(r.position) { score.real += 1; if !used.contains(r.run) { score.missed += 1 } }
        }
        for platform in pattern.platforms.dropLast() {
            let arrivals = Truth.arrivals(at: platform, in: readings)
            for reading in readings where reading.time > first + 180 && reading.time < last - 720 {
                let later = arrivals.filter { $0 > reading.time }
                for (said, came) in zip(reading.next[platform] ?? [], later) where said == 4 || said == 5 {
                    score.countdown.append((came - reading.time) / 60 - Double(said) - 0.5)
                }
            }
        }
        return score
    }

    /// The whole report: each line as the app is now, then one setting changed at a time.
    static func report(_ log: TrainLog, network: TransitNetwork) -> String {
        // A direction where no train could be followed has no truth to score against, so it would only blur the totals.
        let followed = Set(network.patterns.map(\.id).filter { id in !Truth.runs(network.pattern(id)!, log.readings[id] ?? []).isEmpty })
        func all(_ settings: Settings, _ line: TransitLine? = nil) -> Score {
            network.patterns.filter { line == nil ? followed.contains($0.id) : $0.line == line }
                .map { score($0, log.readings[$0.id] ?? [], settings) }.reduce(Score(), +)
        }
        var out = ["Minutes, about 5 minutes ahead. \(log.failures) failed requests."]
        for line in TransitLine.allCases {
            let score = all(Settings(), line)
            // If few arrivals join up into trains, the scores below them mean little.
            var trains = 0, joined = 0, arrivals = 0, platforms = 0, frozen = 0
            for p in network.patterns(on: line) {
                let readings = log.readings[p.id] ?? [], runs = Truth.runs(p, readings)
                platforms += p.platforms.count
                frozen += p.platforms.filter { stop in readings.allSatisfy { $0.next[stop] == readings[0].next[stop] } }.count
                trains += runs.count
                joined += runs.reduce(0) { $0 + $1.stops.count }
                arrivals += p.platforms.dropLast().reduce(0) { $0 + Truth.arrivals(at: $1, in: readings).count }
            }
            out.append("Line \(line.rawValue)  \(trains) trains followed, \(joined) of \(arrivals) arrivals, \(frozen) of \(platforms) platforms never changed")
            out += ["        app        " + score.text, "        countdown  " + Score.summary(score.countdown)]
        }
        out.append("All     as now     " + all(Settings()).text)
        for gain in [0.2, 0.5, 0.7, 1] { out.append("gain \(gain)          " + all(Settings(gain: gain)).text) }
        for gate in [1.2, 1.7, 3] { out.append("gate \(gate)          " + all(Settings(gate: gate)).text) }
        for step in [1, 2, 5] { out.append("every \(step) platforms  " + all(Settings(step: step)).text) }
        for every in [30.0, 60] { out.append("every \(Int(every)) seconds " + all(Settings(every: every)).text) }
        return out.joined(separator: "\n")
    }
}
