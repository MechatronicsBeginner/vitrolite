import Foundation

/// What a widget shows: a station, or one direction from it.
struct BoardChoice: Hashable, Sendable {
    let station: String
    /// Nil for every direction.
    var pattern: String?

    /// Saved in the widget's settings: "Union", or "Union|1:0".
    var id: String { station + (pattern.map { "|" + $0 } ?? "") }

    init(station: String, pattern: String? = nil) { self.station = station; self.pattern = pattern }

    /// Nil when this version of the map has no such station or direction, so a widget never shows another one in its place.
    init?(id: String, in network: TransitNetwork) {
        guard let found = Self.all(at: String(id.prefix { $0 != "|" }), in: network).first(where: { $0.id == id }) else { return nil }
        self = found
    }

    /// The station, then each direction where there is more than one.
    static func all(at station: String, in network: TransitNetwork) -> [BoardChoice] {
        let patterns = network.patterns.filter { $0.boardingIndex(station) != nil }
        guard !patterns.isEmpty else { return [] }
        return [BoardChoice(station: station)] + (patterns.count > 1 ? patterns.map { BoardChoice(station: station, pattern: $0.id) } : [])
    }

    func detail(in network: TransitNetwork) -> String {
        guard let pattern = pattern.flatMap(network.pattern) else {
            return network.lines(at: station).map { "Line \($0.rawValue)" }.joined(separator: ", ") + ", all directions"
        }
        return "Line \(pattern.line.rawValue) toward \(pattern.terminus)"
    }

    /// Opens the app at this station.
    var link: URL {
        var parts = URLComponents()
        (parts.scheme, parts.host, parts.queryItems) = ("vitrolite", "station", [URLQueryItem(name: "name", value: station)])
        return parts.url!
    }
    static func station(in link: URL) -> String? {
        guard link.scheme == "vitrolite", link.host == "station" else { return nil }
        return URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
    }
}

/// What a widget shows from one moment until the next. iOS refreshes a widget when it likes, often much later than asked,
/// so everything it may have to show until then is worked out in advance, and it says so itself once that has run out.
struct StationBoard: Hashable, Sendable {
    struct Row: Hashable, Identifiable, Sendable {
        let id: String
        let line: TransitLine
        let terminus: String
        /// Nil when the source had no answer. Empty when it answered that there are no trains.
        let times: [Date]?
        let scheduled: Bool
    }
    enum Note: Hashable, Sendable {
        /// `gaps`: from the TTC's backup feed, which leaves trains out. `mixed`: some of the times are scheduled.
        case live(gaps: Bool, mixed: Bool)
        case scheduled, closed, noAnswer
        /// Everything known has passed.
        case expired
        case loading
    }
    let date: Date
    let choice: BoardChoice
    let rows: [Row]
    let note: Note
    /// When the TTC was last asked.
    let updated: Date

    /// Predictions are not trusted for longer than this, even if the last train they name has not come.
    static let trusted: TimeInterval = 30 * 60
    /// iOS draws every board in advance, in little memory.
    static let most = 50

    /// A shape with no times, while the first ones load.
    static func loading(_ choice: BoardChoice, in network: TransitNetwork, at now: Date) -> StationBoard {
        let rows = patterns(choice, in: network).map { Row(id: $0.id, line: $0.line, terminus: $0.terminus, times: nil, scheduled: false) }
        return StationBoard(date: now, choice: choice, rows: rows, note: .loading, updated: now)
    }

    static func patterns(_ choice: BoardChoice, in network: TransitNetwork) -> [Pattern] {
        network.patterns.filter { $0.boardingIndex(choice.station) != nil && (choice.pattern == nil || choice.pattern == $0.id) }
    }

