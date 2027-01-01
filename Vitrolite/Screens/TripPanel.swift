import SwiftUI

/// The trip on the map, over the bottom of it. Closed it is a summary; open it lists every step, and tapping one moves the map there.
///
/// Not a system sheet: that would cover the tab bar, and the details of a tapped vehicle or stop could not open over it.
struct TripPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    let trip: Journey
    @Binding var open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if open {
                // Only as tall as its steps, until they no longer fit.
                ViewThatFits(in: .vertical) {
                    details
                    ScrollView { details }.scrollIndicatorsFlash(onAppear: true) // the cut can fall between two steps
                }
                .frame(maxWidth: nil, maxHeight: textSize.isAccessibilitySize ? 250 : 400)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // Solid, so grey text stays readable over any map. The shadow is the card's alone, or the words would cast one too.
            RoundedRectangle(cornerRadius: 26).fill(Color(uiColor: .secondarySystemGroupedBackground)).shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text("\(Int(trip.minutes.rounded())) min").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                button(open ? "chevron.down" : "chevron.up", open ? "Hide Steps" : "Show Steps") { setOpen(!open) }
                button("xmark", "Close Trip") { model.shownTrip = nil }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Clock.text(trip.leaves)) to \(Clock.text(trip.arrives))").font(.subheadline).monospacedDigit()
                // At the largest sizes the map needs the room more than an open panel needs its title.
                if !open || !textSize.isAccessibilitySize {
                    Text("\(trip.from) to \(trip.to)").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            if !open, !textSize.isAccessibilitySize, !trip.rides.isEmpty { TripBar(trip: trip) }
            if !open, !alerts.isEmpty {
                Label("\(alerts.count) TTC alert\(alerts.count == 1 ? "" : "s") on this trip", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .warning))
            }
            if let warning { Label(warning, systemImage: "exclamationmark.triangle").font(.footnote) }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 15).onEnded { drag in
            if abs(drag.translation.height) > 30 { setOpen(drag.translation.height < 0) }
        })
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !alerts.isEmpty { TripAlerts(alerts: alerts) }
            JourneySteps(trip: trip) { step in
                let places = switch step { case .walk(let walk): walk.path; case .ride(let ride): ride.calls.compactMap(\.coordinate) }
                if !places.isEmpty { model.move(to: .fit(places)) }
            }
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true) // or a long step is cut short to make the rest fit
    }

    private var alerts: [ServiceAlert] { trip.alerts(in: model.allAlerts, now: Date()) }

    private var warning: String? {
        model.tripVehiclesMissing ? "Live buses and streetcars for this trip are not available right now." : nil
    }

    private var note: String? {
        guard let focus = model.focus else { return nil }
        switch focus.moment(at: model.now) {
        case .early: return "Live vehicles show here from an hour before each ride."
        case .watching: return "The map shows the next few vehicles for this trip. Train positions are estimates."
        case .over: return "The times of this trip have passed."
        case nil: return nil
        }
    }

    private func setOpen(_ new: Bool) { withAnimation(reduceMotion ? nil : .snappy) { open = new } }

    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.footnote.weight(.bold)).foregroundStyle(Color.primary)
                .frame(width: 32, height: 32).background(Color.primary.opacity(0.1), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityLabel(label)
    }
}
