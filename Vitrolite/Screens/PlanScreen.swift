import SwiftUI

struct PlanScreen: View {
    private struct Request: Hashable { let from: TripEnd, to: TripEnd, stepFree: Bool, outages: Set<String>, leaving: Date?, attempt: Int }
    private struct Option: Identifiable { let id: Int, label: String, trip: Journey }
    private enum End: String, Identifiable { case from, to; var id: String { rawValue } }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var options: [Option] = []
    @State private var planning = false
    @State private var message: String?
    /// Set when the location is turned off, to offer a way to Settings.
    @State private var locationDenied = false
    /// Set when the plan stops because no trains are running, on a day the timetable does not cover.
    @State private var closed: SubwayState?
    @State private var avoided: [ServiceAlert] = []
    /// Launching with "-planAt 2027-01-04T08:30:00-05:00" plans for that time, for screenshots.
    @State private var later = UserDefaults.standard.string(forKey: "planAt") != nil
    @State private var leaveAt = UserDefaults.standard.string(forKey: "planAt").flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
    @State private var planned = Date.distantPast
    @State private var attempt = 0
    /// Launching with "-pickEnd YES" opens the picker, also for screenshots.
    @State private var picking: End? = UserDefaults.standard.bool(forKey: "pickEnd") ? .to : nil

