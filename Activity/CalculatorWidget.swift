import ActivityKit
import SwiftUI
import WidgetKit

@main
struct Calc84Widgets: WidgetBundle {
    var body: some Widget {
        CalculatorWidget()
        CameraWidget()
        if #available(iOSApplicationExtension 18.0, *) {
            CameraControl()
        }
    }
}

struct CalculatorWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CalculatorAttributes.self) { context in
            ActivityLine(state: context.state, lockScreen: true).padding(.vertical, 16)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    ActivityLine(state: context.state).padding(.bottom, 6)
                }
            } compactLeading: {
                ActivityMark(state: context.state).frame(width: 17, height: 17)
            } compactTrailing: {
                CompactActivityResult(state: context.state)
            } minimal: {
                ActivityMark(state: context.state).frame(width: 17, height: 17)
            }
        }
    }
}
