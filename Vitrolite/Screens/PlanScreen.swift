import SwiftUI

struct PlanScreen: View {
    private struct Request: Hashable { let from: TripEnd, to: TripEnd, stepFree: Bool, outages: Set<String>, avoiding: AvoidedLines, when: When, time: Date?, attempt: Int }
    private struct Option: Identifiable { let id: String, label: String, trip: Journey, alerts: [ServiceAlert] }
    private enum End: String, Identifiable { case from, to; var id: String { rawValue } }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var options: [Option] = []
    @State private var planning = false
    @State private var message: String?
    /// Set when the location is turned off, to offer a way to Settings.
    @State private var locationDenied = false
    /// Set when the plan stops because no trains are running, on a day the timetable does not cover.
    @State private var closed: SubwayState?
    @State private var avoided: [ServiceAlert] = []
    /// Launching with "-planAt 2027-01-04T08:30:00-05:00" plans for that time, for screenshots.
    /// With "-arriveBy YES" too, it plans to arrive by then.
    @State private var when: When = UserDefaults.standard.string(forKey: "planAt") == nil ? .now : UserDefaults.standard.bool(forKey: "arriveBy") ? .arrive : .depart
    @State private var time = UserDefaults.standard.string(forKey: "planAt").flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
    /// Launching with "-pickTime YES" opens the time sheet, for screenshots.
    @State private var pickingTime = UserDefaults.standard.bool(forKey: "pickTime")
    /// Launching with "-pickLines YES" opens the lines to avoid, for screenshots.
    @State private var pickingLines = UserDefaults.standard.bool(forKey: "pickLines")
    @ScaledMetric private var endLabel: CGFloat = 44
    /// Where the trip on screen starts and ends, so that a refresh does not look for the phone again.
    @State private var ends: (from: TripEnd, to: TripEnd)?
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
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        endRow("From", model.origin) { picking = .from }
                        Divider()
                        endRow("To", model.destination) { picking = .to }
                    }
                    Button { (model.origin, model.destination) = (model.destination, model.origin) } label: {
                        Image(systemName: "arrow.up.arrow.down").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                            .background(Color(uiColor: .tertiarySystemFill), in: Circle()).contentShape(Circle())
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // a larger arrow would leave its circle
                    }
                    .accessibilityLabel("Swap From and To")
                }
                .buttonStyle(.borderless) // or a tap anywhere in the row would press all three
                Group {
                    // Each on its own row at the largest sizes, where a date has to break into lines.
                    if textSize.isAccessibilitySize { VStack(alignment: .leading, spacing: 10) { choices } } else { WrappingRow { choices } }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .font(.subheadline)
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
            if !UserDefaults.standard.bool(forKey: "faresOnly") { ForEach(options) { option in JourneyCard(label: option.label, trip: option.trip, alerts: option.alerts) } }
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
        .sheet(isPresented: $pickingTime) { TimeSheet(when: $when, time: $time) }
        .sheet(isPresented: $pickingLines) { AvoidSheet(lines: $model.avoidedLines) }
        // A new outage changes the request, so an open step-free plan is worked out again.
        .task(id: Request(from: model.origin, to: model.destination, stepFree: model.stepFreeOnly,
                          outages: model.stepFreeOnly ? Set(model.elevatorOutages.keys) : [], avoiding: model.avoidedLines, when: when, time: when == .now ? nil : time, attempt: attempt)) {
            planning = true
            await plan()
            if !Task.isCancelled { planning = false }
            // Live times and countdowns go out of date, so a trip that leaves now is planned again every minute while it is on screen.
            while when == .now, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled, scenePhase == .active, !options.isEmpty { await plan(again: true) }
            }
        }
    }

    private var notes: some View {
        Section {} footer: {
            Text("Times marked Scheduled come from the TTC timetable and leave out delays, detours and closures. Only the first ride can use live times. Walks and waits are estimates.")
        }
    }

    @ViewBuilder private var choices: some View {
        @Bindable var model = model
        Button { pickingTime = true } label: {
            HStack(spacing: 6) {
                // A date needs the room more than the picture does.
                if when == .now { Image(systemName: "clock").accessibilityHidden(true) }
                Text(when == .now ? "Leave Now" : (when == .depart ? "Depart " : "Arrive by ") + Clock.moment(time, now: Date()))
                    .lineLimit(textSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: false) // never "8:3…": the chips go below each other instead
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .frame(minHeight: 30)
        }
        .accessibilityHint("Changes when to leave or arrive")
        Toggle(isOn: $model.stepFreeOnly) {
            HStack(spacing: 6) { Image(systemName: "figure.roll").accessibilityHidden(true); Text("Step-Free").fixedSize() }.frame(minHeight: 30)
        }
            .toggleStyle(.button)
        // Looks like the switch beside it, filled while it is on, but a tap opens the list.
        Toggle(isOn: Binding(get: { !model.avoidedLines.isEmpty }, set: { _ in pickingLines = true })) {
            Text(model.avoidedLines.title).fixedSize().frame(minHeight: 30)
        }
        .toggleStyle(.button)
        .accessibilityRepresentation {
            Button(model.avoidedLines.title) { pickingLines = true }.accessibilityHint("Chooses lines your trip will not use")
        }
    }

    private func endRow(_ label: String, _ end: TripEnd, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SplitRow(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(Color.secondary).frame(minWidth: endLabel, alignment: .leading)
                Text(end.name).font(.headline).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
            } trailing: { EmptyView() }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
    }

    // MARK: Planning

    /// - Parameter again: keeps what is on screen until there is something newer, and if nothing is found.
    private func plan(again: Bool = false) async {
        let stepFree = model.stepFreeOnly, avoiding = model.avoidedLines, now = Date(), leaving = when == .depart ? time : when == .now ? model.now : now
        // Live times only fit a trip that leaves now, or has to arrive soon.
        let isNow = when == .arrive || abs(leaving.timeIntervalSinceNow) < 60
        func clear() { (options, avoided, message, closed, locationDenied) = ([], [], nil, nil, false) }
        let from: TripEnd, to: TripEnd
        if again, let ends { (from, to) = ends } else {
            clear()
            ends = nil
            guard model.origin != model.destination else { message = "Pick two different places."; return }
            if when == .arrive, time <= now { message = "That time has passed. Choose a later one to arrive by."; return }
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
            ends = (from, to)
        }
        async let live = isNow ? model.liveTimes(near: from) : nil
        await model.refreshAlerts()
        let times = await live, outages = stepFree ? model.elevatorOutages : [:]
        let answer = await model.journeys.plan(from: from, to: to, stops: model.stops, at: leaving, arriveBy: when == .arrive ? time : nil, stepFree: stepFree, outages: Set(outages.keys), avoiding: avoiding.routes, live: times)
        guard !Task.isCancelled else { return }
        if again {
            if case .found(let found, _) = answer {
                if found.isEmpty { return }
                clear()
            }
        }
        switch answer {
        case .found(let found, let stations):
            show(found.map { ($0.label, $0.journey) }, avoiding: stations, outages, first: !again)
            if options.isEmpty {
                message = stations.isEmpty ? "No \(stepFree ? "step-free " : "")trip\(avoiding.without) was found " + (when == .arrive ? "that arrives by \(Clock.moment(time, now: now))." : "in the next 6 hours.")
                    : "No step-free trip right now. The TTC reports an elevator problem at \(stations.formatted()). Choose a place nearby, or turn the option off."
            } else if times?.silent == true, options.contains(where: { $0.trip.rides.first?.source == .scheduled }) {
                message = "Some live times are not answering, so a first ride may be scheduled, not live."
            }
        case .notCovered(let starts):
            let reason = starts.map { "The timetable in this app starts on \(Clock.day($0))." } ?? "The timetable in this app does not cover that day."
            let hint = starts == nil ? "" : " Choose that day or later to plan any trip."
            guard from.kind == .station, to.kind == .station, when == .now, isNow else {
                message = reason + hint + " Without it, only trips between two stations that leave now can be planned."
                return
            }
            await planBySubway(from.name, to.name, stepFree, reason, again)
        case .unreadable:
            guard from.kind == .station, to.kind == .station, when == .now, isNow else { message = "The timetable in this app could not be read."; return }
            await planBySubway(from.name, to.name, stepFree, "The timetable in this app could not be read.", again)
        }
    }

    private func show(_ found: [(String, Journey)], avoiding stations: [String], _ outages: [String: [ServiceAlert]], first isFirst: Bool = true) {
        // The same routes keep their card, and whether it is open, when new times come in.
        var routes: [String: Int] = [:]
        options = found.map { label, trip in
            let name = trip.rides.map { $0.number + " " + $0.from.code + " " + $0.to.code }.joined(separator: ", ")
            routes[name, default: 0] += 1
            return Option(id: name + " \(routes[name]!)", label: label, trip: trip, alerts: trip.alerts(in: model.allAlerts, now: Date()))
        }
        for alert in stations.flatMap({ outages[$0] ?? [] }) where !avoided.contains(alert) { avoided.append(alert) }
        guard isFirst else { return }
        // "-showTrip YES" opens the first trip on the map, for screenshots.
        if UserDefaults.standard.bool(forKey: "showTrip"), let first = options.first { model.showOnMap(first.trip) }
        // "-startRide YES" starts the first trip, also for screenshots.
        if UserDefaults.standard.bool(forKey: "startRide"), model.companion.ride == nil, let first = options.first { model.startRide(first.trip) }
    }

    /// Without a timetable: subway and LRT only, from live times at the start and the usual gaps after that.
    private func planBySubway(_ from: String, _ to: String, _ stepFree: Bool, _ reason: String, _ again: Bool) async {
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
        if state.opening != nil { (options, message, closed) = ([], nil, state); return }
        var waits: [String: Double]?, averaged: Set<String> = []
        if answers.values.contains(where: { $0 != nil }) {
            (waits, averaged) = model.planner.firstWaits(answers)
            guard waits?.isEmpty == false else {
                if again { return }
                message = state == .running ? "No trains are predicted at \(from) right now." : nil
                closed = state
                return
            }
        }
        let now = Date(), outages = stepFree ? model.elevatorOutages : [:]
        let found = stepFree ? model.planner.stepFreeOptions(from: from, to: to, outages: Set(outages.keys), without: model.avoidedLines.rail, firstWait: waits)
            : (options: model.planner.options(from: from, to: to, stepFree: false, without: model.avoidedLines.rail, firstWait: waits), avoided: [])
        if again, found.options.isEmpty { return }
        show(found.options.map { option in
            (option.label, Journey(option.trip, leaving: now, liveStart: waits != nil && !averaged.contains(option.trip.legs[0].pattern.id), network: model.network))
        }, avoiding: found.avoided, outages, first: !again)
        message = !options.isEmpty ? only
            : avoided.isEmpty ? "No trip\(model.avoidedLines.without) was found between these stations right now."
            : "No step-free trip right now. The TTC reports an elevator problem at \(found.avoided.formatted()). Choose a station nearby, or turn the option off."
    }
}

