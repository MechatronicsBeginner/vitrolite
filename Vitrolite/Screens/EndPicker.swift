import SwiftUI

/// Chooses where a trip starts or ends. What people pick most comes first: here, saved, recent, then what is close by.
struct EndPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    @Binding var end: TripEnd
    @State private var text = ""
    @State private var places = PlaceSearch()
    @State private var problem: String?
    /// Nil until the phone's position is known.
    @State private var nearby: [NearbyPlace]?
    @State private var locating = false
    @State private var nearbyProblem: String?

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
            .task { await findNearby(asking: false) }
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
        let recent = model.recentPlaces.filter { !model.isSaved($0) }
        if !recent.isEmpty {
            Section {
                ForEach(recent, id: \.self) { place in
                    switch place.kind {
                    case .station: station(place.name)
                    case .stop: row(place, "signpost.right", "Stop \(place.code ?? "")")
                    default: starred(place)
                    }
                }
            } header: { Text("Recent") } footer: {
                if recent.contains(where: { $0.kind == .address }) { Text("Tap the star to keep an address under Saved.") }
            }
        }
        Section {
            if let nearby {
                if nearby.isEmpty { Text("No TTC stops within a kilometre.").foregroundStyle(.secondary) }
                ForEach(nearby, id: \.self) { place in
                    let walk = "\(distanceText(place.metres)), \(Journey.minutes(place.seconds / 60)) min walk"
                    if place.end.kind == .station { station(place.end.name, walk) } else { row(place.end, "signpost.right", walk) }
                }
            } else if locating {
                HStack { Text("Finding stops near you"); Spacer(); ProgressView() }.foregroundStyle(.secondary)
            } else {
                Button("Show What Is Near Me", systemImage: "location") { Task { await findNearby(asking: true) } }
                if let nearbyProblem { Text(nearbyProblem).foregroundStyle(.secondary) }
            }
        } header: { Text("Nearby Stops and Stations") } footer: {
            if nearby?.isEmpty == false { Text("Walks are estimates.") }
        }
        Section {
            NavigationLink { List { ForEach(model.network.stationNames, id: \.self) { station($0) } }.navigationTitle("All Stations").navigationBarTitleDisplayMode(.inline) }
                label: { label("All Stations", "", "tram.fill") }
        }
    }

    private func findNearby(asking: Bool) async {
        func show(_ here: Coordinate) { nearby = NearbyPlace.around(here, stops: model.stops, network: model.network) }
        // Where the phone was last, until the new answer comes.
        if let last = model.location { show(last) }
        (locating, nearbyProblem) = (true, nil)
        defer { locating = false }
        do { if let here = try await model.here(asking: asking) { show(here) } } catch { if !Task.isCancelled { nearbyProblem = error.localizedDescription } }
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

    private func station(_ name: String, _ detail: String = "") -> some View {
        Button { choose(.station(name, in: model.network)) } label: {
            SplitRow {
                VStack(alignment: .leading) {
                    Text(name).foregroundStyle(Color.primary)
                    if let former = TransitNetwork.formerNames[name] { Text("Formerly \(former)").font(.footnote).foregroundStyle(Color.secondary) }
                    if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Color.secondary) }
                }
            } trailing: {
                HStack { ForEach(model.network.lines(at: name)) { LineBullet($0, size: 24) } }
            }
        }
    }

    private func stop(_ stop: Stop) -> some View {
        Button { choose(.stop(stop)) } label: { label(stop.name, "Stop \(stop.code)", "signpost.right") }
    }

    private func row(_ end: TripEnd, _ icon: String, _ detail: String = "") -> some View {
        Button { choose(end) } label: { label(end.name, detail, icon) }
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
        model.remember(place: chosen)
        end = chosen
        dismiss()
    }

    private func choose(_ suggestion: PlaceSearch.Suggestion) async {
        do { choose(try await places.place(suggestion)) } catch { problem = error.localizedDescription }
    }
}
