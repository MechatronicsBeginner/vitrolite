import SwiftUI

struct PlanScreen: View {
    private struct Request: Hashable { let from: String, to: String, stepFree: Bool, outages: Set<String>, attempt: Int }
    private struct Option: Identifiable { let id: Int, label: String, trip: Trip }
    private enum End: String, Identifiable { case from, to; var id: String { rawValue } }

    @Environment(AppModel.self) private var model
    @State private var options: [Option] = []
    @State private var message: String?
    /// Set when the plan stops because no trains are running.
    @State private var closed: SubwayState?
    @State private var avoided: [ServiceAlert] = []
    @State private var leaving = Date()
    @State private var attempt = 0
    @State private var picking: End?
    @ScaledMetric private var barHeight: CGFloat = 30

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                stationRow("From", model.origin) { picking = .from }
                stationRow("To", model.destination) { picking = .to }
                Button("Swap", systemImage: "arrow.up.arrow.down") { (model.origin, model.destination) = (model.destination, model.origin) }
                Toggle("Step-Free Only", isOn: $model.stepFreeOnly)
            } footer: {
                Text("Subway and LRT only. Buses and streetcars are on the map, but not in trip plans yet.")
            }
            if let message { Section { Text(message) } }
            if let closed {
                Section {
                    SubwayNote(state: closed)
                    if closed.offersNightBuses, let here = model.network.stations[model.origin] {
                        NightBuses(near: here, onlyLive: closed.opening == nil)
                    }
                }
            }
            if model.stepFreeOnly, let problem = model.elevatorProblem {
                Section { Label(problem, systemImage: "exclamationmark.triangle") }
            }
            if !avoided.isEmpty {
                Section("Stations Avoided") { ForEach(avoided) { AlertCard(alert: $0) } }
            }
            ForEach(options) { option in card(option) }
            let unplaced = model.stepFreeOnly ? model.network.unplacedElevatorOutages(in: model.alerts) : []
            if !unplaced.isEmpty {
                Section { ForEach(unplaced) { AlertCard(alert: $0) } } header: { Text("Other Elevator Alerts") } footer: {
                    Text("These could not be matched to a station, so trips here do not account for them.")
                }
            }
        }
        .navigationTitle("Plan a Trip")
        .refreshable { attempt += 1 }
        .sheet(item: $picking) { end in
            StationPicker(title: end == .from ? "From" : "To", station: end == .from ? $model.origin : $model.destination)
        }
        // A new outage changes the request, so an open step-free plan is worked out again.
        .task(id: Request(from: model.origin, to: model.destination, stepFree: model.stepFreeOnly,
                          outages: model.stepFreeOnly ? Set(model.elevatorOutages.keys) : [], attempt: attempt)) { await plan() }
    }

    private func stationRow(_ label: String, _ station: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(Color.secondary).frame(minWidth: 52, alignment: .leading)
                Text(station).font(.headline).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(Color.secondary)
            }
        }
    }

    private func card(_ option: Option) -> some View {
        let trip = option.trip
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                SplitRow(alignment: .firstTextBaseline) {
                    Text("\(Int(trip.minutes.rounded())) min").font(.largeTitle.weight(.bold))
                } trailing: {
                    Text("arrive \(Clock.text(leaving.addingTimeInterval(trip.minutes * 60)))").foregroundStyle(.secondary)
                }
                bar(trip)
            }
            .accessibilityElement(children: .combine)
            ForEach(trip.legs, id: \.self) { leg in
                HStack(alignment: .top, spacing: 12) {
                    LineBullet(leg.pattern.line)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(leg.walk > 0 ? "Change at" : "Board at") \(leg.from)").font(.headline)
                        Text("Toward \(leg.pattern.terminus). Wait about \(Int(leg.wait.rounded())) min.").font(.subheadline)
                        Text("Ride \(leg.stops) stop\(leg.stops == 1 ? "" : "s"), \(Int(leg.ride.rounded())) min, to \(leg.to).").font(.subheadline)
                    }
                }
            }
            Button("Show on Map", systemImage: "map") { model.showOnMap(trip) }
        } header: {
            Text(option.label)
        }
    }

    /// Time drawn to scale: dashed for waiting and walking, solid for riding.
    private func bar(_ trip: Trip) -> some View {
        GeometryReader { space in
            let scale = (space.size.width - CGFloat(trip.legs.count * 2) * 2) / trip.minutes
            HStack(spacing: 2) {
                ForEach(trip.legs, id: \.self) { leg in
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3]))
                        .frame(width: max(2, scale * (leg.wait + leg.walk)))
                    RoundedRectangle(cornerRadius: 3)
                        .fill(model.palette.color(leg.pattern.line))
                        .frame(width: max(4, scale * leg.ride))
                        .overlay { Text(leg.pattern.line.rawValue).font(.subheadline.weight(.heavy)).foregroundStyle(model.palette.textColor(leg.pattern.line)) }
                }
            }
        }
        .frame(height: barHeight)
        .accessibilityHidden(true)
    }

    private func plan() async {
        let from = model.origin, to = model.destination, stepFree = model.stepFreeOnly
        options = []
        avoided = []
        message = nil
        closed = nil
        guard from != to else { message = "Pick two different stations."; return }
        if stepFree {
            let blocked = [from, to].filter { model.network.stepFree($0) != .yes }
            guard blocked.isEmpty else {
                message = blocked.map { "\($0): \(model.network.stepFree($0).label)." }.joined(separator: " ") + " Choose a step-free station nearby, or turn the option off."
                return
            }
        }
        message = "Checking the next trains at \(from)."
        async let departures = model.client.departures(at: from)
        if stepFree { await model.refreshAlerts() }
        let answers = await departures
        guard !Task.isCancelled else { return }
        let state = model.state(answers) { id in model.network.pattern(id)?.boardingIndex(from).map { (pattern: id, index: $0) } }
        if state.opening != nil {
            closed = state
            message = nil
            return
        }
        var waits: [String: Double]?, averaged: Set<String> = []
        if answers.values.contains(where: { $0 != nil }) {
            (waits, averaged) = model.planner.firstWaits(answers)
            guard waits?.isEmpty == false else {
                message = state == .running ? "No trains are predicted at \(from) right now." : nil
                closed = state
                return
            }
        }
        leaving = Date()
        let outages = stepFree ? model.elevatorOutages : [:]
        let found = stepFree ? model.planner.stepFreeOptions(from: from, to: to, outages: Set(outages.keys), firstWait: waits)
            : (options: model.planner.options(from: from, to: to, stepFree: false, firstWait: waits), avoided: [])
        options = found.options.enumerated().map { Option(id: $0.offset, label: $0.element.label, trip: $0.element.trip) }
        for alert in found.avoided.flatMap({ outages[$0] ?? [] }) where !avoided.contains(alert) { avoided.append(alert) }
        message = options.isEmpty && !avoided.isEmpty ? "No step-free trip right now. The TTC reports an elevator problem at \(found.avoided.formatted()). Choose a station nearby, or turn the option off."
            : options.isEmpty ? "No trip was found between these stations right now." : waits == nil ? "Live times are not answering, so the first wait is an average." : nil
        if message == nil, options.contains(where: { averaged.contains($0.trip.legs[0].pattern.id) }) {
            message = "Live times are missing for part of this station, so some first waits are an average."
        }
    }
}
