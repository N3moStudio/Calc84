import XCTest
import UIKit
import SwiftUI
@testable import Calc84

/// Native simulator renders of the production views. No wallpaper, imitation
/// Dynamic Island or Lock Screen. The system's presentation needs a phone.
@MainActor
final class WidgetComponentTests: XCTestCase {
    func testEveryMarkWithEmptyCompletedAndLongAnswers() throws {
        typealias State = CalculatorAttributes.ContentState
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("CalculatorActivity.appex")))
        let short = State.Calculation(equation: "128 + 36", answer: "164")
        let long = State.Calculation(equation: "1 ÷ 3", answer: "0.333333333333")
        let states: [(String, State.Calculation?)] = [("empty", nil), ("answer", short), ("long", long)]
        let names = ["division", "folded", "keys", "equals", "bars", "split", "classic"]
        XCTAssertEqual(names.count, HomeIcon.allCases.count)
        for (name, icon) in zip(names, HomeIcon.allCases) {
            XCTAssertNotNil(UIImage(named: icon.rawValue, in: widget, compatibleWith: nil))
            for (kind, math) in states {
                let state = State(mark: icon.rawValue, calculation: math)
                XCTAssertEqual(state.compact, kind == "answer" ? "164" : nil)
                // Exercise the same full line and the individual compact/minimal
                // components at their actual point sizes on a black test surface.
                let content = VStack(spacing: 0) {
                    ActivityLine(state: state, bundle: widget).padding(.vertical, 16)
                    ActivityLine(state: state, bundle: widget).frame(width: 332).padding(.bottom, 6)
                    HStack(spacing: 8) {
                        ActivityMark(state: state, bundle: widget).frame(width: 17, height: 17)
                        CompactActivityResult(state: state)
                        Spacer()
                        ActivityMark(state: state, bundle: widget).frame(width: 17, height: 17)
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }.frame(width: 396).foregroundStyle(.white).background(Color.black)
                    .environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, .large)
                let renderer = ImageRenderer(content: content)
                renderer.scale = UIScreen.main.scale
                let image = try XCTUnwrap(renderer.uiImage)
                let pixels = try XCTUnwrap(image.cgImage)
                XCTAssertEqual(pixels.width, Int(396 * renderer.scale))
                XCTAssertGreaterThan(pixels.height, Int(120 * renderer.scale))
                let attachment = XCTAttachment(image: image, quality: .original)
                attachment.name = "review-activity-" + name + "-" + kind
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }
}
