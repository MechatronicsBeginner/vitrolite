import SwiftUI

struct PlanScreen: View {
    private struct Request: Hashable { let from: String, to: String, stepFree: Bool, attempt: Int }
    private struct Option: Identifiable { let id: Int, label: String, trip: Trip }
    private enum End: String, Identifiable { case from, to; var id: String { rawValue } }

    @Environment(AppModel.self) private var model
    @State private var options: [Option] = []
    @State private var message: String?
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
            ForEach(options) { option in card(option) }
        }
        .navigationTitle("Plan a Trip")
        .refreshable { attempt += 1 }
        .sheet(item: $picking) { end in
            StationPicker(title: end == .from ? "From" : "To", station: end == .from ? $model.origin : $model.destination)
        }
        .task(id: Request(from: model.origin, to: model.destination, stepFree: model.stepFreeOnly, attempt: attempt)) { await plan() }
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
        message = nil
        guard from != to else { message = "Pick two different stations."; return }
        if stepFree {
            let blocked = [from, to].filter { model.network.stepFree($0) != .yes }
            guard blocked.isEmpty else {
                message = blocked.map { "\($0): \(model.network.stepFree($0).label)." }.joined(separator: " ") + " Choose a step-free station nearby, or turn the option off."
                return
            }
        }
        message = "Checking the next trains at \(from)."
        let answers = await model.client.departures(at: from)
        guard !Task.isCancelled else { return }
        var waits: [String: Double]?, averaged: Set<String> = []
        if answers.values.contains(where: { $0 != nil }) {
            (waits, averaged) = model.planner.firstWaits(answers)
            guard waits?.isEmpty == false else {
                message = "No trains are predicted at \(from) right now. Service may have ended, or the station may be closed. Night buses follow many of the same streets."
                return
            }
        }
        leaving = Date()
        options = model.planner.options(from: from, to: to, stepFree: stepFree, firstWait: waits).enumerated().map { Option(id: $0.offset, label: $0.element.label, trip: $0.element.trip) }
        message = options.isEmpty ? "No trip was found between these stations right now." : waits == nil ? "Live times are not answering, so the first wait is an average." : nil
        if message == nil, options.contains(where: { averaged.contains($0.trip.legs[0].pattern.id) }) {
            message = "Live times are missing for part of this station, so some first waits are an average."
        }
    }
}
