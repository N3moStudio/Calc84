import ActivityKit
import SwiftUI
import WidgetKit

private typealias State = CalculatorAttributes.ContentState

private struct Mark: View {
    let state: State
    var body: some View {
        Image(state.mark).renderingMode(.original).resizable().scaledToFit()
            .accessibilityHidden(true)
    }
}

private struct CalculationLine: View {
    let state: State
    var body: some View {
        HStack(spacing: 10) {
            Mark(state: state).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text("Calc84").font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.83, green: 0.81, blue: 0.95))
                if let math = state.calculation {
                    (Text(verbatim: math.equation + " = ") + Text(verbatim: math.answer).bold())
                        .font(.title3).minimumScaleFactor(0.7)
                } else {
                    Text(verbatim: State.emptyLine).font(.subheadline.weight(.medium))
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 2)
            Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
        }
        .fontDesign(.rounded).foregroundStyle(.white).padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading).background(Color.black)
    }
}

@main
struct CalculatorWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CalculatorAttributes.self) { context in
            CalculationLine(state: context.state).padding(.vertical, 16)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    CalculationLine(state: context.state).padding(.bottom, 6)
                }
            } compactLeading: {
                Mark(state: context.state).frame(width: 17, height: 17)
            } compactTrailing: {
                if let answer = context.state.compact {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: answer).font(.subheadline.weight(.semibold)).fixedSize()
                        Color.clear.frame(width: 0)
                    }
                }
            } minimal: {
                Mark(state: context.state).frame(width: 17, height: 17)
            }
        }
    }
}
