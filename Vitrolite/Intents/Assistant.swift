import CoreLocation
import Foundation

/// Answers questions without any screen, for Siri, Shortcuts and Spotlight. iOS may start the app in the background just for this,
/// and then there is no `AppModel`. When there is one, its data is used, so both always agree.
@MainActor
enum Assistant {
    /// Set once the app has loaded.
    static weak var app: AppModel?
    private static var kept: (data: TransitData, made: Date)?
    private static var loading: Task<TransitData, any Error>?

    static func data() async throws -> TransitData {
        if let app {
            kept = nil
            return TransitData(network: app.network, stops: app.stops, routeNames: app.routeNames, timetable: app.timetable, client: app.client, journeys: app.journeys)
        }
        // Read again now and then: iOS can keep the app in memory for days, past the first day of a new timetable.
        if let kept, Date().timeIntervalSince(kept.made) < 3600 { return kept.data }
        if let loading { return try await loading.value }
        let job = Task {
            let files = try await AppModel.files(), surface = files.surface.network(on: Date())
            return TransitData(network: files.network, stops: surface.stops, routeNames: surface.routeNames, timetable: files.timetable,
                               client: TransitClient(network: files.network, stops: surface.stops, lines: LineCheck(file: LineCheck.standardFile)),
                               journeys: JourneyPlanner(network: files.network) { AppModel.readTrips() })
        }
        loading = job
        defer { loading = nil }
        let data = try await job.value
        kept = (data, Date())
        return data
    }

    /// Where the phone is, if it says so quickly. Nobody can answer iOS's permission question from Siri, so it is not asked here.
    static func here() async -> Coordinate? {
        guard [.authorizedWhenInUse, .authorizedAlways].contains(CLLocationManager().authorizationStatus) else { return nil }
        return await within(4) { try? await LocationFinder().find() } ?? nil
    }
}

struct TransitData: Sendable {
    let network: TransitNetwork
    let stops: [Stop]
    let routeNames: [String: String]
    let timetable: Timetable?
    let client: TransitClient
    let journeys: JourneyPlanner

    /// Seconds to wait for the TTC before the timetable answers instead. People stop asking when Siri is slow.
    static let patience = 5.0

    /// The next trains at a station, live or from the timetable.
    func board(at station: String, line: TransitLine?) async -> StationBoard {
        let choice = BoardChoice(station: station)
        let live = await within(Self.patience) { [client] in
            (answers: await client.departures(at: station), stopped: await client.stoppedLines(), backup: await client.showsBackupTimes)
        }
        let boards = StationBoard.timeline(choice, in: network, answers: live?.answers ?? [:], stopped: live?.stopped ?? [], onBackup: live?.backup ?? false,
                                           timetable: timetable, now: Date()).boards
        return line.map(boards[0].only) ?? boards[0]
    }

    /// The next buses or streetcars from any of these stops. The timetable is only asked when nothing live is coming.
    func departures(of route: RouteChoice?, from places: [Stop]) async -> (live: [StopDepartures]?, scheduled: [StopDepartures]?) {
        let live = await within(Self.patience) { [client] in try? await client.departures(of: route?.route, from: places) } ?? nil
        guard live?.isEmpty ?? true, let route else { return (live, nil) }
        return (live, await journeys.departures(of: route, from: places, after: Date()))
    }

    func alerts() async -> [ServiceAlert]? {
        await within(Self.patience) { [client] in try? await client.alerts() } ?? nil
    }

    enum Plan: Sendable {
        case found(Journey, notes: [String])
        case none(String)
    }

    /// The fastest trip that leaves now or later. Siri gets one, and the app shows them all.
    func plan(from: TripEnd, to: TripEnd, leaving: Date?, stepFree: Bool) async -> Plan {
        guard [from, to].allSatisfy({ $0.coordinate.map(AppModel.isInToronto) ?? false }) else { return .none("That is outside the Toronto area.") }
        guard from != to else { return .none("You are already there.") }
        let now = Date(), start = max(leaving ?? now, now), isNow = start.timeIntervalSince(now) < 60
        // Both are worth waiting for, but not one after the other.
        async let alerts = stepFree ? self.alerts() : []
        async let live = isNow ? within(Self.patience) { [client] in await client.liveTimes(around: from) } : nil
        let (listed, times) = await (alerts, live)
        let outages = network.elevatorOutages(in: listed ?? [])
        switch await journeys.plan(from: from, to: to, stops: stops, at: start, stepFree: stepFree, outages: Set(outages.keys), live: times) {
        case .found(let options, let avoided):
            guard let best = options.min(by: { $0.journey.arrives < $1.journey.arrives })?.journey else {
                return .none(avoided.isEmpty ? "No \(stepFree ? "step-free " : "")trip to \(to.name) was found in the next 6 hours."
                    : "There is no step-free trip to \(to.name) then. The TTC reports an elevator problem at \(avoided.formatted()).")
            }
            var notes: [String] = []
            if stepFree, listed == nil { notes.append("Elevator outages could not be checked.") }
            if !avoided.isEmpty { notes.append("This avoids an elevator problem at \(avoided.formatted()).") }
            if best.rides.contains(where: \.branchUnclear) { notes.append("Check the sign on the first vehicle, because the live time does not say which branch it is.") }
            return .found(best, notes: notes)
        case .notCovered(let starts):
            return .none(starts.map { "The timetable in the app starts on \(Clock.day($0)), so trips can be planned from then." } ?? "The timetable in the app does not cover that day.")
        case .unreadable: return .none("The timetable in the app could not be read.")
        }
    }
}
