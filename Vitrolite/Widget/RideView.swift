import ActivityKit
import SwiftUI
import WidgetKit

/// The Live Activity of a ride-along. The app starts and updates it, and the widget extension draws it.
struct RideAttributes: ActivityAttributes {
    typealias ContentState = RideGlance
    static let link = URL(string: "vitrolite://ride")!
}

extension RideGlance {
    /// iOS redraws at `turns`, without the app.
    func moment(stale: Bool) -> Moment { stale ? later ?? now : now }
}

/// The route number in its own shape and colour, as in the app.
struct RideBadge: View {
    let glance: RideGlance
    var side: CGFloat = 34

    var body: some View {
        let fill = glance.line.map(LinePalette.standard.color) ?? Color(uiColor: glance.isStreetcar ? .streetcar : .bus)
        Text(glance.number)
            .font(.system(size: side * 0.56, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.4)
            .foregroundStyle(glance.line.map(LinePalette.standard.textColor) ?? Color.white)
            .padding(.horizontal, glance.line == nil ? 4 : 0)
            .frame(width: glance.line == nil ? side * 1.35 : side, height: side)
            .background(fill, in: RoundedRectangle(cornerRadius: glance.line != nil || glance.isStreetcar ? side / 2 : side / 6))
            .accessibilityLabel(glance.line != nil ? "Line \(glance.number)" : "\(glance.isStreetcar ? "Streetcar" : "Bus") \(glance.number)")
    }
}

/// "about 8:42", because a countdown in seconds would claim more than the TTC's times can give.
struct RideTime: View {
    let moment: RideGlance.Moment
    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text("about").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(Clock.short(moment.until)).font(.title.weight(.bold)).monospacedDigit()
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct RideLockScreen: View {
    let glance: RideGlance
    let stale: Bool

    var body: some View {
        let moment = glance.moment(stale: stale)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                RideBadge(glance: glance)
                VStack(alignment: .leading, spacing: 2) {
                    Text(moment.title).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    Text(moment.detail).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                RideTime(moment: moment)
            }
            Text(glance.source).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(14)
        // iOS cuts a Live Activity off at 160 points, whatever the text size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}
