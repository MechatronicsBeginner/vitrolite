import SwiftUI

/// Says that the subway is closed, or why there are no trains. Shows nothing while trains run, and nothing for a failed
/// feed unless the timetable says the subway is closed, because other notes cover that.
struct SubwayNote: View {
    static let missing = "No trains are predicted, but the timetable has some now. There may be a closure or a problem with the TTC's times."
    let state: SubwayState

    var body: some View {
        switch state {
        case .closed(let opening):
            note("The subway is closed here until \(Clock.text(opening))", "moon.zzz", "That comes from the TTC timetable. Train times are scheduled, not live.")
        case .failed(let opening?):
            note("Live times are not answering", "wifi.exclamationmark",
                 "By the TTC timetable, the subway is closed here until \(Clock.text(opening)). Train times are scheduled, not live.")
        case .noTrains:
            note("No trains are running here right now", "moon.zzz", "The timetable in this app does not cover today, so it cannot say when they start.")
        case .missing:
            Label(Self.missing, systemImage: "exclamationmark.triangle").font(.subheadline)
        case .running, .failed(nil):
            EmptyView()
        }
    }

    private func note(_ title: String, _ icon: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: icon).font(.subheadline.weight(.bold))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Blue Night routes near a place, each with its next live times.
struct NightBuses: View {
    @Environment(AppModel.self) private var model
    let near: Coordinate
    /// Hides routes with no live time, for when it is not certain that night service is running.
    var onlyLive = false
    @State private var times: [NightOption.ID: NightTimes]?
    @State private var problem: String?

    var body: some View {
        let options = model.night?.options(near: near) ?? []
        let shown = onlyLive ? options.filter { times?[$0.id] != nil } : options
        VStack(alignment: .leading, spacing: 14) {
            if !onlyLive || !shown.isEmpty {
                Text("Night Buses Nearby").font(.headline).accessibilityAddTraits(.isHeader)
                if let problem { Text("Could not get live times. \(problem)").font(.footnote).foregroundStyle(.secondary) }
                if options.isEmpty { Text("No night route stops within \(distanceText(NightNetwork.longReach)).").foregroundStyle(.secondary) }
                ForEach(shown) { row($0) }
            }
        }
        .task(id: near) {
            await repeating(every: 20) {
                do {
                    let answer = try await model.client.arrivals(of: options)
                    guard !Task.isCancelled else { return }
                    (times, problem) = (answer, nil)
                } catch {
                    if !Task.isCancelled { (times, problem) = ([:], error.localizedDescription) }
                }
            }
        }
    }

    private func row(_ option: NightOption) -> some View {
        let live = times?[option.id], place = live?.place ?? option.stops[0]
        return Button { model.showOnMap(.stop(place.stop)) } label: {
            SplitRow(alignment: .top) {
                Text(option.route).font(.title3.weight(.bold)).frame(minWidth: 46, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(model.routeNames[option.route] ?? "") \(option.direction.lowercased())")
                    Text("\(place.stop.name), \(distanceText(place.metres))").font(.footnote).foregroundStyle(Color.secondary)
                }
                .multilineTextAlignment(.leading)
            } trailing: {
                if let live {
                    TimesView(minutes: live.minutes)
                } else if times == nil {
                    ProgressView()
                } else {
                    Text(problem == nil ? "No live time" : "No answer").font(.subheadline).foregroundStyle(Color.secondary)
                }
            }
            .foregroundStyle(Color.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain) // keeps each row its own button inside a list
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the stop on the map")
    }
}

/// What the map offers while the subway is closed.
struct NightDetail: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TileSign(title: "Night Buses", subtitle: "Blue Night buses and streetcars", fill: .trim, text: .white)
            VStack(alignment: .leading, spacing: 14) {
                Button("Stops Near Me", systemImage: "location.fill") { Task { await model.findNearby() } }.buttonStyle(.bordered)
                Text("Or tap a station on the map to see the night buses beside it. Zoom in to see the buses themselves.")
                    .font(.subheadline).foregroundStyle(.secondary)
                firstTrains
                Text("Routes").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(model.night?.routes ?? [], id: \.self) { route in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(route).font(.title3.weight(.bold)).frame(minWidth: 46, alignment: .leading)
                        Text(model.routeNames[route] ?? "")
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder private var firstTrains: some View {
        let opening = model.openings
        if !opening.isEmpty {
            Text("First Trains").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(TransitLine.allCases.filter { opening[$0] != nil }) { line in
                SplitRow {
                    LineBullet(line)
                    Text(line.name)
                } trailing: {
                    Text(Clock.text(opening[line]!)).font(.body.weight(.semibold)).monospacedDigit()
                }
            }
            Text("From the TTC timetable, not live. Your station's first train may be later.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