    /// Every board from now on, and when to ask the TTC again.
    /// - Parameters:
    ///   - answers: live minutes by pattern, nil where there was no answer.
    ///   - stopped: lines whose live times stopped changing.
    static func timeline(_ choice: BoardChoice, in network: TransitNetwork, answers: [String: [Int]?], stopped: Set<TransitLine>, onBackup: Bool,
                         timetable: Timetable?, now: Date) -> (boards: [StationBoard], next: Date) {
        let patterns = patterns(choice, in: network)
        // A stopped line says nothing about the others here. Where it is the only one, the timetable has to say if it is closed.
        let working = patterns.filter { !stopped.contains($0.line) }, judged = working.isEmpty ? patterns : working
        let state = SubwayState(live: judged.map { answers[$0.id] ?? nil },
                                hours: timetable?.hours(judged.map { ($0.id, $0.boardingIndex(choice.station)) }, at: now))

        // "4 min" means 4.0 to 4.99, so the train is taken to come in the middle.
        let live = Dictionary(uniqueKeysWithValues: patterns.map { p in
            (p.id, (answers[p.id] ?? nil)?.map { now.addingTimeInterval((Double($0) + 0.5) * 60) })
        })
        let scheduled = Dictionary(uniqueKeysWithValues: patterns.map { p in
            (p.id, timetable?.departures(p.id, at: p.boardingIndex(choice.station)!, after: now, limit: most + 10))
        })
        // A line is live in all its directions or in none. It changes to the timetable when one direction has no live time left.
        var liveUntil: [TransitLine: Date] = [:]
        for (line, group) in Dictionary(grouping: patterns, by: \.line) {
            let known = group.compactMap { live[$0.id] ?? nil }
            guard state.opening == nil, !stopped.contains(line), !known.isEmpty else { continue }
            liveUntil[line] = min(known.compactMap(\.last).min() ?? .distantFuture, now.addingTimeInterval(trusted))
        }

        func board(at date: Date) -> StationBoard {
            func isLive(_ line: TransitLine) -> Bool { liveUntil[line].map { date < $0 } ?? false }
            let rows = patterns.map { p in
                let isLive = isLive(p.line), times = (isLive ? live : scheduled)[p.id] ?? nil
                return Row(id: p.id, line: p.line, terminus: p.terminus, times: times.map { Array($0.filter { $0 > date }.prefix(3)) }, scheduled: !isLive)
            }
            let liveRows = rows.filter { !$0.scheduled }
            let note: Note = if !liveRows.isEmpty { .live(gaps: onBackup, mixed: rows.contains { $0.scheduled && $0.times?.isEmpty == false }) }
                else if rows.allSatisfy({ $0.times?.isEmpty ?? true }) { liveUntil.isEmpty && date == now ? .noAnswer : .expired }
                else if let opening = state.opening, date < opening { .closed }
                else { .scheduled }
            return StationBoard(date: date, choice: choice, rows: rows, note: note, updated: now)
        }

        var changes = Set(liveUntil.values)
        for times in Array(live.values) + Array(scheduled.values) { changes.formUnion(times ?? []) }
        var boards = [board(at: now)]
        for date in changes.filter({ $0 > now }).sorted() {
            let next = board(at: date), last = boards[boards.count - 1]
            if next.rows == last.rows, next.note == last.note { continue }
            if boards.count == most - 1 || next.note == .expired {
                boards.append(StationBoard(date: date, choice: choice, rows: [], note: .expired, updated: now))
                break
            }
            boards.append(next)
        }
        // While the subway is closed there is nothing to ask for until just before it opens.
        let soon = now.addingTimeInterval(15 * 60)
        return (boards, max(soon, state.opening?.addingTimeInterval(-10 * 60) ?? soon))
    }
}

/// Loads boards by itself, from the files inside the widget and the TTC. It shares nothing with the app, which would take an App Group.
struct BoardLoader: Sendable {
    let network: TransitNetwork
    private let client: TransitClient
    private let timetables: TimetableStore
    private let bundled: Data?

    init(network: TransitNetwork, client: TransitClient, timetables: TimetableStore, bundled: Data?) {
        (self.network, self.client, self.timetables, self.bundled) = (network, client, timetables, bundled)
    }

    init(bundle: Bundle) throws {
        guard let url = bundle.url(forResource: "network", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
        let network = try TransitNetwork(json: Data(contentsOf: url))
        self.init(network: network, client: TransitClient(network: network, stops: [], lines: LineCheck(file: LineCheck.standardFile)),
                  timetables: TimetableStore(network: network, file: TimetableStore.standardFile),
                  bundled: bundle.url(forResource: "timetable", withExtension: "json").flatMap { try? Data(contentsOf: $0) })
    }

    func timeline(_ choice: BoardChoice) async -> (boards: [StationBoard], next: Date) {
        async let answers = client.departures(at: choice.station)
        async let timetable = timetable()
        let (live, scheduled) = await (answers, timetable)
        return StationBoard.timeline(choice, in: network, answers: live, stopped: await client.stoppedLines(), onBackup: await client.showsBackupTimes,
                                     timetable: scheduled, now: Date())
    }

    /// The timetable inside the widget runs out, so it fetches newer ones as the app does.
    func timetable() async -> Timetable? {
        let now = Date(), saved = UserDefaults.standard, good = "widgetTimetableChecked", tried = "widgetTimetableTried"
        let current = timetables.load(bundled: bundled, now: now)
        guard TimetableStore.isDue(lastGood: saved.object(forKey: good) as? Date, lastTry: saved.object(forKey: tried) as? Date, now: now) else { return current }
        saved.set(now, forKey: tried)
        guard let data = try? await client.cityFile("timetable.json"), let newest = try? timetables.adopt(data, over: current, now: now) else { return current }
        saved.set(now, forKey: good)
        return newest
    }
}
