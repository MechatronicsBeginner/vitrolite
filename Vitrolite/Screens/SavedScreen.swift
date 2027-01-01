import SwiftUI

struct SavedScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var findingStop = false
    @State private var showingSettings = false
    /// Launching with "-alertSettings YES" opens the alert settings, for screenshots.
    @State private var settingAlerts = UserDefaults.standard.bool(forKey: "alertSettings")

    var body: some View {
        List {
            if model.lineAlerts.watch.isOn { ChosenLineAlerts() }
            if model.savedStations.isEmpty, model.savedStops.isEmpty {
                ContentUnavailableView("Nothing Saved", systemImage: "star", description: Text("Open a station or stop and tap the star."))
            }
            ForEach(model.savedStations, id: \.self) { station in
                Section {
                    StationDepartures(station: station)
                } header: {
                    header(station, remove: { model.toggle(station: station) }, open: { model.showOnMap(.station(station)) })
                }
            }
            ForEach(model.savedStops) { stop in
                Section {
                    StopArrivals(stop: stop, limit: 5)
                } header: {
                    header(stop.name, remove: { model.toggle(stop: stop) }, open: { model.showOnMap(.stop(stop)) })
                }
            }
            Section {
                Button("Find a Bus or Streetcar Stop", systemImage: "magnifyingglass") { findingStop = true }
                NavigationLink { AlertsScreen() } label: {
                    LabeledContent { Text("\(model.alerts.filter { $0.isRail || $0.isElevatorOutage }.count)") } label: { Label("Service Alerts", systemImage: "exclamationmark.triangle") }
                }
                NavigationLink { AlertSettingsScreen() } label: {
                    LabeledContent { Text(model.lineAlerts.watch.isOn ? "On" : "Off") } label: { Label("Alerts for Your Routes", systemImage: "bell") }
                }
            }
        }
        // Tabs stay alive behind the one on screen, so being drawn is not being seen.
        .task(id: model.tab == .saved && scenePhase == .active ? model.chosenLineAlerts : []) {
            if model.tab == .saved, scenePhase == .active { model.lineAlerts.markSeen(model.chosenLineAlerts) }
        }
        .navigationTitle("Saved")
        .toolbar { Button("Settings", systemImage: "gearshape") { showingSettings = true } }
        .sheet(isPresented: $findingStop) { StopSearch() }
        .sheet(isPresented: $showingSettings) { SettingsScreen() }
        .navigationDestination(isPresented: $settingAlerts) { AlertSettingsScreen() }
    }

    private func header(_ title: String, remove: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        HStack {
            Button(title, action: open).font(.headline).foregroundStyle(Color.primary).accessibilityHint("Shows it on the map")
            Spacer()
            Button(action: remove) { Image(systemName: "star.fill").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }.accessibilityLabel("Remove \(title)")
        }
        .textCase(nil)
    }
}

/// Choices that are rarely changed, kept out of the way of the saved list.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section("Line Colours") {
                    Picker("Line Colours", selection: $model.palette) { ForEach(LinePalette.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented)
                    ScrollView(.horizontal) { HStack { ForEach(TransitLine.allCases) { LineBullet($0) } } }.scrollIndicators(.hidden)
                }
                Section("About") {
                    Text("Unofficial. Not affiliated with the TTC. Contains information licensed under the Open Government Licence – Toronto.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let last = model.timetable?.lastDay {
                        Text("When live times fail, the app shows the TTC timetable. The one on this phone covers up to \(Clock.day(last)).")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    // The licence asks for a link wherever one is possible.
                    Link("Read the Licence", destination: URL(string: "https://www.toronto.ca/city-government/accountability-operations-customer-service/access-city-information/open-data/open-data-licence/")!)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

struct StopSearch: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let hits = Stop.search(search, in: model.stops)
        NavigationStack {
            List(hits) { stop in
                Button { model.toggle(stop: stop) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(stop.name).foregroundStyle(Color.primary)
                            Text("Stop \(stop.code)").font(.footnote).foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Image(systemName: model.isSaved(stop) ? "star.fill" : "star")
                    }
                }
                .accessibilityHint(model.isSaved(stop) ? "Removes this stop" : "Saves this stop")
            }
            .overlay {
                if search.isEmpty {
                    ContentUnavailableView("Find a Stop", systemImage: "signpost.right", description: Text("Type two street names, or the number on the pole. You can also zoom in on the map and tap a stop."))
                } else if hits.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Street names or stop number")
            .navigationTitle("Stops")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

struct AlertsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var everything = false

    var body: some View {
        let alerts = everything ? model.alerts : model.alerts.filter { $0.isRail || $0.isElevatorOutage }
        List {
            Toggle("Include Bus Routes and Escalators", isOn: $everything)
            if let problem = model.problems[.alerts] { Text("Could not get alerts. \(problem)").foregroundStyle(.secondary) }
            ForEach(alerts) { AlertCard(alert: $0) }
            if alerts.isEmpty, model.problems[.alerts] == nil { Text("No alerts right now.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Service Alerts")
        .navigationBarTitleDisplayMode(.inline)
    }
}
