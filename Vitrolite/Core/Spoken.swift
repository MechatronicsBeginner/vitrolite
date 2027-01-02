import Foundation

/// A route as people say it: "Line 2", "501 Queen" or "72C".
struct RouteChoice: Hashable, Sendable {
    /// The route number the TTC uses.
    let route: String
    /// "C" in 72C. The live feed never says which branch a vehicle is on.
    var branch = ""
    let name: String

    var id: String { route + branch }
    var line: TransitLine? { TransitLine(rawValue: route) }
    /// "Line 2 Bloor-Danforth" or "72C Pape".
    var title: String { (line == nil ? id : "Line " + route) + (name.isEmpty ? "" : " " + name) }
    /// For the middle of a sentence: "Line 2" or "the 72C".
    var spoken: String { line == nil ? "the " + id : "Line " + route }

    /// Nil for a route this version does not know, so that Siri never answers about another one in its place.
    init?(id: String, names: [String: String]) {
        let digits = String(id.prefix { $0.isNumber }), letters = id.dropFirst(digits.count).uppercased()
        guard !digits.isEmpty, letters.count <= 1, letters.allSatisfy(\.isLetter) else { return nil }
        if let line = TransitLine(rawValue: digits) {
            guard letters.isEmpty else { return nil }
            (route, name) = (digits, line.name)
        } else {
            guard let name = names[digits], !name.lowercased().contains("shuttle") else { return nil }
            (route, branch, self.name) = (digits, letters, name)
        }
    }

    /// The subway and LRT, then streetcars.
    static func usual(_ names: [String: String]) -> [RouteChoice] {
        (TransitLine.allCases.map(\.rawValue) + names.keys.filter(Route.isStreetcar).sorted()).compactMap { RouteChoice(id: $0, names: names) }
    }

    /// Streetcars, then buses, for a list to pick from. Part of a number is enough, so "54" finds the 354 and 954 as well:
    /// night and express buses on the same street have numbers of their own.
    static func surface(_ text: String, names: [String: String]) -> [RouteChoice] {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !["route", "the", "bus", "streetcar"].contains($0) }
        return sorted(names.keys).compactMap { RouteChoice(id: $0, names: names) }.filter { route in
            route.line == nil && words.allSatisfy { route.route.contains($0) || route.name.lowercased().contains($0) }
        }
    }

    /// Streetcars, then buses, by number.
    static func sorted(_ routes: some Sequence<String>) -> [String] {
        routes.sorted { (Route.isStreetcar($0) ? 0 : 1, Int($0) ?? .max, $0) < (Route.isStreetcar($1) ? 0 : 1, Int($1) ?? .max, $1) }
    }

    /// Finds "Line 2", "2", "72C", "the 501", "Queen" and "Bloor-Danforth line".
    static func search(_ text: String, names: [String: String]) -> [RouteChoice] {
        let fillers: Set = ["line", "route", "the", "bus", "streetcar", "subway", "lrt", "train"]
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !fillers.contains($0) }
        guard !words.isEmpty else { return [] }
        if let exact = words.compactMap({ RouteChoice(id: $0, names: names) }).first { return [exact] }
        return (TransitLine.allCases.map(\.rawValue) + names.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) })
            .reduce(into: [RouteChoice]()) { found, id in
                guard !found.contains(where: { $0.route == id }), let route = RouteChoice(id: id, names: names) else { return }
                if words.allSatisfy(route.name.lowercased().contains) { found.append(route) }
            }
    }
}

/// When one route leaves one stop.
struct StopDepartures: Hashable, Sendable {
    let stop: Stop, route: String
    let times: [Date]
}

extension TransitNetwork {
    /// The bays and street stops that belong to a station. Their names say so, in the TTC's several ways.
    func stops(of station: String, in stops: [Stop]) -> [Stop] {
        // The TTC's stop names still use two stations' old names.
        let names = [station, Self.formerNames[station]].compactMap { $0 }.map { $0 + " Station" }
        return stops.filter { stop in
            names.contains { name in
                guard let found = stop.name.range(of: name) else { return false }
                // "Lawrence West Station" is not "West Station", but "- Bay Station", "(Bay Station)" and "at Bay Station" are all Bay.
                let before = stop.name[..<found.lowerBound]
                return before.isEmpty || ["- ", "(", " at "].contains(where: before.hasSuffix)
            }
        }
    }
}

