import SwiftUI

/// The chosen lines' alerts at the top of the Saved tab.
struct ChosenLineAlerts: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let alerts = model.chosenLineAlerts
        Section("Your Lines") {
            ForEach(alerts) { AlertCard(alert: $0) }
            if model.problems[.alerts] != nil {
                Text("Could not get alerts\(model.alertsChecked.map { " since \(Clock.text($0))" } ?? "").").foregroundStyle(.secondary)
            } else if model.lineAlerts.watch.lines.isEmpty {
                Text("No lines are chosen yet.").foregroundStyle(.secondary)
            } else if let checked = model.alertsChecked {
                if alerts.isEmpty {
                    Text("No alerts on \(ServiceAlert.names(of: model.lineAlerts.watch.lines.sorted { $0.rawValue < $1.rawValue })) at \(Clock.text(checked)).").foregroundStyle(.secondary)
                }
            } else {
                Text("Checking…").foregroundStyle(.secondary)
            }
        }
    }
}

struct AlertSettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var alerts = model.lineAlerts
        List {
            Section {
                Toggle("Alerts for Your Lines", isOn: Binding(get: { alerts.watch.isOn }, set: { on in Task { await alerts.turnOn(on) } }))
            } footer: {
                Text("Alerts are not guaranteed. iOS decides when the app may check in the background, so an alert can come late or not at all. Opening the app always checks.")
            }
            if alerts.watch.isOn {
                blocked
                Section {
                    ForEach(TransitLine.allCases) { line in
                        Toggle(isOn: $alerts.watch.lines[line]) {
                            HStack(spacing: 12) {
                                LineBullet(line)
                                Text(line.name)
                            }
                        }
                    }
                    Toggle("Elevator Outages", isOn: $alerts.watch.elevators)
                } header: {
                    Text("Lines")
                } footer: {
                    Text("Elevator outages are for stations on these lines.")
                }
                Section {
                    NavigationLink { DaysScreen() } label: { LabeledContent("Days") { Text(alerts.watch.daysText) } }
                    DatePicker("From", selection: $alerts.watch.start.clock, displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: $alerts.watch.end.clock, displayedComponents: .hourAndMinute)
                } header: {
                    Text("When to Notify")
                } footer: {
                    Text((alerts.watch.endsNextDay ? "Ends the next day. " : "") + "Toronto time.")
                }
                .environment(\.timeZone, AlertWatch.calendar.timeZone)
                history
            }
        }
        // "-scrollToEnd YES" photographs the lower half.
        .defaultScrollAnchor(UserDefaults.standard.bool(forKey: "scrollToEnd") ? .bottom : nil)
        .navigationTitle("Alerts for Your Lines")
        .navigationBarTitleDisplayMode(.inline)
        // Someone may come back from the Settings app with a different answer.
        .task(id: scenePhase) { await alerts.readPermissions() }
    }

    /// What stops notifications, each with its remedy.
    @ViewBuilder private var blocked: some View {
        let alerts = model.lineAlerts
        if alerts.notificationsAllowed == false || !alerts.refreshAllowed || alerts.refused {
            Section {
                if alerts.notificationsAllowed == false { Text("Notifications are turned off for Vitrolite, so alerts only show inside the app.") }
                if !alerts.refreshAllowed {
                    Text("Background App Refresh is turned off, so the app can only check while it is open.")
                } else if alerts.refused {
                    Text("iOS turned down the request to check in the background, so the app can only check while it is open.")
                }
                if alerts.notificationsAllowed == false || !alerts.refreshAllowed, let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: settings)
                }
            }
        }
    }

    private var history: some View {
        let checks = AlertCheck.recent(model.lineAlerts.checks, now: Date()), failed = checks.filter { !$0.answered }.count
        return Section {
            LabeledContent("Past 7 Days") { Text("\(checks.count)") }
            if let last = checks.last { LabeledContent("Latest") { Text("\(Clock.day(last.time)), \(Clock.text(last.time))") } }
            if failed > 0 { LabeledContent("No Answer from the TTC") { Text("\(failed)") } }
        } header: {
            Text("Checks in the Background")
        } footer: {
            Text("The app asks for a check every 15 minutes during your hours. iOS allows more of them for apps you open often. Low Power Mode stops them. So does swiping the app away in the app switcher, until you open it again.")
        }
    }
}

private struct DaysScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var alerts = model.lineAlerts
        List {
            Section {
                ForEach(1...7, id: \.self) { day in Toggle(AlertWatch.dayNames[day - 1], isOn: $alerts.watch.days[day]) }
            } footer: {
                if alerts.watch.endsNextDay { Text("Hours that pass midnight belong to the day they start.") }
            }
        }
        .navigationTitle("Days")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension Set {
    /// Membership as an on and off value, for a switch.
    subscript(member: Element) -> Bool {
        get { contains(member) }
        set { if newValue { insert(member) } else { remove(member) } }
    }
}

private extension Int {
    /// Minutes after midnight, as the date a time picker wants. Which day does not matter, except that its clocks must not change.
    var clock: Date {
        get { AlertWatch.calendar.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: self / 60, minute: self % 60)) ?? Date() }
        set {
            let parts = AlertWatch.calendar.dateComponents([.hour, .minute], from: newValue)
            self = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}