    var body: some View {
        @Bindable var model = model
        List {
            if let ride = model.companion.ride {
                Section("Your Trip") {
                    Button { model.openRide() } label: {
                        HStack {
                            Text("\(ride.trip.from) to \(ride.trip.to)").foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            // "-tripsOnly YES" leaves the form out, to photograph the trips below it.
            if !UserDefaults.standard.bool(forKey: "tripsOnly") { Section {
                endRow("From", model.origin) { picking = .from }
                endRow("To", model.destination) { picking = .to }
                Button("Swap", systemImage: "arrow.up.arrow.down") { (model.origin, model.destination) = (model.destination, model.origin) }
                Toggle("Leave Later", isOn: $later)
                if later { DatePicker("Leave At", selection: $leaveAt).environment(\.timeZone, AlertWatch.calendar.timeZone) }
                Toggle("Step-Free Only", isOn: $model.stepFreeOnly)
            } footer: {
                if model.stepFreeOnly { Text("Uses only stations, stops and vehicles the TTC marks as accessible. Sidewalks are not checked, and many streetcar stops are not accessible.") }
            } }
            if planning { HStack { Text("Planning"); Spacer(); ProgressView() }.foregroundStyle(.secondary) }
            if let message {
                Section {
                    Text(message)
                    if locationDenied, let settings = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: settings) }
                }
            }
            if let closed {
                Section {
                    SubwayNote(state: closed)
                    if closed.offersNightBuses, let here = model.origin.coordinate { NightBuses(near: here, onlyLive: closed.opening == nil) }
                }
            }
            if model.stepFreeOnly, let problem = model.elevatorProblem {
                Section { Label(problem, systemImage: "exclamationmark.triangle") }
            }
            if !avoided.isEmpty {
                Section("Stations Avoided") { ForEach(avoided) { AlertCard(alert: $0) } }
            }
            // "-faresOnly YES" leaves the trips out, to photograph the fares below them.
            if !UserDefaults.standard.bool(forKey: "faresOnly") { ForEach(options) { option in JourneyCard(label: option.label, trip: option.trip) } }
            if options.contains(where: { $0.trip.mostFares > 0 }) { FareSection() }
            if !options.isEmpty { notes }
            let unplaced = model.stepFreeOnly ? model.network.unplacedElevatorOutages(in: model.alerts) : []
            if !unplaced.isEmpty {
                Section { ForEach(unplaced) { AlertCard(alert: $0) } } header: { Text("Other Elevator Alerts") } footer: {
                    Text("These could not be matched to a station, so trips here do not account for them.")
                }
            }
        }
        .navigationTitle("Plan a Trip")
        .navigationDestination(isPresented: $model.showsRide) { RideScreen() }
        .refreshable { attempt += 1 }
        .sheet(item: $picking) { end in
            EndPicker(title: end == .from ? "From" : "To", end: end == .from ? $model.origin : $model.destination)
        }
        .onChange(of: later) { if later, leaveAt < Date() { leaveAt = Date() } }
        // A plan that leaves now goes out of date while the app is away.
        .onChange(of: scenePhase) { if scenePhase == .active, !later, Date().timeIntervalSince(planned) > 120 { attempt += 1 } }
        // A new outage changes the request, so an open step-free plan is worked out again.
        .task(id: Request(from: model.origin, to: model.destination, stepFree: model.stepFreeOnly,
                          outages: model.stepFreeOnly ? Set(model.elevatorOutages.keys) : [], leaving: later ? leaveAt : nil, attempt: attempt)) {
            planning = true
            await plan()
            if !Task.isCancelled { planning = false }
        }
    }

    @ViewBuilder private var notes: some View {
        let routes = Set(options.flatMap { $0.trip.rides.map(\.route) })
        let alerts = later ? [] : model.alerts.filter { $0.effect != "Accessibility" && !routes.isDisjoint(with: $0.routes) }
        if !alerts.isEmpty { Section("Alerts on These Routes") { ForEach(alerts.prefix(6)) { AlertCard(alert: $0) } } }
        Section {} footer: {
            Text("Times marked scheduled come from the TTC timetable and leave out delays, detours and closures. Only the first ride can use live times. Walks are estimates.")
        }
    }

    private func endRow(_ label: String, _ end: TripEnd, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(Color.secondary).frame(minWidth: 52, alignment: .leading)
                Text(end.name).font(.headline).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.secondary)
            }
        }
    }

    // MARK: Planning

    private func plan() async {
        let stepFree = model.stepFreeOnly, leaving = later ? leaveAt : model.now
        // Live times only fit a trip that leaves now.
        let isNow = abs(leaving.timeIntervalSinceNow) < 60
        (options, avoided, message, closed, locationDenied) = ([], [], nil, nil, false)
        guard model.origin != model.destination else { message = "Pick two different places."; return }
        let from: TripEnd, to: TripEnd
        do { (from, to) = (try await model.located(model.origin), try await model.located(model.destination)) } catch {
            guard !Task.isCancelled else { return }
            message = error.localizedDescription
            locationDenied = error is LocationError
            return
        }
        guard [from, to].allSatisfy({ $0.coordinate.map(AppModel.isInToronto) ?? false }) else {
            message = "You are outside the Toronto area. Choose a station, stop or address to start from."
            return
        }
        async let live = isNow ? model.liveTimes(near: from) : nil
        await model.refreshAlerts()
        let times = await live, outages = stepFree ? model.elevatorOutages : [:]
        let answer = await model.journeys.plan(from: from, to: to, stops: model.stops, at: leaving, stepFree: stepFree, outages: Set(outages.keys), live: times)
        guard !Task.isCancelled else { return }
        planned = Date()
        switch answer {
        case .found(let found, let stations):
            show(found.map { ($0.label, $0.journey) }, avoiding: stations, outages)
            if options.isEmpty {
                message = stations.isEmpty ? "No \(stepFree ? "step-free " : "")trip was found in the next 6 hours."
                    : "No step-free trip right now. The TTC reports an elevator problem at \(stations.formatted()). Choose a place nearby, or turn the option off."
            } else if times?.silent == true, options.contains(where: { $0.trip.rides.first?.source == .scheduled }) {
                message = "Some live times are not answering, so a first ride may be scheduled, not live."
            }
        case .notCovered(let starts):
            let reason = starts.map { "The timetable in this app starts on \(Clock.day($0))." } ?? "The timetable in this app does not cover that day."
            let hint = starts == nil ? "" : " Use Leave Later to plan from that day on."
            guard from.kind == .station, to.kind == .station, isNow else {
                message = reason + hint + " Without it, only trips between two stations that leave now can be planned."
                return
            }
            await planBySubway(from.name, to.name, stepFree, reason)
        case .unreadable:
            guard from.kind == .station, to.kind == .station, isNow else { message = "The timetable in this app could not be read."; return }
            await planBySubway(from.name, to.name, stepFree, "The timetable in this app could not be read.")
        }
    }

    private func show(_ found: [(String, Journey)], avoiding stations: [String], _ outages: [String: [ServiceAlert]]) {
        options = found.enumerated().map { Option(id: $0.offset, label: $0.element.0, trip: $0.element.1) }
        for alert in stations.flatMap({ outages[$0] ?? [] }) where !avoided.contains(alert) { avoided.append(alert) }
        // "-showTrip YES" opens the first trip on the map, for screenshots.
        if UserDefaults.standard.bool(forKey: "showTrip"), let first = options.first { model.showOnMap(first.trip) }
        // "-startRide YES" starts the first trip, also for screenshots.
        if UserDefaults.standard.bool(forKey: "startRide"), model.companion.ride == nil, let first = options.first { model.startRide(first.trip) }
    }

    /// Without a timetable: subway and LRT only, from live times at the start and the usual gaps after that.
    private func planBySubway(_ from: String, _ to: String, _ stepFree: Bool, _ reason: String) async {
        let only = reason + " This plan uses the subway and LRT only."
        if stepFree {
            let blocked = [from, to].filter { model.network.stepFree($0) != .yes }
            guard blocked.isEmpty else {
                message = blocked.map { "\($0): \(model.network.stepFree($0).label)." }.joined(separator: " ") + " Choose a step-free station nearby, or turn the option off."
                return
            }
        }
        let answers = await model.client.departures(at: from)
        guard !Task.isCancelled else { return }
        let state = model.state(answers) { id in model.network.pattern(id)?.boardingIndex(from).map { (pattern: id, index: $0) } }
        if state.opening != nil { closed = state; return }
        var waits: [String: Double]?, averaged: Set<String> = []
        if answers.values.contains(where: { $0 != nil }) {
            (waits, averaged) = model.planner.firstWaits(answers)
            guard waits?.isEmpty == false else {
                message = state == .running ? "No trains are predicted at \(from) right now." : nil
                closed = state
                return
            }
        }
        let now = Date(), outages = stepFree ? model.elevatorOutages : [:]
        let found = stepFree ? model.planner.stepFreeOptions(from: from, to: to, outages: Set(outages.keys), firstWait: waits)
            : (options: model.planner.options(from: from, to: to, stepFree: false, firstWait: waits), avoided: [])
        show(found.options.map { option in
            (option.label, Journey(option.trip, leaving: now, liveStart: waits != nil && !averaged.contains(option.trip.legs[0].pattern.id), network: model.network))
        }, avoiding: found.avoided, outages)
        message = !options.isEmpty ? only
            : avoided.isEmpty ? "No trip was found between these stations right now."
            : "No step-free trip right now. The TTC reports an elevator problem at \(found.avoided.formatted()). Choose a station nearby, or turn the option off."
    }
}

