import SwiftUI

struct MapScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @State private var searching = false
    @State private var found: String?

    var body: some View {
        @Bindable var model = model
        TransitMapView(
            network: model.network, stops: model.stops, trains: model.allTrains, vehicles: model.vehicles, bikes: model.bikes,
            layers: model.layers, palette: model.palette, selection: model.selection, following: model.following, trip: model.shownTrip,
            command: model.command, showsLocation: model.location != nil, dark: colorScheme == .dark,
            onSelect: { model.selection = $0 },
            onPan: { model.following = nil }
        )
        .ignoresSafeArea(edges: .top)
        .accessibilityLabel("Map of Toronto transit. The Arrivals tab has the same information as a list.")
        .overlay(alignment: .top) { notice }
        .overlay(alignment: .bottomTrailing) { controls }
        // The station opens once the search sheet is gone: two sheets cannot be up at once.
        .sheet(isPresented: $searching, onDismiss: {
            if let found { model.showOnMap(.station(found)) }
            found = nil
        }) {
            StationPicker(title: "Find a station", station: Binding(get: { "" }, set: { found = $0 }))
        }
        .sheet(isPresented: Binding(get: { model.selection != nil && model.tab == .map && !searching }, set: { if !$0 { model.selection = nil } })) {
            if let selection = model.selection {
                SelectionSheet(selection: selection)
                    .presentationDetents([.fraction(0.42), .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.42)))
                    .presentationDragIndicator(.visible)
            }
        }
    }

    @ViewBuilder private var notice: some View {
        if let problem = model.problems[.trains] {
            pill("Train times are not updating. \(problem)", "wifi.exclamationmark")
        } else if model.trainsLoaded, model.allTrains.isEmpty {
            pill("No trains are running right now", "moon.zzz")
        } else if let trip = model.shownTrip {
            Button { model.shownTrip = nil } label: {
                pill("\(trip.legs.first?.from ?? "") to \(trip.legs.last?.to ?? "")", "xmark.circle.fill")
            }
            .accessibilityHint("Hides the trip")
        }
    }

    private func pill(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.trim, in: Capsule())
            .padding(.horizontal).padding(.top, 6)
    }

    private var controls: some View {
        @Bindable var model = model
        return VStack(spacing: 10) {
            Menu {
                Toggle("Trains", systemImage: "tram.fill.tunnel", isOn: $model.layers.trains)
                Toggle("Streetcars", systemImage: "tram", isOn: $model.layers.streetcars)
                Toggle("Buses", systemImage: "bus", isOn: $model.layers.buses)
                Toggle("Bike Share", systemImage: "bicycle", isOn: $model.layers.bikes)
            } label: { icon("square.3.layers.3d", "Map layers") }
            Button { model.selection = nil; searching = true } label: { icon("magnifyingglass", "Find a station") }
            Button { model.move(to: .network) } label: { icon("arrow.up.left.and.arrow.down.right", "Show every line") }
            Button { Task { await model.findNearby() } } label: { icon("location.fill", "Stops near me") }
        }
        .padding(.trailing, 12).padding(.bottom, 28)
    }

    private func icon(_ name: String, _ label: String) -> some View {
        Image(systemName: name)
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.streetcar)
            .frame(width: 48, height: 48)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
            .accessibilityLabel(label)
    }
}

/// Details for whatever was tapped.
struct SelectionSheet: View {
    @Environment(AppModel.self) private var model
    let selection: MapSelection

    var body: some View {
        ScrollView {
            switch selection {
            case .station(let name): StationDetail(station: name)
            case .stop(let stop): StopDetail(stop: stop)
            case .train(let pattern, let id): train(pattern, id)
            case .vehicle(let id): vehicle(id)
            case .bikes(let id): bikes(id)
            case .nearby: NearbyDetail()
            }
        }
    }

    @ViewBuilder private func train(_ patternID: String, _ id: Int) -> some View {
        if let pattern = model.network.pattern(patternID), let train = model.trains(on: pattern).first(where: { $0.id == id }) {
            TrainDetail(pattern: pattern, train: train)
        } else {
            ended("This train has finished its trip.")
        }
    }

    @ViewBuilder private func vehicle(_ id: String) -> some View {
        if let vehicle = model.vehicles.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 0) {
                TileSign(title: "\(vehicle.route) \(model.routeNames[vehicle.route] ?? "")", subtitle: "\(vehicle.isStreetcar ? "Streetcar" : "Bus") \(vehicle.id)",
                         fill: vehicle.isStreetcar ? .streetcar : .trim, text: .white)
                VStack(alignment: .leading, spacing: 12) {
                    if let room = vehicle.room { Label(room, systemImage: "person.2.fill") }
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        Label("GPS position from \(max(0, Int(clock.date.timeIntervalSince(vehicle.seen)))) seconds ago", systemImage: "location.fill")
                    }
                }
                .padding(16)
            }
        } else {
            ended("This vehicle is no longer reporting its position.")
        }
    }

    @ViewBuilder private func bikes(_ id: String) -> some View {
        if let station = model.bikes.first(where: { $0.id == id }) {
            VStack(spacing: 0) {
                TileSign(title: station.name, subtitle: "Bike Share Toronto", fill: Color(uiColor: UIColor(hex: 0x1F7A8C)), text: .white)
                VStack(spacing: 14) {
                    LabeledContent("Bikes") { Text("\(station.bikes)").font(.title3.bold()) }
                    LabeledContent("E-bikes") { Text("\(station.ebikes)").font(.title3.bold()) }
                    LabeledContent("Open docks") { Text("\(station.docks)").font(.title3.bold()) }
                }
                .padding(16)
            }
        } else {
            ended("This bike station is not reporting.")
        }
    }

    private func ended(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).padding(32) }
}