extension TripTable {
    /// Scheduled departures of a route from any of these stops, soonest first. Nil when no timetable here covers that time.
    /// - Parameter branch: "C" for 72C only, or "" for every branch.
    func departures(of route: String, branch: String, from stops: [Stop], after now: Date, limit: Int = 3) -> [StopDepartures]? {
        guard let days = planningDays(at: now) else { return nil }
        let poles = Dictionary(stops.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [String: Set<Date>] = [:]
        for day in days {
            for pattern in day.period.patterns where pattern.route == route {
                guard branch.isEmpty || pattern.sign.split(separator: " ").contains(where: { $0 == route + branch }) else { continue }
                // Nobody gets on at the last stop.
                for (i, stop) in pattern.stops.enumerated().dropLast() where !pattern.noBoarding.contains(i) {
                    let code = day.period.stops[stop]
                    guard poles[code] != nil else { continue }
                    for service in day.services {
                        for trip in pattern.trips[service] ?? [] {
                            let time = day.start + Double(trip.start + pattern.runs[Int(trip.run)][i])
                            if time >= now { found[code, default: []].insert(time) }
                        }
                    }
                }
            }
        }
        return found.map { StopDepartures(stop: poles[$0.key]!, route: route, times: Array($0.value.sorted().prefix(limit))) }.sorted { $0.times[0] < $1.times[0] }
    }
}

extension TransitClient {
    /// Live departures from these stops, soonest first. A vehicle that ends its trip at a stop is left out, because nobody can board it.
    func departures(of route: String?, from stops: [Stop], now: Date = Date()) async throws -> [StopDepartures] {
        let poles = Dictionary(stops.map { ($0.code, $0) }, uniquingKeysWith: { a, _ in a })
        struct Key: Hashable { let pole: String, route: String }
        var found: [Key: [Date]] = [:]
        for trip in try await surfaceTrips() where route == nil || trip.route == route {
            for call in trip.calls.dropLast() where poles[call.stop] != nil && call.time > now - 30 {
                found[Key(pole: call.stop, route: trip.route), default: []].append(call.time)
            }
        }
        return found.map { StopDepartures(stop: poles[$0.key.pole]!, route: $0.key.route, times: Array($0.value.sorted().prefix(3))) }
            .sorted { ($0.times[0], $0.route) < ($1.times[0], $1.route) }
    }
}

extension StationBoard {
    /// Only one line's trains, with a note that fits what is left.
    func only(_ line: TransitLine) -> StationBoard {
        let kept = rows.filter { $0.line == line }
        var note = note
        if case .live(let gaps, _) = note {
            let live = kept.contains { !$0.scheduled }, scheduled = kept.contains { $0.scheduled && $0.times?.isEmpty == false }
            note = live ? .live(gaps: gaps, mixed: scheduled) : scheduled ? .scheduled : .noAnswer
        }
        return StationBoard(date: date, choice: choice, rows: kept, note: note, updated: updated)
    }
}

/// Sentences for Siri, for someone who may only hear them. They keep the app's rules: a scheduled time says so, a source that failed
/// is never "no trains", and no alerts is not a promise of no delays.
enum Spoken {
    /// "in 3 and 8 minutes" for live times, or "at 8:42 AM and 8:47 AM, scheduled".
    static func times(_ times: [Date], scheduled: Bool, from now: Date) -> String {
        let next = times.prefix(2)
        if scheduled { return "at " + next.map(Clock.text).joined(separator: " and ") + ", scheduled" }
        let minutes = next.map { max(0, Int($0.timeIntervalSince(now) / 60)) }
        guard let first = minutes.first else { return "" }
        guard minutes.count > 1 else { return first == 0 ? "now" : "in \(first) minute\(first == 1 ? "" : "s")" }
        return first == 0 ? "now and in \(minutes[1]) minute\(minutes[1] == 1 ? "" : "s")" : "in \(first) and \(minutes[1]) minutes"
    }

