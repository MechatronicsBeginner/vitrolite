import ActivityKit
import SwiftUI
import WidgetKit

/// The trip under way, on the Lock Screen and in the Dynamic Island.
struct RideLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RideAttributes.self) { context in
            RideLockScreen(glance: context.state, stale: context.isStale)
                .widgetURL(RideAttributes.link)
        } dynamicIsland: { context in
            let moment = context.state.moment(stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { RideBadge(glance: context.state).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { RideTime(moment: moment).padding(.trailing, 4) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(moment.title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        Text(moment.detail).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.8)
                        Text(context.state.source).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                RideBadge(glance: context.state, side: 24)
            } compactTrailing: {
                Text(Clock.short(moment.until)).font(.headline).monospacedDigit().accessibilityLabel("\(moment.title), about \(Clock.text(moment.until))")
            } minimal: {
                RideBadge(glance: context.state, side: 22)
            }
            .widgetURL(RideAttributes.link)
        }
    }
}
