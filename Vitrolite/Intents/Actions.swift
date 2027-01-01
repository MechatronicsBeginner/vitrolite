import AppIntents
import SwiftUI
import UserNotifications

/// An answer in words, for someone who only hears it, and in shorter words beside a picture.
struct Reply: Sendable {
    let full: String, short: String
    let answer: AnswerView.Answer

    init(_ full: String, short: String, _ answer: AnswerView.Answer) { (self.full, self.short, self.answer) = (full, short, answer) }
    init(_ text: String) { self.init(text, short: text, .words(text)) }

    var dialog: IntentDialog { IntentDialog(full: "\(full)", supporting: "\(short)") }
    @MainActor var view: AnswerView { AnswerView(answer: answer) }
}

/// "When is the next 72C at Pape?"
struct NextArrivalsIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Next Arrivals"
    static var description = IntentDescription("Tells when the next trains, streetcars or buses leave a stop or station.")
    static var parameterSummary: some ParameterSummary { Summary("Get next arrivals of \(\.$line) at \(\.$stop)") }

    @Parameter(title: "Stop or Station", description: "The TTC station, or the bus or streetcar stop, to leave from.", requestValueDialog: "Which stop or station?") var stop: StopEntity
    @Parameter(title: "Line or Route", description: "A subway or LRT line such as Line 2, or a route number such as 501 or 72C. Leave empty for every line.") var line: LineEntity?

    init() {}
    init(stop: StopEntity) { self.stop = stop }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let reply = try await reply()
        return .result(dialog: reply.dialog, view: await reply.view)
    }

    func reply() async throws -> Reply {
        let data = try await Assistant.data(), place = stop.place, route = line?.route
        if place.kind == .station, route == nil || route?.line != nil {
            let board = await data.board(at: place.name, line: route?.line)
            return Reply(Spoken.trains(board), short: "Next trains at \(place.name)", .trains(board))
        }
        let stops = place.kind == .station ? data.network.stops(of: place.name, in: data.stops) : data.stops.filter { $0.code == place.code }
        let now = Date(), (live, scheduled) = await data.departures(of: route, from: stops)
        let text = Spoken.buses(route, at: place.name, live: live, scheduled: scheduled, now: now)
        let isLive = live?.isEmpty == false, shown = (isLive ? live : scheduled) ?? []
        guard !shown.isEmpty else { return Reply(text) }
        return Reply(text, short: "Next departures at \(place.name)", .departures(shown, at: place.name, scheduled: !isLive, branch: route?.branch ?? "", now: now))
    }
}

/// "Is Line 2 delayed?"
struct ServiceAlertsIntent: AppIntent {
    static var title: LocalizedStringResource = "Check Service Alerts"
    static var description = IntentDescription("Reads what the TTC says about a line or route right now.")
    static var parameterSummary: some ParameterSummary { Summary("Check service alerts for \(\.$line)") }

    @Parameter(title: "Line or Route", description: "A subway or LRT line such as Line 2, or a route number such as 501.", requestValueDialog: "Which line or route?") var line: LineEntity

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let reply = try await reply()
        return .result(dialog: reply.dialog, view: await reply.view)
    }

    func reply() async throws -> Reply {
        let route = line.route, alerts = try await Assistant.data().alerts()
        let text = Spoken.alerts(alerts, for: route), found = Spoken.about(route, in: alerts ?? [])
        guard !found.isEmpty else { return Reply(text) }
        return Reply(text, short: "Alerts for \(route.title)", .alerts(found))
    }
}

/// "How do I get to Leslieville?"
struct PlanTripIntent: AppIntent {
    static var title: LocalizedStringResource = "Plan a Trip"
    static var description = IntentDescription("Finds the fastest TTC trip, from where you are or from another place.")
    static var parameterSummary: some ParameterSummary {
        Summary("Plan a trip to \(\.$destination)") { \.$origin; \.$leaveAt; \.$arriveBy; \.$stepFree }
    }