    static func trains(_ board: StationBoard) -> String {
        let station = board.choice.station, lines = Set(board.rows.map(\.line))
        guard !board.rows.isEmpty else { return "No line leaves from \(station)." }
        var said: [String] = []
        switch board.note {
        case .closed: said.append("No trains are running at \(station) now. The first ones are scheduled.")
        case .noAnswer, .expired, .loading: return "The TTC's train times are not answering for \(station), and the app has no timetable for now."
        case .scheduled: said.append("There are no live times for \(station) now.")
        case .live(let gaps, _): if gaps { said.append("The TTC's usual source is down, and its backup leaves some trains out.") }
        }
        for row in board.rows {
            let toward = (lines.count > 1 || said.isEmpty ? "Line \(row.line.rawValue) toward " : "Toward ") + row.terminus
            guard let times = row.times else { said.append("\(toward), no answer."); continue }
            said.append(times.isEmpty ? "\(toward), no trains due." : "\(toward) \(Self.times(times, scheduled: row.scheduled, from: board.date)).")
        }
        return said.joined(separator: " ")
    }

    /// - Parameters:
    ///   - live: nil when the live feed did not answer.
    ///   - scheduled: what the timetable says, asked for only when there is nothing live. Nil when it does not cover today.
    static func buses(_ route: RouteChoice?, at place: String, live: [StopDepartures]?, scheduled: [StopDepartures]?, now: Date) -> String {
        let what = route.map { $0.spoken } ?? "any route"
        let list = live.flatMap { $0.isEmpty ? nil : $0 }
        guard let found = list ?? scheduled, !found.isEmpty else {
            if live == nil { return "The TTC's live times are not answering for \(what) at \(place)" + (scheduled == nil ? "." : ", and the timetable has none soon.") }
            return "The TTC shows no live times for \(what) at \(place)" + (scheduled == nil ? "." : ", and the timetable has none soon.")
        }
        var said = list != nil ? [] : [live == nil ? "The TTC's live times are not answering." : "There are no live times now."]
        for next in found.prefix(3) {
            // The live feed only knows the number, so a branch must not be promised.
            let number = list != nil ? next.route : next.route + (route?.branch ?? "")
            let bay = bay(next.stop.name), from = bay ?? (found.count > 1 ? next.stop.name : place)
            said.append("The \(number) leaves \(from) \(times(next.times, scheduled: list == nil, from: now)).")
        }
        if let route, list != nil, !route.branch.isEmpty { said.append("The live times do not say which ones are \(route.id), so check the sign.") }
        return said.joined(separator: " ")
    }

    /// "Bus Bay 1" from "Pape Station at Bus Bay 1".
    static func bay(_ name: String) -> String? {
        guard name.contains("Station at "), let cut = name.range(of: " at ", options: .backwards) else { return nil }
        let bay = String(name[cut.upperBound...])
        return bay.contains("Bay") ? bay : nil
    }

    /// - Parameter alerts: everything the TTC lists now, or nil when it did not answer.
    static func alerts(_ alerts: [ServiceAlert]?, for route: RouteChoice) -> String {
        let name = route.line == nil ? "the \(route.route)" : route.spoken
        guard let alerts else { return "The TTC's service alerts are not answering, so \(name) could not be checked." }
        let found = about(route, in: alerts)
        // Not "no delays": the TTC does not list every one.
        guard let first = found.first else { return "The TTC lists no service alerts for \(name) right now." }
        let words = sentence(first.title)
        return found.count == 1 ? "The TTC says: \(words)" : "The TTC lists \(found.count) alerts for \(name). The most serious says: \(words)"
    }

    /// The alerts about a route's service, the worst first. Elevators are a different question.
    static func about(_ route: RouteChoice, in alerts: [ServiceAlert]) -> [ServiceAlert] {
        alerts.filter { $0.effect != "Accessibility" && $0.routes.contains(route.route) }.worstFirst
    }

