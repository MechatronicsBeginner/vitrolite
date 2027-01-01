import SwiftUI

/// The trip under way: what to do now, the stops left, and what comes after.
struct RideScreen: View {
    @Environment(AppModel.self) private var model
    @ScaledMetric private var badgeWidth: CGFloat = 46

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 5)) { _ in
            List {
                if let ride = model.companion.ride { content(ride, ride.stage(at: model.companion.now)) }
            }
        }
        .navigationTitle("Your Trip")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func content(_ ride: RideAlong, _ stage: RideAlong.Stage) -> some View {
        switch stage {
        case .toBoard(let k):
            let leg = ride.legs[k]
            Section {
                card(leg.ride, "Get on at \(leg.ride.from.name)", "Toward \(leg.ride.toward), about \(Clock.text(leg.times[0]))")
                source(ride, k)
                gotOn(k)
            }
            stops(ride, k, from: 0, title: "Stops")
        case .missed(let k):
            let leg = ride.legs[k]
            Section {
                card(leg.ride, "You may miss this connection", "The \(leg.vehicleWord) at \(Clock.text(leg.times[0])) leaves \(leg.ride.from.name) before you get there.")
                Button("Plan Again From \(leg.ride.from.name)", systemImage: "arrow.triangle.2.circlepath") { planAgain(from: leg.ride) }
                gotOn(k)
            }
        case .riding(let k, let next):
            let leg = ride.legs[k], left = leg.last - next + 1
            Section {
                card(leg.ride, left == 1 ? "Get off at the next stop" : "Get off at \(leg.ride.to.name)",
                     left == 1 ? "\(leg.ride.to.name), about \(Clock.text(leg.times[leg.last]))" : "\(left) stops left. Next is \(leg.ride.calls[next].name).")
                source(ride, k)
                if leg.told == nil, next <= 2 { gotOn(k) }
                Menu {
                    Section("Which stop are you leaving now?") {
                        ForEach(Array(leg.ride.calls.indices.dropLast()), id: \.self) { stop in
                            Button(leg.ride.calls[stop].name) { model.companion.left(stop, of: k) }
                        }
                    }
                    // A menu's label is cut off, not wrapped, at the largest text sizes, so it stays short.
                } label: { Label("Correct My Stop", systemImage: "location") }
            }
            stops(ride, k, from: next, title: "Stops Left")
        case .walking:
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "figure.walk").font(.title).frame(width: badgeWidth).accessibilityHidden(true)
                    words("Walk to \(ride.trip.to)", "About \(max(1, Int((ride.lastWalk / 60).rounded()))) min")
                }
            }
        case .over:
            Section { words("You should be there", "This trip was to \(ride.trip.to).") }
        }
        later(ride, stage)
        reminders
        Section { Button(stage == .over ? "Done" : "End Trip") { model.endRide() } }
    }

    // MARK: Now

    private func card(_ ride: Journey.Ride, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            RouteBadge(ride: ride).frame(width: badgeWidth)
            words(title, detail)
        }
        .accessibilityElement(children: .combine)
    }

    private func words(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.bold))
            Text(detail)
        }
    }

    private func source(_ ride: RideAlong, _ k: Int) -> some View {
        let icon = switch ride.tracking(k) {
        case .seen: "dot.radiowaves.left.and.right"
        case .lost: "exclamationmark.triangle"
        case .told: "hand.tap"
        case .scheduled, .average: "calendar"
        }
        return Label(ride.source(k), systemImage: icon).font(.subheadline)
    }

    private func gotOn(_ k: Int) -> some View {
        Button("I Just Got On", systemImage: "checkmark.circle") { model.companion.left(0, of: k) }
    }

    private func planAgain(from ride: Journey.Ride) {
        let from: TripEnd? = if ride.line != nil { .station(ride.from.name, in: model.network) } else { model.stops.first { $0.code == ride.from.code }.map(TripEnd.stop) }
        model.endRide()
        model.plan(from: from, to: nil)
    }

    // MARK: Later

    private func stops(_ ride: RideAlong, _ k: Int, from first: Int, title: String) -> some View {
        let leg = ride.legs[k]
        return Section(title) {
            ForEach(Array(first...leg.last), id: \.self) { stop in
                SplitRow {
                    Text(leg.ride.calls[stop].name).fontWeight(stop == leg.last ? .bold : nil)
                } trailing: {
                    Text(Clock.text(leg.times[stop])).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func later(_ ride: RideAlong, _ stage: RideAlong.Stage) -> some View {
        let now: Int? = switch stage { case .toBoard(let k), .missed(let k), .riding(let k, _): k; case .walking, .over: nil }
        if let now, now + 1 < ride.legs.count {
            Section("After That") {
                ForEach(Array(ride.legs.indices.dropFirst(now + 1)), id: \.self) { k in
                    let leg = ride.legs[k]
                    HStack(alignment: .top, spacing: 12) {
                        RouteBadge(ride: leg.ride).frame(width: badgeWidth)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(leg.ride.from.name).font(.headline)
                            Text("Toward \(leg.ride.toward), about \(Clock.text(leg.times[0]))").font(.subheadline)
                            Text("Get off at \(leg.ride.to.name), about \(Clock.text(leg.times[leg.last]))").font(.subheadline)
                            Text(ride.source(k)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var reminders: some View {
        Section {
            if model.companion.notificationsAllowed == false {
                Text("Notifications are turned off, so Vitrolite cannot tell you when to get off.")
                if let settings = URL(string: UIApplication.openSettingsURLString) { Link("Open Settings", destination: settings) }
            } else {
                Label("You get a notification about 2 minutes, or one stop, before you get off.", systemImage: "bell").font(.subheadline)
            }
        } footer: {
            Text("Vitrolite can only check the TTC while it is open. While your phone is locked, the notification uses the last times it had and can be early or late. Open the app once you are on board, and watch for your stop.")
        }
    }
}