    @Parameter(title: "To", description: "A TTC station, a stop, or an address or place in Toronto.", requestValueDialog: "Where to?") var destination: DestinationEntity
    @Parameter(title: "From", description: "A TTC station, a stop, or an address in Toronto. Leave empty to start from where you are.") var origin: DestinationEntity?
    @Parameter(title: "Leave At", description: "Leave empty to go now.") var leaveAt: Date?
    @Parameter(title: "Arrive By", description: "The latest time to be there. Finds the last trip that makes it. Leave empty for the fastest trip.") var arriveBy: Date?
    @Parameter(title: "Step-Free Only", description: "Uses only stations, stops and vehicles that the TTC marks as accessible. Leave empty to use the setting in Vitrolite.") var stepFree: Bool?

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let reply = try await reply()
        return .result(dialog: reply.dialog, view: await reply.view)
    }

    func reply() async throws -> Reply {
        let data = try await Assistant.data()
        guard let start = await TripStart.find(origin) else { throw $origin.needsValueError("Your location is not available here. Where are you starting from?") }
        switch await data.plan(from: start, to: destination.place, leaving: leaveAt, arriveBy: arriveBy, stepFree: stepFree ?? TripStart.stepFree) {
        case .none(let problem): return Reply(problem)
        case .found(let trip, let late, let notes):
            let first = late.map { [$0] } ?? []
            let text = (first + [Spoken.trip(trip)] + notes).joined(separator: " ")
            let times = (arriveBy == nil ? "Arrive" : "Leave at \(Clock.text(trip.leaves)) to arrive") + " at about \(Clock.text(trip.arrives))."
            let short = (first + [times] + notes).joined(separator: " ")
            return Reply(text, short: short, .trip(trip))
        }
    }
}

/// Plans a trip that leaves now and follows it: the Lock Screen countdown, and a reminder before each stop to get off.
/// Separate from `PlanTripIntent`, because only asking how long a trip takes must not start one.
struct StartTripIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start a Trip"
    static var description = IntentDescription("Plans the fastest TTC trip that leaves now, then shows it on the Lock Screen and reminds you when to get off.")
    static var parameterSummary: some ParameterSummary { Summary("Start a trip to \(\.$destination)") { \.$origin; \.$stepFree } }

    @Parameter(title: "To", description: "A TTC station, a stop, or an address or place in Toronto.", requestValueDialog: "Where to?") var destination: DestinationEntity
    @Parameter(title: "From", description: "A TTC station, a stop, or an address in Toronto. Leave empty to start from where you are.") var origin: DestinationEntity?
    @Parameter(title: "Step-Free Only", description: "Uses only stations, stops and vehicles that the TTC marks as accessible. Leave empty to use the setting in Vitrolite.") var stepFree: Bool?

    init() {}
    init(destination: DestinationEntity) { self.destination = destination }

    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let reply = try await reply()
        return .result(dialog: reply.dialog, view: await reply.view)
    }

    func reply() async throws -> Reply {
        let data = try await Assistant.data()
        guard let start = await TripStart.find(origin) else { throw $origin.needsValueError("Your location is not available here. Where are you starting from?") }
        switch await data.plan(from: start, to: destination.place, leaving: nil, stepFree: stepFree ?? TripStart.stepFree) {
        case .none(let problem): return Reply(problem)
        case .found(let trip, _, let notes):
            let companion = await RideCompanion.shared
            guard await companion.canStart(trip) else {
                let text = trip.rides.isEmpty ? Spoken.trip(trip) : "The next trip leaves at \(Clock.text(trip.leaves)). Start it within an hour of that."
                return Reply(text, short: text, .trip(trip))
            }
            let reminds = await companion.startQuietly(trip)
            let more = reminds ? [] : ["You will not get a reminder to get off, because Vitrolite is not allowed to send notifications."]
            let text = ([Spoken.trip(trip)] + notes + more).joined(separator: " ")
            let short = (["Your trip has started."] + notes + more).joined(separator: " ")
            return Reply(text, short: short, .trip(trip))
        }
    }
}

private enum TripStart {
    static var stepFree: Bool { Store.load("stepFree") ?? false }
    static func find(_ chosen: DestinationEntity?) async -> TripEnd? {
        if let chosen { return chosen.place }
        return await Assistant.here().map { TripEnd(kind: .here, name: TripEnd.here.name, coordinate: $0) }
    }
}

// MARK: The new Siri

