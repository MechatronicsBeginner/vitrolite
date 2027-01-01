import SwiftUI

/// The picture beside Siri's words. It has no background of its own, because iOS puts it on glass, and no `AppModel`.
struct AnswerView: View {
    enum Answer: Sendable {
        case trains(StationBoard)
        case departures([StopDepartures], at: String, scheduled: Bool, branch: String, now: Date)
        case trip(Journey)
        case alerts([ServiceAlert])
        case words(String)
    }
    let answer: Answer
    private let palette: LinePalette = Store.load("palette") ?? .standard

    init(answer: Answer) { self.answer = answer }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch answer {
            case .trains(let board): trains(board)
            case .departures(let list, let place, let scheduled, let branch, let now): departures(list, place, scheduled, branch, now)
            case .trip(let trip): self.trip(trip)
            case .alerts(let list):
                ForEach(list.prefix(3)) { alert in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(alert.heading, systemImage: "exclamationmark.triangle").font(.headline)
                        Text(alert.title).font(.subheadline)
                    }
                    .accessibilityElement(children: .combine)
                }
                if list.count > 3 { note("\(list.count - 3) more in Vitrolite") }
            case .words(let text): Text(text).font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    @ViewBuilder private func trains(_ board: StationBoard) -> some View {
        Text(board.choice.station).font(.headline).accessibilityAddTraits(.isHeader)
        ForEach(board.rows) { row in
            line(badge: { badge(row.line.rawValue, line: row.line) }, title: "Toward \(row.terminus)",
                 times: row.times.map { times($0, scheduled: row.scheduled, from: board.date) } ?? "No answer", scheduled: row.scheduled && row.times != nil)
        }
        switch board.note {
        case .closed: note("No trains are running now.")
        case .live(let gaps, _): if gaps { note("From the TTC's backup feed, which leaves some trains out.") }
        case .noAnswer, .expired: note("The TTC's train times are not answering.")
        case .scheduled, .loading: EmptyView()
        }
    }

    @ViewBuilder private func departures(_ list: [StopDepartures], _ place: String, _ scheduled: Bool, _ branch: String, _ now: Date) -> some View {
        Text(place).font(.headline).accessibilityAddTraits(.isHeader)
        ForEach(list.prefix(4), id: \.self) { next in
            line(badge: { badge(next.route + (scheduled ? branch : ""), line: nil) }, title: Spoken.bay(next.stop.name) ?? next.stop.name,
                 times: times(next.times, scheduled: scheduled, from: now), scheduled: scheduled)
        }
        if !scheduled, !branch.isEmpty { note("Live times do not say which branch. Check the sign.") }
    }

    @ViewBuilder private func trip(_ trip: Journey) -> some View {
        Text("\(Clock.text(trip.leaves)) to \(Clock.text(trip.arrives))").font(.headline)
        note("\(Int(trip.minutes.rounded())) min to \(trip.to)")
        ForEach(Array(trip.rides.enumerated()), id: \.offset) { _, ride in
            line(badge: { badge(ride.number, line: ride.line) }, title: "\(ride.from.name) to \(ride.to.name)",
                 times: Clock.text(ride.from.time), scheduled: ride.source != .live)
        }
        if trip.metresWalked > 0 { note("\(distanceText(trip.metresWalked)) of walking, estimated") }
    }

    // MARK: Pieces

    private func line(@ViewBuilder badge: () -> some View, title: String, times: String, scheduled: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            badge()
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline)
                HStack(spacing: 5) {
                    Text(times).font(.headline).monospacedDigit()
                    if scheduled { Text("scheduled").font(.subheadline).foregroundStyle(.secondary) }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func times(_ times: [Date], scheduled: Bool, from now: Date) -> String {
        guard !times.isEmpty else { return "No trains due" }
        if scheduled { return times.prefix(2).map(Clock.text).joined(separator: ", ") }
        return times.prefix(3).map { "\(max(0, Int($0.timeIntervalSince(now) / 60)))" }.joined(separator: ", ") + " min"
    }

    private func badge(_ text: String, line: TransitLine?) -> some View {
        Text(text)
            .font(.subheadline.weight(.heavy)).lineLimit(1)
            .foregroundStyle(line.map(palette.textColor) ?? .white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(line.map(palette.color) ?? Color(uiColor: Route.isStreetcar(text) ? .streetcar : .bus), in: Capsule())
            .accessibilityLabel(line == nil ? "Route \(text)" : "Line \(text)")
    }

    private func note(_ text: String) -> some View { Text(text).font(.footnote).foregroundStyle(.secondary) }
}
