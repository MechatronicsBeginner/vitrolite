import SwiftUI

/// Where a time comes from, as an icon and a word. Colour only repeats it: green is also Line 2, and red is also the app's buttons.
struct SourceLabel: View {
    let source: Journey.Source
    /// Such as "8:48 AM", in front of the word.
    var time = ""

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
            if !time.isEmpty { Text(time).foregroundStyle(Color.primary).monospacedDigit() }
            Text(word).fontWeight(source == .live ? .semibold : nil).foregroundStyle(tint)
        }
        .font(.subheadline)
    }

    private var tint: Color { source == .live ? Color(uiColor: .live) : Color.secondary }
    private var word: String {
        switch source {
        case .live: "Live"
        case .scheduled: "Scheduled"
        case .average: "Usual average"
        }
    }
    private var icon: String {
        switch source {
        case .live: "dot.radiowaves.left.and.right"
        case .scheduled: "calendar"
        case .average: "clock.badge.questionmark"
        }
    }
}

/// One way to make a trip: a summary to compare with the others, and every step once it is tapped.
struct JourneyCard: View {
    @Environment(AppModel.self) private var model
    let label: String
    let trip: Journey
    let alerts: [ServiceAlert]
    /// Launching with "-expandTrips YES" opens every card, for screenshots.
    @State private var expanded = UserDefaults.standard.bool(forKey: "expandTrips")

    var body: some View {
        Section {
            if !alerts.isEmpty { TripAlerts(alerts: alerts) }
            Button { expanded.toggle() } label: { summary }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Hides the steps" : "Shows every step")
            if expanded {
                JourneySteps(trip: trip)
                if let fare = trip.fareText(model.rider) { Text("TTC fare: \(fare)").font(.subheadline) }
                Button("Show on Map", systemImage: "map") { model.showOnMap(trip) }
                if model.companion.canStart(trip) {
                    Button("Tell Me When to Get Off", systemImage: "bell") { model.startRide(trip) }
                }
            }
        } header: {
            Text(label)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            SplitRow(alignment: .firstTextBaseline) {
                Text("\(Int(trip.minutes.rounded())) min").font(.title.weight(.bold))
            } trailing: {
                Text("\(Clock.text(trip.leaves)) to \(Clock.text(trip.arrives))").foregroundStyle(Color.secondary).monospacedDigit()
            }
            if !trip.rides.isEmpty { TripBar(trip: trip) }
            if let first = trip.rides.first { departure(first) }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(facts).font(.subheadline).foregroundStyle(Color.secondary)
                Spacer(minLength: 8)
                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary).accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var facts: String {
        let walk = trip.walks.isEmpty ? "No walking" : "Walk \(Journey.minutes(trip.minutesWalked)) min"
        return [walk, trip.transferText].compactMap { $0 }.joined(separator: " · ")
    }

    /// Counts down only while the time is live, and by itself, so the rest of the card is not drawn again.
    private func departure(_ ride: Journey.Ride) -> some View {
        TimelineView(.periodic(from: Date(), by: 15)) { clock in
            VStack(alignment: .leading, spacing: 2) {
                SourceLabel(source: ride.source, time: Clock.text(ride.from.time) + (ride.countdown(at: clock.date).map { ", \($0)" } ?? ""))
                Text("from \(ride.from.name)").font(.subheadline).foregroundStyle(Color.secondary)
            }
        }
    }
}

/// What the TTC says about the routes of a trip, in its own words. Long ones are cut, never reworded, and a tap shows the rest.
struct TripAlerts: View {
    let alerts: [ServiceAlert]
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(open ? alerts : Array(alerts.prefix(1))) { alert in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(uiColor: .warning)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(alert.heading.capitalized).font(.subheadline.weight(.bold)).foregroundStyle(Color(uiColor: .warning))
                            Text(alert.title).font(.subheadline).foregroundStyle(Color.primary).lineLimit(open ? nil : textSize.isAccessibilitySize ? 5 : 2)
                            if open, !alert.detail.isEmpty, alert.detail != alert.title { Text(alert.detail).font(.footnote).foregroundStyle(Color.secondary) }
                        }
                    }
                }
                if !open, alerts.count > 1 {
                    Text("\(alerts.count - 1) more alert\(alerts.count == 2 ? "" : "s")").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .warning))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityHint(open ? "Shows less" : "Shows the full alert")
    }
}

/// Every walk, wait and ride of a trip. Rows only, so it goes in a list's section or in a stack.
struct JourneySteps: View {
    let trip: Journey
    /// Makes each walk and ride a button.
    var onSelect: ((Journey.Step) -> Void)?
    @ScaledMetric private var badgeWidth: CGFloat = 46

