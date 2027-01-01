import BackgroundTasks
import Foundation
import Observation
import UIKit
import UserNotifications

/// Checks the chosen lines and routes in the background and sends notifications. One for the whole app, because iOS can start the
/// app for a check without opening a screen.
@MainActor
@Observable
final class LineAlerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LineAlerts()
    /// Also in Config/Info.plist, or iOS refuses it.
    nonisolated static let task = "io.github.mechatronicsbeginner.vitrolite.alerts"
    private static let category = "alert"

    var watch: AlertWatch { didSet { if watch != oldValue { Store.save(watch, "alertWatch"); schedule() } } }
    private(set) var memory: AlertMemory { didSet { Store.save(memory, "alertMemory") } }
    private(set) var checks: [AlertCheck] { didSet { Store.save(checks, "alertChecks") } }

    /// Nil until iOS says.
    private(set) var notificationsAllowed: Bool?
    private(set) var refreshAllowed = true
    /// iOS turned down the last request for a check in the background.
    private(set) var refused = false

    @ObservationIgnored var onOpen: () -> Void = {}
    /// After a tap on "get off" from a ride-along.
    @ObservationIgnored var onOpenRide: () -> Void = {}
    @ObservationIgnored private var network: TransitNetwork?

    private override init() {
        watch = Store.load("alertWatch") ?? AlertWatch()
        memory = Store.load("alertMemory") ?? AlertMemory()
        checks = Store.load("alertChecks") ?? []
        super.init()
    }

    /// Must run while the app is still launching, or a tap on a notification that opens the app is lost.
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: RideCompanion.category, actions: [], intentIdentifiers: [],
                                                                 hiddenPreviewsBodyPlaceholder: "Get off soon", options: []),
                                          UNNotificationCategory(identifier: Self.category, actions: [], intentIdentifiers: [],
                                                                 hiddenPreviewsBodyPlaceholder: "Service alert", options: [])])
    }

    // MARK: Permission

    func turnOn(_ on: Bool) async {
        watch.isOn = on
        // iOS asks the person once. After that only the Settings app can change the answer.
        if on { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        await readPermissions()
    }

    func readPermissions() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        notificationsAllowed = status == .notDetermined ? nil : status != .denied
        refreshAllowed = UIApplication.shared.backgroundRefreshStatus == .available
    }

    // MARK: Checks

    /// Asks iOS for one more check. Each request replaces the one before, and iOS picks the moment.
    func schedule() {
        guard let time = watch.nextCheck(after: Date()) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.task)
            refused = false
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.task)
        request.earliestBeginDate = time
        do {
            try BGTaskScheduler.shared.submit(request)
            refused = false
        } catch { refused = true }
    }

    /// One check in the background. iOS allows it a few seconds.
    func check() async {
        schedule()
        guard watch.covers(Date()) else { return }
        do {
            let all = try await TransitClient.alerts()
            let network = try await loadNetwork()
            let now = Date()
            checks = AlertCheck.recent(checks, now: now) + [AlertCheck(time: now, answered: true)]
            listed(all)
            await notify(memory.takeNew(from: watch.matching(all, on: network), now: now), on: network)
        } catch {
            let now = Date()
            checks = AlertCheck.recent(checks, now: now) + [AlertCheck(time: now, answered: false)]
        }
    }

    /// Every good answer, from here or from the open app. Notifications about alerts that are over go away.
    func listed(_ all: [ServiceAlert]) {
        let over = memory.update(with: all, now: Date())
        if !over.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: over) }
    }

    func markSeen(_ alerts: [ServiceAlert]) {
        guard !memory.unseen(in: alerts).isEmpty else { return }
        memory.markSeen(alerts, now: Date())
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: alerts.map(\.id))
    }

    private func notify(_ alerts: [ServiceAlert], on network: TransitNetwork) async {
        for (index, alert) in alerts.enumerated() {
            let content = UNMutableNotificationContent()
            (content.title, content.body) = alert.notification(on: network, for: watch)
            content.categoryIdentifier = Self.category
            if index == 0 { content.sound = .default } // one sound, however many there are
            // The same identifier replaces an earlier notification about this alert.
            do { try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alert.id, content: content, trigger: nil)) } catch {
                // Without permission it would fail every time, and the Saved tab shows it anyway.
                await readPermissions()
                if notificationsAllowed == true { memory.forget(alert) }
            }
        }
    }

    private func loadNetwork() async throws -> TransitNetwork {
        if let network { return network }
        let loaded = try await Task.detached {
            guard let url = Bundle.main.url(forResource: "network", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
            return try TransitNetwork(json: Data(contentsOf: url))
        }.value
        network = loaded
        return loaded
    }

    // MARK: Taps

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let isRide = response.notification.request.content.categoryIdentifier == RideCompanion.category
        Task { @MainActor in
            // An app that is only now starting opens a trip under way by itself.
            if isRide { LineAlerts.shared.onOpenRide(); return }
            Store.save(AppTab.saved, "lastTab") // for an app that is only now starting
            LineAlerts.shared.onOpen()
        }
        completionHandler()
    }

    /// With the app open, the Saved tab shows the alert already, so no banner. "Get off" always makes itself heard.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.categoryIdentifier == RideCompanion.category ? [.banner, .sound, .list] : [.list])
    }

    #if DEBUG
    /// "-tryAlerts YES" makes one real check of every line, and every route with an alert, at once, and writes down the notifications iOS then holds. The
    /// automatic build reads them. Quiet notifications need no permission, which a simulator without a person cannot give.
    func tryOut() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .provisional])
        memory = AlertMemory()
        let routes = Set(((try? await TransitClient.alerts()) ?? []).flatMap(\.routes)).filter { TransitLine(rawValue: $0) == nil }
        watch = AlertWatch(isOn: true, lines: Set(TransitLine.allCases), routes: routes, elevators: true, days: Set(1...7), start: 0, end: 0)
        await check()
        let sent = memory.entries.count
        try? await Task.sleep(for: .seconds(2))
        let held = await center.deliveredNotifications().map { "\($0.request.content.title) | \($0.request.content.body)" }
        let report = "check answered: \(checks.last?.answered == true), alerts sent: \(sent), held by iOS: \(held.count)\n" + held.sorted().joined(separator: "\n")
        try? Data(report.utf8).write(to: URL.documentsDirectory.appending(path: "alerts.txt"))
    }
    #endif
}