// Lets Siri use these in requests in people's own words, on iPhones with Apple Intelligence and iOS 27.3. During Apple's developer
// preview that works in builds from Xcode and for TestFlight's internal testers; everywhere else iOS ignores it. Siri then stops
// listening for the ready-made phrases below, so each action with a phrase has to be here too.
@available(iOS 27.3, *) extension NextArrivalsIntent: ToolIntent {}
@available(iOS 27.3, *) extension ServiceAlertsIntent: ToolIntent {}
@available(iOS 27.3, *) extension PlanTripIntent: ToolIntent {}
@available(iOS 27.3, *) extension StartTripIntent: ToolIntent {}

// MARK: Opening the app, also from a Spotlight result

struct OpenStopIntent: OpenIntent {
    static var title: LocalizedStringResource = "Open Stop or Station"
    static var description = IntentDescription("Shows a stop or station on the map in Vitrolite.")
    @Parameter(title: "Stop or Station", requestValueDialog: "Which stop or station?") var target: StopEntity

    @MainActor func perform() async throws -> some IntentResult {
        Handoff.shared.wanted = .stop(target.place)
        return .result()
    }
}

struct OpenTripPlanIntent: OpenIntent {
    static var title: LocalizedStringResource = "Open Trip Plan"
    static var description = IntentDescription("Opens Vitrolite with every way to get to a place.")
    @Parameter(title: "To", requestValueDialog: "Where to?") var target: DestinationEntity

    @MainActor func perform() async throws -> some IntentResult {
        Handoff.shared.wanted = .trip(target.place)
        return .result()
    }
}

/// What an action asked the app to open. It can arrive before the app has anything to show it on.
@MainActor
@Observable
final class Handoff {
    enum Target: Hashable { case stop(TripEnd), trip(TripEnd) }
    static let shared = Handoff()
    var wanted: Target?

    func open(in model: AppModel) {
        guard let wanted else { return }
        self.wanted = nil
        switch wanted {
        case .stop(let place):
            if place.kind == .station { model.showOnMap(.station(place.name)) }
            else if let stop = model.stops.first(where: { $0.code == place.code }) { model.showOnMap(.stop(stop)) }
        case .trip(let place): model.plan(from: .here, to: place)
        }
    }
}

// MARK: Ready-made phrases

/// Works in Siri, Spotlight, Shortcuts and the Action Button as soon as the app is installed. Apple wants the app's name in every phrase.
struct AppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NextArrivalsIntent(), phrases: [
            "Next arrivals at \(\.$stop) in \(.applicationName)",
            "When is the next train at \(\.$stop) in \(.applicationName)",
            "Next arrivals in \(.applicationName)",
        ], shortTitle: "Next Arrivals", systemImageName: "clock")
        AppShortcut(intent: PlanTripIntent(), phrases: [
            "Plan a trip to \(\.$destination) with \(.applicationName)",
            "How do I get to \(\.$destination) with \(.applicationName)",
            "Plan a trip with \(.applicationName)",
        ], shortTitle: "Plan a Trip", systemImageName: "point.topleft.down.to.point.bottomright.curvepath")
        AppShortcut(intent: StartTripIntent(), phrases: [
            "Start a trip to \(\.$destination) with \(.applicationName)",
            "Take me to \(\.$destination) with \(.applicationName)",
            "Start a trip with \(.applicationName)",
        ], shortTitle: "Start a Trip", systemImageName: "bell")
        AppShortcut(intent: ServiceAlertsIntent(), phrases: [
            "Is \(\.$line) delayed in \(.applicationName)",
            "Check \(\.$line) in \(.applicationName)",
            "Check service alerts in \(.applicationName)",
        ], shortTitle: "Service Alerts", systemImageName: "exclamationmark.triangle")
    }
}

/// Tells iOS what someone did in the app, so that it can offer the same thing at the same time another day. This stays on the phone.
@MainActor
enum Habits {
    static func looked(at station: String, in network: TransitNetwork) {
        guard let stop = StopEntity(.station(station, in: network), in: network) else { return }
        _ = IntentDonationManager.shared.donate(intent: NextArrivalsIntent(stop: stop))
    }
    static func started(to place: TripEnd, in network: TransitNetwork) {
        guard let destination = DestinationEntity(place, in: network) else { return }
        _ = IntentDonationManager.shared.donate(intent: StartTripIntent(destination: destination))
    }
}
