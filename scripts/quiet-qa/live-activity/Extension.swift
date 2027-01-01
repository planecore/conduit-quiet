import ActivityKit
import SwiftUI
import WidgetKit

@main
struct QuietLiveBundle: WidgetBundle {
    var body: some Widget { QuietLiveWidget() }
}

struct QuietLiveWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: QuietLiveAttributes.self) { context in
            Text(timerInterval: .now...context.state.end, countsDown: true).padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { Text(timerInterval: .now...context.state.end, countsDown: true) }
            } compactLeading: {
                Image(systemName: "timer")
            } compactTrailing: {
                Text(timerInterval: .now...context.state.end, countsDown: true).frame(width: 44).monospacedDigit()
            } minimal: {
                Image(systemName: "timer")
            }
        }
    }
}
