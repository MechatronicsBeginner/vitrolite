import Foundation

/// Which alerts someone wants to hear about, and when. Days and hours are Toronto's, whatever the phone is set to.
struct AlertWatch: Codable, Hashable, Sendable {
    var isOn = false
    var lines: Set<TransitLine> = []
    var elevators = false
    /// 1 is Sunday, as in Calendar.
    var days: Set<Int> = [2, 3, 4, 5, 6]
    /// Minutes after midnight. An end at or before the start is on the next day.
    var start = 7 * 60, end = 19 * 60

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto")!
        return calendar
    }()
    /// iOS decides the real moment. This is only the soonest it may be.
    static let pause: TimeInterval = 15 * 60

    var endsNextDay: Bool { end <= start }

    var daysText: String {
        switch days {
        case []: "Never"
        case Set(1...7): "Every Day"
        case [2, 3, 4, 5, 6]: "Weekdays"
        case [1, 7]: "Weekends"
        default: days.sorted().map { Self.dayNames[$0 - 1].prefix(3) }.joined(separator: ", ")
        }
    }
    static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    /// Every watched stretch of time from yesterday, whose night may still be going on, to a week ahead.
    private func periods(around now: Date) -> [DateInterval] {
        guard isOn, !lines.isEmpty else { return [] }
        let calendar = Self.calendar, today = calendar.startOfDay(for: now)
        return (-1...7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today), days.contains(calendar.component(.weekday, from: day)),
                  let next = calendar.date(byAdding: .day, value: 1, to: day),
                  // By the clock on the wall, so a change to or from daylight time does not move the hours.
                  let from = calendar.date(bySettingHour: start / 60, minute: start % 60, second: 0, of: day),
                  let to = calendar.date(bySettingHour: end / 60, minute: end % 60, second: 0, of: endsNextDay ? next : day),
                  from < to else { return nil }
            return DateInterval(start: from, end: to)
        }
    }

    func covers(_ time: Date) -> Bool { periods(around: time).contains { $0.start <= time && time < $0.end } }

    /// The soonest the next check is any use. Nil when nothing is being watched.
    func nextCheck(after now: Date) -> Date? {
        let soonest = now.addingTimeInterval(Self.pause)
        return periods(around: now).first { $0.end > soonest }.map { max($0.start, soonest) }
    }

    /// The alerts on these lines. Elevator alerts name no line, so their station decides. Escalators are left out.
    func matching(_ alerts: [ServiceAlert], on network: TransitNetwork) -> [ServiceAlert] {
        alerts.filter { alert in
            if alert.effect == "Accessibility" { return elevators && alert.isElevatorOutage && !lines.isDisjoint(with: network.lines(for: alert)) }
            return lines.contains(where: alert.affects)
        }
    }
}

/// Which alerts have been sent or looked at, so nobody hears about the same one twice.
struct AlertMemory: Codable, Hashable, Sendable {
    struct Entry: Codable, Hashable, Sendable { var effect: String, seen: Bool, listed: Date }
    private(set) var entries: [ServiceAlert.ID: Entry] = [:]
    /// An alert can drop out of the feed and come back. After this long it counts as new.
    static let life: TimeInterval = 24 * 3600

    private func knows(_ alert: ServiceAlert) -> Bool { entries[alert.id]?.effect == alert.effect }

    /// Takes in a complete answer from the TTC. Returns the alerts that are over, whose notifications should go.
    mutating func update(with all: [ServiceAlert], now: Date) -> [ServiceAlert.ID] {
        for alert in all { entries[alert.id]?.listed = now }
        entries = entries.filter { now.timeIntervalSince($0.value.listed) < Self.life }
        return entries.keys.filter { id in !all.contains { $0.id == id } }.sorted()
    }

    /// The ones to notify about now: never sent or seen, or changed since, such as from delays to no service.
    mutating func takeNew(from matching: [ServiceAlert], now: Date) -> [ServiceAlert] {
        let new = matching.filter { !knows($0) }
        for alert in new { entries[alert.id] = Entry(effect: alert.effect, seen: false, listed: now) }
        return new
    }

    /// For an alert whose notification iOS did not take, so the next check tries again.
    mutating func forget(_ alert: ServiceAlert) { entries[alert.id] = nil }

    mutating func markSeen(_ alerts: [ServiceAlert], now: Date) {
        for alert in alerts { entries[alert.id] = Entry(effect: alert.effect, seen: true, listed: now) }
    }

    func unseen(in matching: [ServiceAlert]) -> [ServiceAlert] { matching.filter { !knows($0) || entries[$0.id]?.seen == false } }
}

/// A check that iOS let the app make in the background. They show how well alerts work without a server.
struct AlertCheck: Codable, Hashable, Sendable {
    var time: Date, answered: Bool

    static func recent(_ checks: [AlertCheck], now: Date) -> [AlertCheck] { checks.filter { now.timeIntervalSince($0.time) < 7 * 24 * 3600 } }
}

extension ServiceAlert {
    /// The words of a notification: a short title, and the TTC's own sentence without the part the title already says.
    func notification(on network: TransitNetwork) -> (title: String, body: String) {
        let heading = heading.capitalized
        var body = title
        func drop(_ start: String) { if body.hasPrefix(start) { body = String(body.dropFirst(start.count)) } }
        if effect == "Accessibility" {
            let stations = network.stations(for: self)
            if stations.count == 1 { drop(stations[0] + ": ") }
            return (stations.isEmpty ? heading : stations.joined(separator: ", ") + ": " + heading, body)
        }
        let lines = TransitLine.allCases.filter(affects)
        if lines.count == 1 { drop("Line \(lines[0].rawValue) \(lines[0].name): ") }
        return (Self.names(of: lines) + ": " + heading, body)
    }

    /// Such as "Line 1", "Lines 1 and 2" or "Lines 1, 2 and 4".
    static func names(of lines: [TransitLine]) -> String {
        let numbers = lines.map(\.rawValue)
        guard let last = numbers.last, numbers.count > 1 else { return "Line " + numbers.joined() }
        return "Lines " + numbers.dropLast().joined(separator: ", ") + " and " + last
    }
}

extension TransitNetwork {
    func lines(for alert: ServiceAlert) -> [TransitLine] { stations(for: alert).flatMap(lines(at:)) }
}