struct StationDetail: View {
    @Environment(AppModel.self) private var model
    let station: String

    var body: some View {
        let lines = model.network.lines(at: station), first = lines.first ?? .one
        VStack(alignment: .leading, spacing: 0) {
            TileSign(title: station, subtitle: model.network.stepFree(station).label, fill: model.palette.color(first), text: model.palette.textColor(first))
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button("From here") { model.plan(from: station) }
                    Button("To here") { model.plan(to: station) }
                    Spacer()
                    Button { model.toggle(station: station) } label: {
                        Image(systemName: model.savedStations.contains(station) ? "star.fill" : "star").font(.title3)
                    }
                    .accessibilityLabel(model.savedStations.contains(station) ? "Remove from saved" : "Save station")
                }
                .buttonStyle(.bordered)
                StationDepartures(station: station)
                ForEach(model.alerts.filter { $0.title.localizedCaseInsensitiveContains(station) }.prefix(3)) { AlertCard(alert: $0) }
                let places = Place.all.filter { $0.station == station }
                if !places.isEmpty {
                    Divider()
                    ForEach(places) { place in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).font(.headline)
                            Text(place.blurb).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}

struct StopDetail: View {
    @Environment(AppModel.self) private var model
    let stop: Stop

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileSign(title: stop.name, subtitle: "Stop \(stop.code)", fill: .trim, text: .white)
            VStack(alignment: .leading, spacing: 14) {
                Button(model.isSaved(stop) ? "Saved" : "Save this stop", systemImage: model.isSaved(stop) ? "star.fill" : "star") { model.toggle(stop: stop) }
                    .buttonStyle(.bordered)
                StopArrivals(stop: stop)
            }
            .padding(16)
        }
    }
}

struct TrainDetail: View {
    @Environment(AppModel.self) private var model
    let pattern: Pattern
    let train: Train

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileSign(title: "Line \(pattern.line.rawValue)", subtitle: "Toward \(pattern.terminus)", fill: model.palette.color(pattern.line), text: model.palette.textColor(pattern.line))
            VStack(alignment: .leading, spacing: 14) {
                Button(model.following == train.id ? "Stop following" : "Follow this train", systemImage: "location.viewfinder") {
                    model.following = model.following == train.id ? nil : train.id
                }
                .buttonStyle(.bordered)
                TimelineView(.periodic(from: .now, by: 5)) { clock in
                    let position = train.position(at: clock.date)
                    let ahead = pattern.stations.indices.filter { pattern.minutes[$0] > position }.prefix(5)
                    VStack(spacing: 12) {
                        ForEach(Array(ahead), id: \.self) { i in
                            HStack {
                                Text(pattern.stations[i])
                                Spacer()
                                Text(minutesText(Int((pattern.minutes[i] - position).rounded()))).fontWeight(.bold).monospacedDigit()
                            }
                        }
                    }
                }
                Text("This position is an estimate. The TTC publishes arrival times for trains, not GPS.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(16)
        }
    }
}

struct NearbyDetail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileSign(title: "Near you", subtitle: model.location == nil ? "" : "Straight-line distances", fill: Color(uiColor: UIColor(hex: 0x1F5FD0)), text: .white)
            VStack(alignment: .leading, spacing: 18) {
                if let problem = model.locationProblem {
                    Text(problem)
                } else if let here = model.location {
                    if model.isInToronto(here) { nearby(here) } else {
                        Text("You are outside the Toronto area, so there are no stops nearby. The map and arrivals work from anywhere.")
                    }
                } else {
                    HStack { Text("Finding your location"); Spacer(); ProgressView() }.foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder private func nearby(_ here: Coordinate) -> some View {
        ForEach(model.nearestStations(to: here), id: \.name) { item in
            Button { model.showOnMap(.station(item.name)) } label: {
                HStack {
                    ForEach(model.network.lines(at: item.name)) { LineBullet($0, size: 26) }
                    Text(item.name + " station").font(.headline).foregroundStyle(.primary)
                    Spacer()
                    Text(distanceText(item.metres)).foregroundStyle(.secondary)
                }
            }
        }
        ForEach(model.nearestStops(to: here), id: \.stop.id) { item in
            VStack(alignment: .leading, spacing: 8) {
                Button { model.showOnMap(.stop(item.stop)) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.stop.name).font(.headline).multilineTextAlignment(.leading)
                        Spacer()
                        Text(distanceText(item.metres)).foregroundStyle(.secondary)
                    }
                }
                StopArrivals(stop: item.stop, limit: 3)
            }
        }
    }
}
