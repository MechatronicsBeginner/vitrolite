import SwiftUI

/// Every station on a line, with the same trains as the map moving down the diagram.
struct ArrivalsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var direction = 0
    @State private var rows: [[Int]?] = []
    @State private var scheduled: [Int: [Date]]?
    @State private var state: SubwayState?
    @State private var loaded: String?
    @ScaledMetric private var rowHeight: CGFloat = 62
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var outline: Color { Color(uiColor: .outline(dark: colorScheme == .dark)) }

    var body: some View {
        @Bindable var model = model
        let patterns = model.network.patterns(on: model.line), pattern = patterns[min(direction, patterns.count - 1)]
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Scrolls sideways only when large text makes the numbers too wide to fit.
                ScrollView(.horizontal) {
                    HStack(spacing: 12) {
                        ForEach(TransitLine.allCases) { line in
                            Button { model.line = line } label: {
                                LineBullet(line, size: 46)
                                    .padding(4)
                                    .overlay { if model.line == line { Circle().stroke(Color.primary, lineWidth: 3) } }
                            }
                            .accessibilityLabel("Line \(line.rawValue), \(line.name)")
                            .accessibilityAddTraits(model.line == line ? .isSelected : [])
                        }
                    }
                    .padding(2)
                }
                .scrollIndicators(.hidden)
                Picker("Direction", selection: $direction) {
                    ForEach(patterns.indices, id: \.self) { i in
                        Text("To " + patterns[i].terminus.replacingOccurrences(of: " Metropolitan Centre", with: "")).tag(i)
                    }
                }
                .pickerStyle(.segmented)
                ForEach(model.alerts.filter { $0.affects(model.line) }.prefix(3)) { AlertCard(alert: $0) }
                if scheduled == nil, let problem = model.problems[.trains] {
                    Label("Train times are not updating. \(problem)", systemImage: "wifi.exclamationmark").font(.subheadline)
                } else if scheduled == nil, model.onBackup {
                    BackupNote()
                }
                if loaded == pattern.id, let state {
                    SubwayNote(state: state)
                    if state.offersNightBuses { Button("Night Buses", systemImage: "moon.stars") { model.showNightBuses() }.buttonStyle(.bordered) }
                }
                if loaded == pattern.id, let scheduled, state?.opening == nil { 
                    ScheduledNote(hasTimes: !scheduled.isEmpty, stopped: model.stoppedLines.contains(pattern.line) ? pattern.line : nil)
                 }
                diagram(pattern)
            }
            .padding(16)
        }
        .navigationTitle(textSize.isAccessibilitySize ? "Line \(model.line.rawValue)" : "Line \(model.line.rawValue) \(model.line.name)")
        .navigationDestination(for: String.self) { station in
            ScrollView { StationDetail(station: station) }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Map", systemImage: "map") { model.showOnMap(.station(station)) } }
        }
        .task(id: pattern.id) {
            await repeating(every: 20) {
                let answer = await model.client.board(pattern)
                guard !Task.isCancelled else { return }
                rows = answer
                loaded = pattern.id
                // The last stop has no departures, so its missing answer means nothing.
                let boarding = Dictionary(uniqueKeysWithValues: answer.indices.dropLast().map { ($0, answer[$0]) })
                let now = model.state(boarding) { (pattern: pattern.id, index: $0) }
                state = now
                scheduled = model.scheduled(insteadOf: boarding, now) { (pattern: pattern.id, index: $0) }
            }
        }
    }

    private func diagram(_ pattern: Pattern) -> some View {
        let ready = loaded == pattern.id
        return ZStack(alignment: .topLeading) {
            model.palette.color(pattern.line)
                .frame(width: 10, height: rowHeight * CGFloat(pattern.stations.count - 1))
                .overlay { if colorScheme == .dark { Rectangle().stroke(outline, lineWidth: 1) } }
                .offset(x: 7, y: rowHeight / 2)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(pattern.stations.indices, id: \.self) { i in
                    NavigationLink(value: pattern.stations[i]) {
                        HStack(spacing: 14) {
                            Circle().fill(.white).stroke(Color.trim, lineWidth: 3).frame(width: 15, height: 15).frame(width: 24)
                            if textSize.isAccessibilitySize {
                                // Rows have one fixed height, because the trains beside them are drawn to scale.
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pattern.stations[i]).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
                                    times(i, pattern, ready)
                                }
                                Spacer(minLength: 0)
                            } else {
                                Text(pattern.stations[i]).font(.body.weight(.semibold)).multilineTextAlignment(.leading).lineLimit(2).minimumScaleFactor(0.8)
                                Spacer(minLength: 8)
                                times(i, pattern, ready)
                            }
                        }
                        .frame(height: rowHeight)
                        .overlay(alignment: .bottom) { VStack { Divider() }.padding(.leading, 38) } // the stack keeps it horizontal
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                ZStack(alignment: .topLeading) {
                    ForEach(model.trains(on: pattern)) { train in
                        let y = height(train.position(at: clock.date), pattern)
                        RoundedRectangle(cornerRadius: 5)
                            .fill(model.palette.color(pattern.line))
                            .stroke(outline, lineWidth: 2.5)
                            .frame(width: 18, height: 26)
                            .offset(x: 3, y: y - 13)
                            .animation(reduceMotion ? nil : .linear(duration: 1), value: y)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder private func times(_ i: Int, _ pattern: Pattern, _ ready: Bool) -> some View {
        if i == pattern.stations.count - 1 {
            Text("End of line").font(.footnote).foregroundStyle(.secondary)
        } else if ready, let scheduled {
            ScheduledTimesView(times: scheduled[i])
        } else if ready, rows.indices.contains(i) {
            TimesView(minutes: rows[i])
        } else {
            ProgressView()
        }
    }

    /// Converts a train's position in minutes to a height on the diagram.
    private func height(_ position: Double, _ pattern: Pattern) -> CGFloat {
        let t = pattern.minutes, next = min(max(1, t.firstIndex { $0 >= position } ?? t.count - 1), t.count - 1)
        let f = min(1, max(0, (position - t[next - 1]) / (t[next] - t[next - 1])))
        return rowHeight * (CGFloat(next - 1) + CGFloat(f) + 0.5)
    }
}
