import SwiftUI

struct SavedScreen: View {
    @Environment(AppModel.self) private var model
    @State private var findingStop = false

    var body: some View {
        @Bindable var model = model
        List {
            if model.savedStations.isEmpty, model.savedStops.isEmpty {
                ContentUnavailableView("Nothing saved", systemImage: "star", description: Text("Open a station or stop and tap the star."))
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
                Button("Find a bus or streetcar stop", systemImage: "magnifyingglass") { findingStop = true }
                NavigationLink { AlertsScreen() } label: {
                    LabeledContent { Text("\(model.alerts.filter(\.isRail).count)") } label: { Label("Service alerts", systemImage: "exclamationmark.triangle") }
                }
            }
            Section("Line colours") {
                Picker("Line colours", selection: $model.palette) { ForEach(LinePalette.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                HStack { ForEach(TransitLine.allCases) { LineBullet($0) } }
            }
            Section("About") {
                Text("Unofficial. Not affiliated with the TTC. Contains information licensed under the Open Government Licence – Toronto.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Saved")
        .sheet(isPresented: $findingStop) { StopSearch() }
    }

    private func header(_ title: String, remove: @escaping () -> Void, open: @escaping () -> Void) -> some View {
        HStack {
            Button(title, action: open).font(.headline).foregroundStyle(Color.primary).accessibilityHint("Shows it on the map")
            Spacer()
            Button(action: remove) { Image(systemName: "star.fill") }.accessibilityLabel("Remove \(title)")
        }
        .textCase(nil)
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
                            Text("Stop \(stop.code)").font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: model.isSaved(stop) ? "star.fill" : "star")
                    }
                }
                .accessibilityHint(model.isSaved(stop) ? "Removes this stop" : "Saves this stop")
            }
            .overlay {
                if search.isEmpty {
                    ContentUnavailableView("Find a stop", systemImage: "signpost.right", description: Text("Type two street names, or the number on the pole. You can also zoom in on the map and tap a stop."))
                } else if hits.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "king spadina")
            .navigationTitle("Stops")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct AlertsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var everything = false

    var body: some View {
        let alerts = everything ? model.alerts : model.alerts.filter(\.isRail)
        List {
            Toggle("Include bus routes and elevators", isOn: $everything)
            if let problem = model.problems[.alerts] { Text("Could not get alerts. \(problem)").foregroundStyle(.secondary) }
            ForEach(alerts) { AlertCard(alert: $0) }
            if alerts.isEmpty, model.problems[.alerts] == nil { Text("No alerts right now.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Service alerts")
        .navigationBarTitleDisplayMode(.inline)
    }
}
