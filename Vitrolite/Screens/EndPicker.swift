import SwiftUI

/// Chooses where a trip starts or ends: here, a saved place, a station, a stop, or an address.
struct EndPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    @Binding var end: TripEnd
    @State private var text = ""
    @State private var places = PlaceSearch()
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if let problem { Section { Label(problem, systemImage: "exclamationmark.triangle") } }
                if text.isEmpty { choices } else { matches }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Address, station or stop")
            .onChange(of: text) { problem = nil; places.look(for: text) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    @ViewBuilder private var choices: some View {
        Section { row(.here, "location.fill") }
        if !model.savedPlaces.isEmpty || !model.savedStations.isEmpty || !model.savedStops.isEmpty {
            Section("Saved") {
                ForEach(model.savedPlaces, id: \.self) { starred($0) }
                ForEach(model.savedStations, id: \.self) { station($0) }
                ForEach(model.savedStops) { stop($0) }
            }
        }
        let recent = model.recentPlaces.filter { !model.savedPlaces.contains($0) }
        if !recent.isEmpty {
            Section { ForEach(recent, id: \.self) { starred($0) } } header: { Text("Recent Addresses") } footer: { Text("Tap the star to keep one under Saved.") }
        }
        Section("Stations") { ForEach(model.network.stationNames, id: \.self) { station($0) } }
    }

    @ViewBuilder private var matches: some View {
        let stations = model.network.search(text).prefix(5), stops = Stop.search(text, in: model.stops, limit: 8)
        if !stations.isEmpty { Section("Stations") { ForEach(Array(stations), id: \.self) { station($0) } } }
        if !places.suggestions.isEmpty {
            Section("Addresses and Places") {
                ForEach(places.suggestions) { suggestion in
                    Button { Task { await choose(suggestion) } } label: { label(suggestion.title, suggestion.subtitle, "mappin.and.ellipse") }
                }
            }
        }
        if !stops.isEmpty { Section("Bus and Streetcar Stops") { ForEach(stops) { stop($0) } } }
        if let problem = places.problem { Section { Text(problem).foregroundStyle(.secondary) } }
        if stations.isEmpty, stops.isEmpty, places.suggestions.isEmpty, places.problem == nil { ContentUnavailableView.search(text: text) }
    }

    private func station(_ name: String) -> some View {
        Button { choose(.station(name, in: model.network)) } label: {
            SplitRow {
                VStack(alignment: .leading) {
                    Text(name).foregroundStyle(Color.primary)
                    if let former = TransitNetwork.formerNames[name] { Text("Formerly \(former)").font(.footnote).foregroundStyle(Color.secondary) }
                }
            } trailing: {
                HStack { ForEach(model.network.lines(at: name)) { LineBullet($0, size: 24) } }
            }
        }
    }

    private func stop(_ stop: Stop) -> some View {
        Button { choose(.stop(stop)) } label: { label(stop.name, "Stop \(stop.code)", "signpost.right") }
    }

    private func row(_ end: TripEnd, _ icon: String) -> some View {
        Button { choose(end) } label: { label(end.name, "", icon) }
    }

    /// Two buttons in one row, so each needs a style of its own, or a tap anywhere would press both.
    private func starred(_ place: TripEnd) -> some View {
        let saved = model.savedPlaces.contains(place)
        return HStack {
            row(place, "mappin.and.ellipse").buttonStyle(.borderless)
            Spacer()
            Button { model.toggle(place: place) } label: {
                Image(systemName: saved ? "star.fill" : "star").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(saved ? "Remove \(place.name) from saved" : "Save \(place.name)")
        }
    }

    private func label(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(Color.secondary).frame(minWidth: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary)
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.secondary) }
            }
            .multilineTextAlignment(.leading)
        }
    }

    private func choose(_ chosen: TripEnd) {
        if chosen.kind == .address { model.remember(place: chosen) }
        end = chosen
        dismiss()
    }

    private func choose(_ suggestion: PlaceSearch.Suggestion) async {
        do { choose(try await places.place(suggestion)) } catch { problem = error.localizedDescription }
    }
}