    var body: some View {
        ForEach(trip.legs, id: \.self) { leg in
            if let onSelect, let step = leg.step {
                Button { onSelect(step) } label: { row(leg).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
            } else { row(leg) }
        }
    }

    private func row(_ leg: Journey.Leg) -> some View {
        HStack(alignment: .top, spacing: 12) {
            switch leg {
            case .walk(let walk):
                Image(systemName: "figure.walk").foregroundStyle(Color.secondary).frame(width: badgeWidth).accessibilityHidden(true)
                Text(text(walk)).font(.subheadline)
            case .wait(let minutes, let ride):
                Image(systemName: "clock").foregroundStyle(Color.secondary).frame(width: badgeWidth).accessibilityHidden(true)
                Text("Wait about \(Journey.minutes(minutes)) min" + (ride.bay.map { " at \($0)" } ?? "")).font(.subheadline)
            case .ride(let ride):
                RouteBadge(ride: ride).frame(width: badgeWidth)
                details(ride)
            }
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }

    private func text(_ walk: Journey.Walk) -> String {
        let minutes = "about \(Journey.minutes(walk.seconds / 60)) min"
        return walk.withinStation ? "Change trains at \(walk.to), \(minutes)" : "Walk \(distanceText(walk.metres)) to \(walk.to), \(minutes)"
    }

    private func details(_ ride: Journey.Ride) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(ride.from.name).font(.headline)
            Text("Toward \(ride.toward)").font(.subheadline)
            SourceLabel(source: ride.source, time: (ride.source == .average ? "About " : "") + Clock.text(ride.from.time))
            if ride.branchUnclear {
                Text("The live time does not say which branch this is. Check that the sign says \(ride.number).").font(.footnote).foregroundStyle(Color.secondary)
            }
            Text("Ride \(ride.stops) stop\(ride.stops == 1 ? "" : "s"), \(Journey.minutes(ride.minutes)) min, to \(ride.to.name)").font(.subheadline)
        }
    }
}

/// A trip at a glance: rides as coloured blocks to scale, walks as grey ones, and waits as a thin line between them.
/// At the largest text sizes the numbers would not fit their blocks, so it becomes a row of labels that wraps.
struct TripBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    let trip: Journey
    @ScaledMetric private var height: CGFloat = 30
    /// Room for one digit, and the sides.
    @ScaledMetric private var digit: CGFloat = 9
    private static let gap: CGFloat = 3

    var body: some View {
        Group { if textSize.isAccessibilitySize { labels } else { blocks } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(trip.rides.map { RouteBadge.name($0) }.joined(separator: ", then "))
    }

    private var blocks: some View {
        GeometryReader { space in
            let legs = trip.legs
            let widths = BarWidths.share(Double(space.size.width - Self.gap * CGFloat(legs.count - 1)), minutes: legs.map(\.minutes), minimums: legs.map(minimum))
            HStack(spacing: Self.gap) {
                ForEach(Array(zip(legs, widths).enumerated()), id: \.offset) { _, part in
                    block(part.0, CGFloat(part.1))
                }
            }
            .frame(height: height)
        }
        .frame(height: height)
    }

    private func minimum(_ leg: Journey.Leg) -> Double {
        switch leg {
        case .walk: Double(digit) * 2
        case .wait: 6
        case .ride(let ride): Double(digit) * Double(ride.number.count + 1) + 4
        }
    }

    @ViewBuilder private func block(_ leg: Journey.Leg, _ width: CGFloat) -> some View {
        switch leg {
        case .walk:
            Capsule().fill(Color(uiColor: .systemGray)).frame(width: width, height: height * 0.66)
                .overlay { Image(systemName: "figure.walk").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .systemBackground)).minimumScaleFactor(0.5) }
        case .wait:
            Capsule().fill(Color(uiColor: .systemGray)).frame(width: width, height: 3)
        case .ride(let ride):
            RoundedRectangle(cornerRadius: 6).fill(RouteBadge.fill(ride, model.palette)).frame(width: width, height: height)
                .overlay {
                    Text(ride.number).font(.subheadline.weight(.heavy)).foregroundStyle(RouteBadge.ink(ride, model.palette)).lineLimit(1).minimumScaleFactor(0.5)
                }
        }
    }

    private var labels: some View {
        WrappingRow(spacing: 10) {
            ForEach(Array(trip.legs.enumerated()), id: \.offset) { i, leg in
                HStack(spacing: 10) {
                    if i > 0 { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.secondary) }
                    switch leg {
                    case .walk: amount("figure.walk", leg.minutes)
                    case .wait: amount("clock", leg.minutes)
                    case .ride(let ride): RouteBadge(ride: ride).fixedSize()
                    }
                }
            }
        }
    }

    private func amount(_ icon: String, _ minutes: Double) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text("\(Journey.minutes(minutes)) min")
        }
        .font(.subheadline)
        .foregroundStyle(Color.primary)
        .fixedSize()
    }
}

/// Lays views out in a line that wraps, like words.
struct WrappingRow: Layout {
    var spacing: CGFloat = 8

    private func places(_ subviews: Subviews, within width: CGFloat) -> (spots: [CGRect], size: CGSize) {
        var spots: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        var first = 0 // of the line being filled
        /// Centres a finished line, because its views differ in height.
        func finish() { for i in first..<spots.count { spots[i].origin.y += (line - spots[i].height) / 2 }; first = spots.count }
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { finish(); (x, y, line) = (0, y + line + spacing, 0) }
            spots.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        finish()
        return (spots, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        places(subviews, within: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, places(subviews, within: bounds.width).spots) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: .unspecified)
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
    static func name(_ ride: Journey.Ride) -> String {
        "\(ride.line != nil ? "Line" : Route.isStreetcar(ride.route) ? "Streetcar" : "Bus") \(ride.number)"
    }

    var body: some View {
        if let line = ride.line { LineBullet(line) } else {
            Text(ride.number)
                .font(.subheadline.weight(.heavy)).lineLimit(1).minimumScaleFactor(0.5)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 5).padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                .background(Self.fill(ride, model.palette), in: RoundedRectangle(cornerRadius: Route.isStreetcar(ride.route) ? 14 : 5))
                .accessibilityLabel(Self.name(ride))
        }
    }
}