    static func trip(_ trip: Journey) -> String {
        let length = Int(trip.minutes.rounded())
        guard let first = trip.rides.first else { return "Walk to \(trip.to), about \(length) minutes." }
        var said = ["Leave at \(Clock.text(trip.leaves)) to reach \(trip.to) at about \(Clock.text(trip.arrives)), \(length) minutes."]
        func name(_ ride: Journey.Ride) -> String { ride.line.map { "Line \($0.rawValue)" } ?? "the \(ride.number)" }
        let when = switch first.source { case .live: "at \(Clock.text(first.from.time)), a live time"; case .scheduled: "at \(Clock.text(first.from.time)), scheduled"; case .average: "" }
        said.append("Take \(name(first)) toward \(first.toward) from \(first.from.name)\(when.isEmpty ? "" : " " + when).")
        for (before, ride) in zip(trip.rides, trip.rides.dropFirst()) {
            said.append("Get off at \(before.to.name) and take \(name(ride)) toward \(ride.toward), scheduled for \(Clock.text(ride.from.time)).")
        }
        said.append("Get off at \(trip.rides.last!.to.name).")
        return said.joined(separator: " ")
    }

    /// Said instead of a trip, or before the soonest one when that is too late.
    static func noTrip(to place: String, by deadline: Date?, stepFree: Bool) -> String {
        let kind = stepFree ? "step-free trip" : "trip"
        return deadline.map { "No \(kind) gets to \(place) by \(Clock.text($0))." } ?? "No \(kind) to \(place) was found in the next 6 hours."
    }

    private static func sentence(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.last.map { ".!?".contains($0) } == true ? text : text + "."
    }
}

/// Gives up on work after some seconds without waiting for it to notice, because Siri's listener will not wait either.
func within<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async -> T) async -> T? {
    let (answers, answer) = AsyncStream<T?>.makeStream()
    let job = Task { answer.yield(await work()) }
    let clock = Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); answer.yield(nil) }
    defer { job.cancel(); clock.cancel() }
    for await first in answers { return first }
    return nil
}

extension TripEnd {
    /// What Shortcuts and Spotlight keep: "station:Pape", "stop:15150", or an address with its position. Never "here", which moves.
    var key: String? {
        switch kind {
        case .station: "station:" + name
        case .stop: code.map { "stop:" + $0 }
        case .address: coordinate.map { "address:\($0.lat),\($0.lon):\(name)" }
        case .here: nil
        }
    }

    init?(key: String, network: TransitNetwork, stops: [Stop]) {
        guard let cut = key.firstIndex(of: ":") else { return nil }
        let rest = String(key[key.index(after: cut)...])
        switch key[..<cut] {
        case "station":
            guard network.stations[rest] != nil else { return nil }
            self = .station(rest, in: network)
        case "stop":
            guard let stop = stops.first(where: { $0.code == rest }) else { return nil }
            self = .stop(stop)
        case "address":
            guard let end = rest.firstIndex(of: ":") else { return nil }
            let place = rest[..<end].split(separator: ",").compactMap { Double($0) }, name = String(rest[rest.index(after: end)...])
            guard place.count == 2, !name.isEmpty else { return nil }
            self = TripEnd(kind: .address, name: name, coordinate: Coordinate(lat: place[0], lon: place[1]))
        default: return nil
        }
    }

    /// Stations first, then stops. "Pape Station" finds Pape.
    static func search(_ text: String, network: TransitNetwork, stops: [Stop]) -> [TripEnd] {
        var words = text.trimmingCharacters(in: .whitespaces)
        if words.lowercased().hasSuffix(" station") { words = String(words.dropLast(8)) }
        guard !words.isEmpty else { return [] }
        let stations = network.search(words).sorted { a, b in (a.caseInsensitiveCompare(words) == .orderedSame ? 0 : 1, a) < (b.caseInsensitiveCompare(words) == .orderedSame ? 0 : 1, b) }
        return stations.map { .station($0, in: network) } + Stop.search(text, in: stops, limit: 20).map(TripEnd.stop)
    }
}