/// One way to make a trip, step by step.
struct JourneyCard: View {
    @Environment(AppModel.self) private var model
    let label: String
    let trip: Journey
    @ScaledMetric private var barHeight: CGFloat = 30
    @ScaledMetric private var badgeWidth: CGFloat = 46

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                SplitRow(alignment: .firstTextBaseline) {
                    Text("\(Int(trip.minutes.rounded())) min").font(.largeTitle.weight(.bold))
                } trailing: {
                    Text("\(Clock.text(trip.leaves)) to \(Clock.text(trip.arrives))").foregroundStyle(.secondary).monospacedDigit()
                }
                if !trip.rides.isEmpty { bar }
                if let fare = trip.fareText(model.rider) { Text("TTC fare: \(fare)").font(.subheadline) }
            }
            .accessibilityElement(children: .combine)
            ForEach(trip.steps, id: \.self) { step in
                HStack(alignment: .top, spacing: 12) {
                    switch step {
                    case .walk(let walk):
                        Image(systemName: "figure.walk").foregroundStyle(.secondary).frame(width: badgeWidth).accessibilityHidden(true)
                        Text(text(walk)).font(.subheadline)
                    case .ride(let ride):
                        RouteBadge(ride: ride).frame(width: badgeWidth)
                        details(ride)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Button("Show on Map", systemImage: "map") { model.showOnMap(trip) }
            if model.companion.canStart(trip) {
                Button("Tell Me When to Get Off", systemImage: "bell") { model.startRide(trip) }
            }
        } header: {
            Text(label)
        }
    }

    private func text(_ walk: Journey.Walk) -> String {
        let minutes = "about \(max(1, Int((walk.seconds / 60).rounded()))) min"
        return walk.withinStation ? "Change trains at \(walk.to), \(minutes)" : "Walk \(distanceText(walk.metres)) to \(walk.to), \(minutes)"
    }

    private func details(_ ride: Journey.Ride) -> some View {
        let time = Clock.text(ride.from.time), wait = Int(trip.wait(before: ride).rounded())
        return VStack(alignment: .leading, spacing: 3) {
            Text(ride.from.name).font(.headline)
            Text("Toward \(ride.toward)").font(.subheadline)
            switch ride.source {
            case .live: timing("\(time), live", "dot.radiowaves.left.and.right").fontWeight(.semibold)
            case .scheduled: timing("\(time), scheduled", "calendar")
            case .average: Text("Wait about \(wait) min, the usual average").font(.subheadline)
            }
            if ride.branchUnclear {
                Text("The live time does not say which branch this is. Check that the sign says \(ride.number).").font(.footnote).foregroundStyle(.secondary)
            }
            Text("Ride \(ride.stops) stop\(ride.stops == 1 ? "" : "s"), \(max(1, Int(ride.minutes.rounded()))) min, to \(ride.to.name)").font(.subheadline)
        }
    }

    private func timing(_ text: String, _ icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(text)
        }
        .font(.subheadline)
    }

    /// Time drawn to scale: dashed for waiting and walking, solid for riding.
    private var bar: some View {
        GeometryReader { space in
            let scale = (space.size.width - CGFloat(trip.rides.count * 2 + 1) * 2) / max(1, trip.minutes)
            HStack(spacing: 2) {
                ForEach(Array(trip.rides.enumerated()), id: \.offset) { i, ride in
                    let ready = i == 0 ? trip.leaves : trip.rides[i - 1].to.time
                    gap(scale * ride.from.time.timeIntervalSince(ready) / 60)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(RouteBadge.fill(ride, model.palette))
                        .frame(width: max(4, scale * ride.minutes))
                        .overlay {
                            Text(ride.number).font(.subheadline.weight(.heavy)).foregroundStyle(RouteBadge.ink(ride, model.palette)).lineLimit(1).minimumScaleFactor(0.5)
                        }
                }
                if let last = trip.rides.last { gap(scale * trip.arrives.timeIntervalSince(last.to.time) / 60) }
            }
        }
        .frame(height: barHeight)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func gap(_ width: CGFloat) -> some View {
        if width > 1 {
            RoundedRectangle(cornerRadius: 3).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3])).frame(width: width)
        }
    }
}

/// The round line number for trains, and the route number in a shape of its own for streetcars and buses.
struct RouteBadge: View {
    @Environment(AppModel.self) private var model
    let ride: Journey.Ride

    static func fill(_ ride: Journey.Ride, _ palette: LinePalette) -> Color {
        ride.line.map(palette.color) ?? Color(uiColor: Route.isStreetcar(ride.route) ? .streetcar : .bus)
    }
    static func ink(_ ride: Journey.Ride, _ palette: LinePalette) -> Color { ride.line.map(palette.textColor) ?? .white }

    var body: some View {
        if let line = ride.line { LineBullet(line) } else {
            let streetcar = Route.isStreetcar(ride.route)
            Text(ride.number)
                .font(.subheadline.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 5).padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(Self.fill(ride, model.palette), in: RoundedRectangle(cornerRadius: streetcar ? 14 : 5))
                .accessibilityLabel("\(streetcar ? "Streetcar" : "Bus") \(ride.number)")
        }
    }
}
