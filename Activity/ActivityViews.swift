import SwiftUI
import UIKit
#if CALC84_WIDGET_VIEWS_TEST
@testable import Calc84
#endif

struct ActivityMark: View {
    let state: CalculatorAttributes.ContentState
    var bundle: Bundle = .main
    // These are standalone transparent PNGs in the extension, separate
    // from the application's Home Screen asset catalog. Decode the chosen
    // file before SwiftUI archives the view for the system renderer.
    private var artwork: UIImage? {
        let file = bundle.url(forResource: state.mark, withExtension: "png")
            ?? bundle.url(forResource: "Division", withExtension: "png")
        return file.flatMap { UIImage(contentsOfFile: $0.path) }
    }

    var body: some View {
        if let artwork {
            Image(uiImage: artwork).renderingMode(.original).resizable().scaledToFit()
                .accessibilityHidden(true)
        }
    }
}

struct ActivityLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let state: CalculatorAttributes.ContentState
    var bundle: Bundle = .main
    var lockScreen = false
    private var regularCard: Bool { lockScreen && !typeSize.isAccessibilitySize }
    var body: some View {
        HStack(spacing: regularCard ? 14 : 10) {
            ActivityMark(state: state, bundle: bundle).frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text("Calc84").font((regularCard ? Font.subheadline : .caption).weight(.semibold))
                    .foregroundStyle(Color(red: 208 / 255, green: 205 / 255, blue: 238 / 255))
                if let math = state.calculation {
                    (Text(verbatim: math.equation + " = ") + Text(verbatim: math.answer).bold())
                        .font((regularCard ? Font.title2 : .title3).weight(.medium)).minimumScaleFactor(0.7)
                } else {
                    Text(verbatim: CalculatorAttributes.ContentState.emptyLine)
                        .font((regularCard ? Font.callout : .subheadline).weight(.semibold))
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.75)
                }
            }
            // A flexible vertical proposal can otherwise shrink a short
            // equation to the minimum size despite ample horizontal space.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption.bold()).fixedSize()
                .foregroundStyle(Color(white: 0.75)).accessibilityHidden(true)
        }
        .fontDesign(.rounded).foregroundStyle(.white).padding(.horizontal, regularCard ? 20 : 14)
        .frame(maxWidth: .infinity, minHeight: regularCard ? 60 : nil, alignment: .leading)
        .background(Color.black)
    }
}

struct CompactActivityResult: View {
    let state: CalculatorAttributes.ContentState

    var body: some View {
        if let answer = state.compact {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: answer).font(.subheadline.weight(.semibold)).fontDesign(.rounded)
                    .foregroundStyle(Color(red: 228 / 255, green: 220 / 255, blue: 1)).fixedSize()
                Color.clear.frame(width: 0)
            }
        }
    }
}
