import SwiftUI

/// Repeats work while a view is on screen.
func repeating(every seconds: Double, _ work: @MainActor @Sendable () async -> Void) async {
    while !Task.isCancelled {
        await work()
        try? await Task.sleep(for: .seconds(seconds))
    }
}

enum Clock {
    private static let toronto: Date.FormatStyle = {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: "America/Toronto") ?? .current
        return style
    }()
    static func text(_ date: Date) -> String { date.formatted(toronto) }
    /// Such as "February 13, 2027".
    static func day(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .long, time: .omitted)
        style.timeZone = toronto.timeZone
        return date.formatted(style)
    }
}

func minutesText(_ minutes: Int) -> String { minutes < 1 ? "Due" : "\(minutes) min" }

func distanceText(_ metres: Double) -> String {
    metres < 950 ? "\(Int((metres / 10).rounded()) * 10) m" : String(format: "%.1f km", metres / 1000)
}

/// The round line number. The digit is always there, so colour never carries meaning alone.
struct LineBullet: View {
    @Environment(AppModel.self) private var model
    let line: TransitLine
    @ScaledMetric private var size: CGFloat
    init(_ line: TransitLine, size: CGFloat = 30) { self.line = line; _size = ScaledMetric(wrappedValue: size) }

    var body: some View {
        Text(line.rawValue)
            .font(.system(size: size * 0.58, weight: .heavy))
            .foregroundStyle(model.palette.textColor(line))
            .frame(width: size, height: size)
            .background(model.palette.color(line), in: Circle())
            .accessibilityLabel("Line \(line.rawValue)")
    }
}

/// Details on the left and times on the right. At the largest text sizes the times move underneath, so neither is squeezed.
struct SplitRow<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    var alignment = VerticalAlignment.center
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) { leading }
                trailing
            }
        } else {
            HStack(alignment: alignment, spacing: 12) {
                leading
                Spacer(minLength: 8)
                trailing
            }
        }
    }
}

extension View {
    /// The material Apple uses for controls that float over content: Liquid Glass, or a blur before iOS 26.
    @ViewBuilder func floating<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape).shadow(color: .black.opacity(0.2), radius: 4, y: 1)
        }
    }
}

