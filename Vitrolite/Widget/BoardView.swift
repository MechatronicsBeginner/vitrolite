import SwiftUI
import WidgetKit

/// The widget's sizes. Its own type, so that the app can draw them too for the automatic build's pictures.
enum BoardSize: Hashable { case small, medium, lockScreen, inline }

/// One station's next trains, as clock times, because a countdown would go stale between refreshes.
struct BoardView: View {
    let board: StationBoard
    let size: BoardSize
    var palette = LinePalette.standard
    /// False where iOS paints everything in one colour, as on the Lock Screen and in tinted Home Screens.
    var inColour = true

    private var isLoading: Bool { board.note == .loading }
    private var single: StationBoard.Row? { board.rows.count == 1 ? board.rows[0] : nil }

    var body: some View {
        switch size {
        case .inline: Text(inlineText)
        case .lockScreen: lockScreen
        case .small, .medium: homeScreen
        }
    }

    // MARK: Home Screen

    private var homeScreen: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(board.choice.station).font(.headline).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if board.rows.isEmpty {
                Text("Open Vitrolite for new times.").font(.subheadline)
            } else if let single {
                large(single)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(board.rows) { row in
                        if size == .small, board.rows.count == 2 { stacked(row) } else { line(row) }
                    }
                }
            }
            Spacer(minLength: 4)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // A widget cannot grow, so text larger than this would only push rows or times out of it.
        .dynamicTypeSize(...(board.rows.count > 1 ? DynamicTypeSize.xLarge : .xxxLarge))
    }

    /// One direction: the next time as large as it can be.
    private func large(_ row: StationBoard.Row) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                bullet(row, 20)
                Text("toward \(row.terminus)").font(.caption).foregroundStyle(.secondary).lineLimit(size == .small ? 2 : 1)
            }
            times(row, first: .largeTitle, rest: .subheadline, count: 3, stacked: size == .small)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(row))
    }

    private func stacked(_ row: StationBoard.Row) -> some View {
        HStack(spacing: 8) {
            bullet(row, 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(row.terminus).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                times(row, first: .headline, rest: .caption, count: 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(row))
    }

    private func line(_ row: StationBoard.Row) -> some View {
        HStack(spacing: 6) {
            bullet(row, size == .small ? 16 : 18)
            Text(size == .small ? row.terminus : "toward \(row.terminus)").font(size == .small ? .caption2 : .caption).lineLimit(1)
            Spacer(minLength: 4)
            times(row, first: .subheadline, rest: .caption, count: size == .small ? 1 : 3).fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(row))
    }

    private var footer: some View {
        HStack(spacing: 3) {
            if let icon { Image(systemName: icon) }
            Text(footerText).lineLimit(1).minimumScaleFactor(0.9)
        }
        .font(.caption2).foregroundStyle(.secondary).redacted(reason: isLoading ? .placeholder : [])
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(footerText)
    }

    // MARK: Lock Screen

    private var lockScreen: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(lockTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.7).widgetAccentable()
            if board.rows.isEmpty {
                Text("Open Vitrolite for new times.").font(.caption)
            } else if let single {
                times(single, first: .headline, rest: .subheadline, count: 3)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(single))
            } else {
                ForEach(Array(board.rows.prefix(2))) { row in
                    HStack(spacing: 4) {
                        Text("\(row.line.rawValue) \(row.terminus)").font(.caption).lineLimit(1)
                        Spacer(minLength: 2)
                        times(row, first: .caption, rest: .caption, count: 2).fixedSize()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(row))
                }
            }
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    /// Only two directions fit, so the title says when there are more.
    private var lockTitle: String {
        if let single { return "\(board.choice.station): \(single.line.rawValue) to \(single.terminus)" }
        return board.choice.station + (board.rows.count > 2 ? ", 2 of \(board.rows.count) directions" : "")
    }

    /// The single line above the clock. iOS cuts it off at the end, so the times come first.
    private var inlineText: String {
        guard let row = board.rows.first else { return "\(board.choice.station): open for times" }
        let to = "\(row.line.rawValue) \(row.terminus)"
        guard let times = row.times, !times.isEmpty else { return "\(to): \(emptyText(row))" }
        return times.prefix(2).map(Clock.short).joined(separator: ", ") + (row.scheduled ? " scheduled, " : " ") + to
    }

    // MARK: Parts

    @ViewBuilder private func times(_ row: StationBoard.Row, first: Font, rest: Font, count: Int, stacked: Bool = false) -> some View {
        if isLoading {
            Text("00:00").font(first).redacted(reason: .placeholder)
        } else if let times = row.times, let next = times.first {
            let others = times.dropFirst().prefix(count - 1).map(Clock.short)
            let one = HStack(spacing: 3) {
                if row.scheduled, isMixed { Image(systemName: "calendar").font(.caption2).foregroundStyle(.secondary) }
                Text(Clock.short(next)).font(first.weight(.bold)).monospacedDigit().lineLimit(1)
            }
            if stacked {
                VStack(alignment: .leading, spacing: 0) {
                    one
                    if !others.isEmpty { later(others, "then ", rest) }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    one.fixedSize()
                    if !others.isEmpty { later(others, "", rest) }
                }
            }
        } else {
            Text(emptyText(row)).font(rest).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// As many later times as fit whole. "11:4…" would be worse than nothing.
    private func later(_ times: [String], _ start: String, _ font: Font) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(start + times.joined(separator: ", "))
            Text(start + times[0])
            Text("")
        }
        .font(font).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
    }

    /// The number is always there. In one colour a filled circle would hide it, so it gets a ring instead.
    private func bullet(_ row: StationBoard.Row, _ side: CGFloat) -> some View {
        Text(row.line.rawValue)
            .font(.system(size: side * 0.62, weight: .heavy))
            .foregroundStyle(inColour ? palette.textColor(row.line) : Color.primary)
            .frame(width: side, height: side)
            .background { if inColour { Circle().fill(palette.color(row.line)) } else { Circle().stroke(Color.primary, lineWidth: 1.5) } }
            .widgetAccentable()
    }

    private var isMixed: Bool { if case .live(_, mixed: true) = board.note { true } else { false } }

    private func emptyText(_ row: StationBoard.Row) -> String { row.times != nil ? "None due" : row.scheduled ? "No live times" : "No answer" }

    private var icon: String? {
        switch board.note {
        case .live(_, let mixed): mixed ? "calendar" : nil
        case .scheduled: "calendar"
        case .closed: "moon.stars"
        case .noAnswer, .expired: "exclamationmark.triangle"
        case .loading: nil
        }
    }

    private var footerText: String {
        let time = Clock.text(board.updated), wide = size == .medium
        return switch board.note {
        case .live(_, mixed: true): wide ? "means scheduled, not live. Updated \(time)" : "scheduled. Updated \(time)"
        case .live(gaps: true, _): wide ? "Updated \(time). Backup feed, trains may be missing" : "\(time), may miss trains"
        case .live: "Updated \(time)"
        case .scheduled: wide ? "Scheduled, not live. Last checked \(time)" : "Scheduled, not live"
        case .closed: wide ? "Subway closed. Scheduled first trains" : "Closed. First trains"
        case .noAnswer: wide ? "The TTC is not answering. Tried \(time)" : "No answer, \(time)"
        case .expired: "Last updated \(time)"
        case .loading: "Updated \(time)"
        }
    }

    private func spoken(_ row: StationBoard.Row) -> String {
        let times = (row.times ?? []).map(Clock.text).joined(separator: ", ")
        return "Line \(row.line.rawValue) toward \(row.terminus), " + (isLoading ? "loading" : times.isEmpty ? emptyText(row) : (row.scheduled ? "scheduled, not live, " : "") + times)
    }
}
