import Foundation

extension ServiceAlert {
    private func mentions(_ word: String) -> Bool { title.localizedCaseInsensitiveContains(word) }

    /// True unless the alert is only about an escalator. An accessibility alert that names neither counts as an
    /// outage, because sending someone to a station they cannot leave is worse than a detour.
    var isElevatorOutage: Bool { effect == "Accessibility" && (mentions("elevator") || !mentions("escalator")) }

    var heading: String {
        guard effect == "Accessibility" else { return effect }
        return mentions("elevator") ? "Elevator Outage" : mentions("escalator") ? "Escalator Outage" : effect
    }
}

extension TransitNetwork {
    /// The stations an alert is tied to. The TTC starts these titles with the station, as in "Museum: Escalator 2Y1E…",
    /// and that beats its platform list: it files Museum's alerts under Aga Khan Park & Museum as well.
    func stations(for alert: ServiceAlert) -> [String] {
        if alert.effect == "Accessibility", let colon = alert.title.firstIndex(of: ":") {
            let name = alert.title[..<colon].trimmingCharacters(in: .whitespaces)
            if let station = stationNames.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { return [station] }
        }
        return Set(alert.stops.compactMap(station(platform:))).sorted()
    }

    /// Elevator outages by station.
    func elevatorOutages(in alerts: [ServiceAlert]) -> [String: [ServiceAlert]] {
        var found: [String: [ServiceAlert]] = [:]
        for alert in alerts where alert.isElevatorOutage {
            for station in stations(for: alert) { found[station, default: []].append(alert) }
        }
        return found
    }

    /// Elevator alerts that fit no station we know, shown with step-free plans instead of being dropped.
    func unplacedElevatorOutages(in alerts: [ServiceAlert]) -> [ServiceAlert] {
        alerts.filter { $0.heading == "Elevator Outage" && stations(for: $0).isEmpty }
    }

    /// Alerts for a station's page: every elevator outage, then up to `limit` others. Elevator and escalator alerts
    /// often name another station as a direction ("Line 1 Finch via Union platform"), so their text is not searched.
    func alerts(_ alerts: [ServiceAlert], at station: String, limit: Int = 3) -> [ServiceAlert] {
        let word = "\\b" + NSRegularExpression.escapedPattern(for: station) + "\\b"
        let here = alerts.filter { alert in
            stations(for: alert).contains(station) ||
                (alert.effect != "Accessibility" && alert.title.range(of: word, options: [.regularExpression, .caseInsensitive]) != nil)
        }
        return here.filter(\.isElevatorOutage) + here.filter { !$0.isElevatorOutage }.prefix(limit)
    }
}

extension TripPlanner {
    typealias Option = (label: String, trip: Trip)

    /// Step-free trips that do not board, leave or change at a station with an elevator out, and the
    /// stations that were ruled out on the way: only those a trip would otherwise have used.
    func stepFreeOptions(from origin: String, to goal: String, outages: Set<String>, without lines: Set<TransitLine> = [], firstWait: [String: Double]?) -> (options: [Option], avoided: [String]) {
        var avoided: Set<String> = []
        while true {
            let found = options(from: origin, to: goal, stepFree: true, avoiding: avoided, without: lines, firstWait: firstWait)
            let blocked = Set(found.flatMap { $0.trip.legs.flatMap { [$0.from, $0.to] } }).intersection(outages)
            if blocked.isEmpty { return (found, avoided.sorted()) }
            avoided.formUnion(blocked)
        }
    }
}
