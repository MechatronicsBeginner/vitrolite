import ActivityKit
import Foundation
import Observation
import UserNotifications

/// Keeps a ride-along going: checks the TTC while the app is open, and leaves reminders and a Live Activity with iOS for when it is not.
@MainActor
@Observable
final class RideCompanion {
    nonisolated static let category = "ride"
    /// One for the whole app, because Siri can start a trip while the app is open.
    static let shared = RideCompanion()

    private(set) var ride: RideAlong? { didSet { Store.save(ride, "ride") } }
    /// Nil until iOS says.
    private(set) var notificationsAllowed: Bool?
    private var activities: [Activity<RideAttributes>] { Activity<RideAttributes>.activities }

    init() {
        ride = Store.load("ride")
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "startRide") { ride = nil }
        #endif
        if let ride, ride.arrives < now - 1800 { self.ride = nil }
        // The app can be closed or updated in the middle of a trip, and leave these behind.
        if ride == nil { clear(ids: (0..<10).map { "ride-\($0)" }) }
    }

    #if DEBUG
    /// "-rideAt 2027-01-04T08:45:00-05:00" photographs a trip at that moment, without live times, which would be today's.
    private let pretend: (now: Date, since: Date)? = UserDefaults.standard.string(forKey: "rideAt").flatMap { ISO8601DateFormatter().date(from: $0) }.map { ($0, Date()) }
    var now: Date { pretend.map { $0.now + Date().timeIntervalSince($0.since) } ?? Date() }
    private var isPretend: Bool { pretend != nil }
    #else
    var now: Date { Date() }
    private let isPretend = false
    #endif

    /// Live times say nothing about a trip further away than this.
    func canStart(_ trip: Journey) -> Bool { !trip.rides.isEmpty && trip.leaves < now + 3600 && trip.arrives > now }

    private func begin(_ trip: Journey) -> Bool {
        guard let new = RideAlong(trip, now: now) else { return false }
        end()
        ride = new
        if ActivityAuthorizationInfo().areActivitiesEnabled, let content = content() {
            _ = try? Activity.request(attributes: RideAttributes(), content: content)
        }
        return true
    }

    /// For Siri and Shortcuts, where nobody can answer iOS's question about notifications. Finishes only once iOS has the reminders,
    /// because it may stop the app right after. Returns whether there will be any.
    func startQuietly(_ trip: Journey) async -> Bool {
        guard begin(trip) else { return false }
        await readPermission()
        await tell()
        return notificationsAllowed == true
    }

    func start(_ trip: Journey) {
        guard begin(trip) else { return }
        Task {
            // iOS asks the person once. After that only the Settings app can change the answer.
            await readPermission()
            if notificationsAllowed == nil {
                var options: UNAuthorizationOptions = [.alert, .sound]
                #if DEBUG
                // The automatic screenshots have nobody to answer the question, and it would cover the screen.
                if UserDefaults.standard.bool(forKey: "startRide") { options.insert(.provisional) }
                #endif
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: options)
                await readPermission()
            }
            await tell()
        }
    }

    func end() {
        clear(ids: ride?.reminderIDs ?? [])
        ride = nil
    }

    private func clear(ids: [String]) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        let old = activities
        if !old.isEmpty { Task { for activity in old { await activity.end(nil, dismissalPolicy: .immediate) } } }
    }

    func left(_ stop: Int, of leg: Int) {
        ride?.left(stop, of: leg, now: now)
        Task { await tell() }
    }

    /// One look at the TTC's predictions.
    func check(with client: TransitClient) async {
        guard let asked = ride else { return }
        await readPermission()
        if !isPretend {
            let found = await client.sightings(for: asked)
            // Being cancelled is not the same as losing the train, and the trip may have ended or changed meanwhile.
            guard !Task.isCancelled, ride?.trip == asked.trip else { return }
            ride?.update(trains: found.trains, vehicles: found.vehicles, now: now)
        }
        await tell()
    }

    /// The train may have left since the last look. Called as the app goes off screen, so the Lock Screen does not start on the old step.
    func leaveNewest() {
        if ride != nil { Task { await tell() } }
    }

    private func readPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        notificationsAllowed = status == .notDetermined ? nil : status != .denied
    }

    /// Leaves iOS the newest reminders and Lock Screen.
    private func tell() async {
        guard let trip = ride?.trip else { return }
        let center = UNUserNotificationCenter.current(), reminders = ride?.reminders(now: now) ?? [], ids = ride?.reminderIDs ?? []
        center.removePendingNotificationRequests(withIdentifiers: ids.filter { id in !reminders.contains { $0.id == id } })
        for reminder in reminders {
            let content = UNMutableNotificationContent()
            (content.title, content.body, content.categoryIdentifier, content.sound) = (reminder.title, reminder.body, Self.category, .default)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, reminder.time.timeIntervalSince(now)), repeats: false)
            // The same identifier replaces the one that was waiting.
            try? await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        }
        let content = content()
        for activity in activities {
            if let content { await activity.update(content) } else { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        // Ended while this was waiting: take back what was just added.
        if ride?.trip != trip, ride == nil { clear(ids: ids) }
    }

    private func content() -> ActivityContent<RideGlance>? {
        ride?.glance(at: now).map { ActivityContent(state: $0, staleDate: $0.turns) }
    }

    #if DEBUG
    /// "-tryRide YES" starts a made-up trip whose reminder is seconds away, and writes down what iOS then did with it. The automatic
    /// build reads that. Quiet notifications need no permission, which a simulator without a person cannot give.
    static func tryOut() async {
        let center = UNUserNotificationCenter.current(), companion = RideCompanion(), start = Date()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .provisional])
        let calls = (0..<4).map { Journey.Ride.Call(name: "Test Stop \($0 + 1)", code: "test\($0)", coordinate: nil, time: start + [-60, 0, 20, 140][$0]) }
        companion.start(Journey(from: "Test", to: "Test", steps: [.ride(.init(route: "1", sign: "Test towards Test", line: .one, calls: calls, source: .scheduled))],
                                leaves: start - 60, arrives: calls[3].time))
        try? await Task.sleep(for: .seconds(5))
        var report = "waiting: \(await center.pendingNotificationRequests().map(\.identifier)), Live Activities: \(companion.activities.count)\n"
        try? await Task.sleep(for: .seconds(25))
        for sent in await center.deliveredNotifications() where sent.request.content.categoryIdentifier == category {
            report += "sent \(Int(sent.date.timeIntervalSince(start).rounded())) s after the start, due at 20: \(sent.request.content.title) | \(sent.request.content.body)\n"
        }
        companion.end()
        try? await Task.sleep(for: .seconds(2))
        report += "after the end: \(await center.pendingNotificationRequests().count) waiting, \(companion.activities.count) Live Activities"
        try? Data(report.utf8).write(to: URL.documentsDirectory.appending(path: "ride.txt"))
    }
    #endif
}
