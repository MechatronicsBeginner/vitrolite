import SwiftUI

struct MapScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @State private var searching = false
    @State private var found: String?
    @State private var panelHeight: CGFloat = 0
    /// Launching with "-tripOpen YES" opens the trip's panel, for screenshots.
    @State private var panelOpen = UserDefaults.standard.bool(forKey: "tripOpen")

    var body: some View {
        @Bindable var model = model
        // The stack keeps the buttons in the safe area while the map runs under the status and tab bars.
        ZStack {
            TransitMapView(
                network: model.network, stops: model.stops, streetcars: model.surface.streetcars, trains: model.mapTrains, vehicles: model.mapVehicles, bikes: model.bikes,
                layers: model.layers, palette: model.palette, selection: model.selection, following: model.following, trip: model.shownTrip,
                focus: model.focus, covered: model.shownTrip == nil ? 0 : panelHeight,
                command: model.command, showsLocation: model.location != nil, dark: colorScheme == .dark,
                onSelect: { model.selection = $0 },
                onPan: { model.following = nil }
            )
            .ignoresSafeArea()
            .accessibilityLabel("Map of Toronto transit. The Arrivals tab has the same information as a list.")
        }
        .solidTabBarBeforeGlass()
        .overlay(alignment: .top) { notice }
        .overlay(alignment: .bottomTrailing) {
            VStack(alignment: .trailing, spacing: 0) {
                if model.shownTrip == nil || !panelOpen { controls }
                if let trip = model.shownTrip {
                    TripPanel(trip: trip, open: $panelOpen)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                }
            }
        }
        // The station opens once the search sheet is gone: two sheets cannot be up at once.
        .sheet(isPresented: $searching, onDismiss: {
            if let found { model.showOnMap(.station(found)) }
            found = nil
        }) {
            StationPicker(title: "Find a Station", station: Binding(get: { "" }, set: { found = $0 }))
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
        let trains = model.watchesTrains
        // Another line's trouble is no news for this trip.
        let stopped = model.focus.map { model.stoppedLines.intersection($0.trip.rides.compactMap(\.line)) } ?? model.stoppedLines
        if let problem = model.problems[.trains], trains || model.focus == nil {
            if model.subway?.opening != nil {
                nightPill("Train times are not updating. By the timetable, the subway is closed.", "wifi.exclamationmark")
            } else {
                pill("Train times are not updating. \(problem)", "wifi.exclamationmark")
            }
        } else if trains, model.subway?.opening != nil {
            nightPill("The subway is closed right now.", "moon.zzz")
        } else if trains, model.subway == .noTrains {
            nightPill("No trains are running right now.", "moon.zzz")
        } else if trains, model.subway == .missing {
            pill(SubwayNote.missing, "exclamationmark.triangle")
        } else if model.onBackup, trains {
            pill(BackupNote.text, BackupNote.icon)
        } else if !stopped.isEmpty, trains, !model.hidesStoppedNotice {
            let lines = stopped.map(\.rawValue).sorted().formatted()
            Button { model.hidesStoppedNotice = true } label: {
                pill("Line \(lines) trains are not shown. The TTC's live times have stopped changing.", "xmark.circle.fill")
            }
            .accessibilityHint("Hides this message")
        }
    }

    private func nightPill(_ text: String, _ icon: String) -> some View {
        Button { model.showNightBuses() } label: { pill(text + " See night buses", icon) }
            .buttonStyle(.plain)
    }

    private func pill(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: 44)
            .floating(in: Capsule())
            .padding(.horizontal).padding(.top, 6)
    }

    private var controls: some View {
        @Bindable var model = model
        return VStack(spacing: 12) {
            Menu {
                if model.shownTrip != nil { Toggle("Only This Trip", systemImage: "scope", isOn: $model.showsOnlyTrip) }
                if model.focus == nil {
                    Toggle("Trains", systemImage: VehicleKind.train.symbol, isOn: $model.layers.trains)
                    Toggle("Streetcars", systemImage: VehicleKind.streetcar.symbol, isOn: $model.layers.streetcars)
                    Toggle("Buses", systemImage: VehicleKind.bus.symbol, isOn: $model.layers.buses)
                }
                Toggle("Bike Share", systemImage: "bicycle", isOn: $model.layers.bikes)
            } label: { icon("square.3.layers.3d", "Map Layers") }
            Button { model.selection = nil; searching = true } label: { icon("magnifyingglass", "Find a Station") }
            if model.shownTrip == nil {
                Button { model.move(to: .network) } label: { icon("arrow.up.left.and.arrow.down.right", "Show Every Line") }
            } else {
                Button { model.fitTrip() } label: { icon("arrow.up.left.and.arrow.down.right", "Show Whole Trip") }
            }
            Button { Task { await model.findNearby() } } label: { icon("location.fill", "Stops Near Me") }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge) // like the system's bar icons, which stay inside their buttons
        .padding(.trailing, 16).padding(.bottom, 16)
    }

    private func icon(_ name: String, _ label: String) -> some View {
        Image(systemName: name)
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.primary)
            .frame(width: 48, height: 48)
            .contentShape(Circle())
            .floating(in: Circle())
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
            case .nightBuses: NightDetail()
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { model.selection = nil } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold)).foregroundStyle(Color.primary)
                    .frame(width: 30, height: 30).background(.regularMaterial, in: Circle())
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .padding(.top, 16).padding(.trailing, 8)
            .accessibilityLabel("Close")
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
        let access = model.network.stepFree(station), elevatorOut = access == .yes && model.elevatorOutages[station] != nil
        VStack(alignment: .leading, spacing: 0) {
            TileSign(title: station, subtitle: elevatorOut ? "Elevator outage reported" : access.label, fill: model.palette.color(first), text: model.palette.textColor(first))
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button("From Here") { model.plan(from: station) }
                    Button("To Here") { model.plan(to: station) }
                    Spacer()
                    Button { model.toggle(station: station) } label: {
                        Image(systemName: model.savedStations.contains(station) ? "star.fill" : "star").font(.title3).frame(minWidth: 28, minHeight: 28)
                    }
                    .accessibilityLabel(model.savedStations.contains(station) ? "Remove from saved" : "Save station")
                }
                .buttonStyle(.bordered)
                StationDepartures(station: station, withNightBuses: true)
                ForEach(model.network.alerts(model.alerts, at: station)) { AlertCard(alert: $0) }
                if access == .yes, let problem = model.elevatorProblem { Text(problem).font(.footnote).foregroundStyle(.secondary) }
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
                HStack(spacing: 10) {
                    Button("From Here") { model.plan(from: .stop(stop), to: nil) }
                    Button("To Here") { model.plan(from: nil, to: .stop(stop)) }
                    Spacer()
                    Button { model.toggle(stop: stop) } label: {
                        Image(systemName: model.isSaved(stop) ? "star.fill" : "star").font(.title3).frame(minWidth: 28, minHeight: 28)
                    }
                    .accessibilityLabel(model.isSaved(stop) ? "Remove from saved" : "Save stop")
                }
                .buttonStyle(.bordered)
                StopArrivals(stop: stop).id(stop) // never the last stop's times while these load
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
                Button(model.following == train.id ? "Stop Following" : "Follow This Train", systemImage: "location.viewfinder") {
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
            TileSign(title: "Near You", subtitle: model.location == nil ? "" : "Straight-line distances", fill: Color(uiColor: UIColor(hex: 0x1F5FD0)), text: .white)
            VStack(alignment: .leading, spacing: 18) {
                if let problem = model.locationProblem {
                    Text(problem)
                    if model.locationDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                        Link("Open Settings", destination: settings).buttonStyle(.bordered)
                    }
                } else if let here = model.location {
                    if AppModel.isInToronto(here) { nearby(here) } else {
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
        if let subway = model.subway, subway.offersNightBuses { NightBuses(near: here, onlyLive: subway.opening == nil) }
        ForEach(model.nearestStations(to: here), id: \.name) { item in
            Button { model.showOnMap(.station(item.name)) } label: {
                HStack {
                    ForEach(model.network.lines(at: item.name)) { LineBullet($0, size: 26) }
                    Text(item.name + " station").font(.headline).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                    Spacer()
                    Text(distanceText(item.metres)).foregroundStyle(Color.secondary)
                }
            }
        }
        ForEach(model.nearestStops(to: here), id: \.stop.id) { item in
            VStack(alignment: .leading, spacing: 8) {
                Button { model.showOnMap(.stop(item.stop)) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(item.stop.name).font(.headline).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                        Spacer()
                        Text(distanceText(item.metres)).foregroundStyle(Color.secondary)
                    }
                }
                StopArrivals(stop: item.stop, limit: 3)
            }
        }
    }
}

private extension View {
    /// Before Liquid Glass, a tab bar over a map has no background of its own, which leaves its labels unreadable.
    @ViewBuilder func solidTabBarBeforeGlass() -> some View {
        if #available(iOS 26, *) { self } else { toolbarBackground(.visible, for: .tabBar) }
    }
}