/// "3 min, then 7, 11"
struct TimesView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    /// Nil when that platform did not answer.
    let minutes: [Int]?

    var body: some View {
        if textSize.isAccessibilitySize, let minutes, let first = minutes.first {
            // One line at the largest sizes, shrinking before it would run off the screen.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(minutesText(first)).font(.title3.weight(.bold)).monospacedDigit()
                if minutes.count > 1 {
                    Text("then " + minutes.dropFirst().prefix(2).map(String.init).joined(separator: ", "))
                        .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityElement(children: .combine)
        } else {
            stacked
        }
    }

    private var stacked: some View {
        VStack(alignment: .trailing, spacing: 1) {
            if let minutes {
                if let first = minutes.first {
                    Text(minutesText(first)).font(.title3.weight(.bold)).monospacedDigit()
                    if minutes.count > 1 {
                        Text("then " + minutes.dropFirst().map(String.init).joined(separator: ", "))
                            .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                } else {
                    Text("None due").font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Text("No answer").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// "8:42 AM, then 8:47 AM, 8:52 AM". Clock times, so they never look like the live "3 min".
struct ScheduledTimesView: View {
    @Environment(\.dynamicTypeSize) private var textSize
    let times: [Date]?

    var body: some View {
        VStack(alignment: .trailing, spacing: 1) {
            if textSize.isAccessibilitySize, let times, let first = times.first {
                // One line at the largest sizes, because rows on the line diagram have a fixed height.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Clock.text(first)).font(.body.weight(.semibold)).monospacedDigit()
                    if times.count > 1 { Text("then " + Clock.text(times[1])).font(.footnote).foregroundStyle(.secondary).monospacedDigit() }
                }
            } else if let times, let first = times.first {
                Text(Clock.text(first)).font(.body.weight(.semibold)).monospacedDigit()
                if times.count > 1 {
                    Text("then " + times.dropFirst().map(Clock.text).joined(separator: ", "))
                        .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
            } else {
                Text("No answer").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }
}

/// Goes above every list of timetable times.
struct ScheduledNote: View {
    /// False when the timetable has nothing for now either.
    let hasTimes: Bool
    /// Set when the TTC still answers for this line, but always with the same times.
    var stopped: TransitLine?
    private var reason: String {
        stopped.map { "The TTC's live times for Line \($0.rawValue) have stopped changing, so they would be wrong." } ?? "Live times are not answering."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(hasTimes ? "Scheduled, not live" : "No train times", systemImage: "calendar").font(.subheadline.weight(.bold))
            Text(hasTimes ? "\(reason) These come from the TTC timetable and leave out delays and closures."
                 : "\(reason) The timetable in this app does not cover right now.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Says that subway times come from the TTC's second feed, which sometimes leaves trains out.
struct BackupNote: View {
    static let text = "Using the TTC's backup feed. Some trains may be missing.", icon = "exclamationmark.arrow.triangle.2.circlepath"
    var body: some View { Label(Self.text, systemImage: Self.icon).font(.subheadline) }
}

/// Subway and LRT departures for one station: live, or from the timetable when nothing live answers.
struct StationDepartures: View {
    @Environment(AppModel.self) private var model
    let station: String
    /// Also lists the night buses while the subway is closed.
    var withNightBuses = false
    @State private var state: SubwayState?
    @State private var departures: [String: [Int]?]?
    @State private var scheduled: [String: [Date]]?
    /// Timetable times for lines whose live ones stopped changing. Kept in their own list, under their own note.
    @State private var stopped: [TransitLine: [String: [Date]]] = [:]
    @State private var onBackup = false

    var body: some View {
        // A stack, not a Group: .task on a Group would start one loop per row.
        VStack(alignment: .leading, spacing: 14) {
            if let departures {
                if let state { SubwayNote(state: state) }
                // Before the trains, which are hours away.
                if withNightBuses, let state, state.offersNightBuses, let here = model.network.stations[station] {
                    NightBuses(near: here, onlyLive: state.opening == nil)
                    if state.opening != nil { Text("First Trains").font(.headline).accessibilityAddTraits(.isHeader) }
                }
                if let scheduled, state?.opening == nil { ScheduledNote(hasTimes: !scheduled.isEmpty) }
                rows(departures.keys, scheduled) { TimesView(minutes: departures[$0] ?? nil) }
                if onBackup, scheduled == nil, !departures.isEmpty { BackupNote().foregroundStyle(.secondary) }
                ForEach(TransitLine.allCases.filter { stopped[$0] != nil }) { line in
                    let times = stopped[line] ?? [:]
                    // While the subway is closed, the note above already says that every time is scheduled.
                    if state?.opening == nil { ScheduledNote(hasTimes: !times.isEmpty, stopped: line) }
                    rows(model.network.patterns(on: line).filter { $0.boardingIndex(station) != nil }.map(\.id), times) { _ in EmptyView() }
                }
            } else {
                HStack { Text("Getting times"); Spacer(); ProgressView() }.foregroundStyle(.secondary)
            }
        }
        .task(id: station) {
            await repeating(every: 20) {
                let answer = await model.client.departures(at: station), backup = await model.client.showsBackupTimes
                let lines = await model.client.stoppedLines()
                guard !Task.isCancelled else { return }
                func answers(where include: (TransitLine) -> Bool) -> [String: [Int]?] {
                    answer.filter { id, _ in model.network.pattern(id).map { include($0.line) } ?? false }
                }
                let place = { (id: String) in model.network.pattern(id)?.boardingIndex(station).map { (pattern: id, index: $0) } }
                let working = answers { !lines.contains($0) }
                // A stopped line says nothing about the others here. Where it is the only one, the timetable has to say if it is closed.
                let now = model.state(working.isEmpty ? answer : working, place)
                state = now
                departures = working
                onBackup = backup
                scheduled = model.scheduled(insteadOf: working, now, place)
                stopped = [:]
                for line in lines {
                    let silent = answers { $0 == line }
                    if !silent.isEmpty { stopped[line] = model.scheduled(insteadOf: silent, now, place) }
                }
            }
        }
    }

    private func rows<Live: View>(_ ids: some Collection<String>, _ scheduled: [String: [Date]]?, @ViewBuilder live: @escaping (String) -> Live) -> some View {
        ForEach(model.network.patterns.filter { ids.contains($0.id) }) { pattern in
            SplitRow {
                LineBullet(pattern.line)
                Text("toward \(pattern.terminus)")
            } trailing: {
                if let scheduled { ScheduledTimesView(times: scheduled[pattern.id]) } else { live(pattern.id) }
            }
        }
    }
}

/// Live bus and streetcar arrivals for one stop.
struct StopArrivals: View {
    @Environment(AppModel.self) private var model
    let stop: Stop
    var limit = 8
    @State private var arrivals: [Arrival]?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let arrivals, !arrivals.isEmpty {
                ForEach(arrivals.prefix(limit), id: \.self) { arrival in
                    SplitRow {
                        Text(arrival.route).font(.title3.weight(.bold)).frame(minWidth: 46, alignment: .leading)
                        Text(model.routeNames[arrival.route] ?? "")
                    } trailing: {
                        Text(minutesText(arrival.minutes(from: Date()))).font(.title3.weight(.bold)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            } else if arrivals != nil {
                Text("Nothing predicted right now.").foregroundStyle(.secondary)
            } else if let problem {
                Text("Could not get times. \(problem)").foregroundStyle(.secondary)
            } else {
                HStack { Text("Getting times"); Spacer(); ProgressView() }.foregroundStyle(.secondary)
            }
        }
        .task(id: stop) {
            await repeating(every: 20) {
                do {
                    arrivals = try await model.client.arrivals(at: stop)
                } catch {
                    if !Task.isCancelled { arrivals = nil; problem = error.localizedDescription }
                }
            }
        }
    }
}

/// A sign in the style of the glossy Vitrolite tile on the 1954 station walls.
struct TileSign: View {
    let title: String
    let subtitle: String
    let fill: Color
    let text: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title.weight(.bold)).fixedSize(horizontal: false, vertical: true)
            if !subtitle.isEmpty { Text(subtitle).font(.subheadline.weight(.semibold)) }
        }
        .foregroundStyle(text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .padding(.top, 8) // clear of the sheet's grabber
        .padding(.trailing, 36) // clear of the sheet's close button
        .background {
            ZStack {
                fill
                LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)
                Canvas { context, size in
                    for x in stride(from: 72.0, to: size.width, by: 72) {
                        context.fill(Path(CGRect(x: x, y: 0, width: 1, height: size.height)), with: .color(.black.opacity(0.14)))
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { Color.trim.frame(height: 4) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct AlertCard: View {
    let alert: ServiceAlert

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(alert.heading, systemImage: alert.effect == "Accessibility" ? "figure.roll" : "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.bold)).foregroundStyle(Color.accentColor)
            Text(alert.title).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A searchable list of stations to choose from.
struct StationPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let title: String
    @Binding var station: String
    @State private var search = ""

    private var names: [String] {
        model.network.search(search)
    }

    var body: some View {
        NavigationStack {
            List(names, id: \.self) { name in
                Button {
                    station = name
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(name).foregroundStyle(Color.primary)
                            if let former = TransitNetwork.formerNames[name] { Text("Formerly \(former)").font(.footnote).foregroundStyle(Color.secondary) }
                        }
                        Spacer()
                        ForEach(model.network.lines(at: name)) { LineBullet($0, size: 24) }
                    }
                }
            }
            .overlay { if names.isEmpty { ContentUnavailableView.search(text: search) } }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Station name")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