/// When a trip leaves or has to arrive.
enum When: Hashable { case now, depart, arrive }

/// Chooses the time of a trip. Nothing changes until Done, because every change plans the trip again.
private struct TimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var when: When
    @Binding var time: Date
    @State private var newWhen: When
    @State private var newTime: Date

    init(when: Binding<When>, time: Binding<Date>) {
        (_when, _time) = (when, time)
        _newWhen = State(wrappedValue: when.wrappedValue)
        _newTime = State(wrappedValue: max(time.wrappedValue, Date()))
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("When", selection: $newWhen) {
                    Text("Now").tag(When.now)
                    Text("Depart At").tag(When.depart)
                    Text("Arrive By").tag(When.arrive)
                }
                .pickerStyle(.segmented)
                if newWhen != .now {
                    DatePicker(newWhen == .depart ? "Depart At" : "Arrive By", selection: $newTime)
                        .datePickerStyle(.wheel).labelsHidden()
                        .environment(\.timeZone, AlertWatch.calendar.timeZone)
                }
            }
            .navigationTitle("When")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { (when, time) = (newWhen, newTime); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(uiColor: .systemGroupedBackground)) // glass lets the coloured bars behind it show through the dials
    }
}

/// Chooses lines to stay off. Nothing changes until Done, because every change plans the trip again.
private struct AvoidSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var lines: AvoidedLines
    @State private var new: AvoidedLines

    init(lines: Binding<AvoidedLines>) {
        _lines = lines
        _new = State(wrappedValue: lines.wrappedValue)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(TransitLine.allCases) { line in
                        Toggle(isOn: $new.chosen[line.rawValue]) { HStack(spacing: 12) { LineBullet(line); Text(line.name) } }
                    }
                } header: { Text("Subway and LRT") } footer: {
                    Text("Trips will not use the lines you turn on here. This stays until you turn them off or close the app.")
                }
                Section {
                    ForEach(AvoidedLines.streetcars(model.surface.streetcars), id: \.route) { car in
                        Toggle(isOn: $new.chosen[car.route]) { Text("\(car.route) \(car.name)") }
                    }
                } header: { Text("Streetcars") } footer: { Text("Includes the Blue Night streetcar on the same street.") }
                if !new.isEmpty { Section { Button("Turn All Off") { new = AvoidedLines() } } }
            }
            .navigationTitle("Avoid Lines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { lines = new; dismiss() } }
            }
        }
    }
}
