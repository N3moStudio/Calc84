import SwiftUI
#if CALC84_WIDGET_VIEWS_TEST
@testable import Calc84
#endif

struct ActivityMark: View {
    let state: CalculatorAttributes.ContentState
    var bundle: Bundle = .main
    var body: some View {
        Image(state.mark, bundle: bundle).renderingMode(.original).resizable().scaledToFit()
            .accessibilityHidden(true)
    }
}

struct ActivityLine: View {
    let state: CalculatorAttributes.ContentState
    var bundle: Bundle = .main
    var body: some View {
        HStack(spacing: 10) {
            ActivityMark(state: state, bundle: bundle).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text("Calc84").font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0.83, green: 0.81, blue: 0.95))
                if let math = state.calculation {
                    (Text(verbatim: math.equation + " = ") + Text(verbatim: math.answer).bold())
                        .font(.title3).minimumScaleFactor(0.7)
                } else {
                    Text(verbatim: CalculatorAttributes.ContentState.emptyLine).font(.subheadline.weight(.medium))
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

struct CompactActivityResult: View {
    let state: CalculatorAttributes.ContentState

    var body: some View {
        if let answer = state.compact {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: answer).font(.subheadline.weight(.semibold)).fixedSize()
                Color.clear.frame(width: 0)
            }
        }
    }
}
