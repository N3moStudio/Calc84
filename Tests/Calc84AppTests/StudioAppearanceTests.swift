import XCTest
import SwiftUI
import CalcCore
@testable import Calc84

final class StudioAppearanceTests: XCTestCase {
    func testStudioTextSpacingAndAccessibilityMatrix() {
        let ordinary: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        let accessible: [DynamicTypeSize] = [.accessibility1, .accessibility2, .accessibility3,
                                             .accessibility4, .accessibility5]
        let choices = StudioSize.allCases
        XCTAssertEqual(choices.map(\.rawValue), Array(-2...4))
        XCTAssertEqual(choices.map(\.title), ["Ultra compact", "Extra compact", "Compact", "Small",
                                             "Standard", "Large", "Largest"])
        let spacing: [CGFloat] = [0, 2, 4, 2, 0, 0, 0]
        let padding: [CGFloat] = [12, 13, 14, 16, 16, 16, 16]
        for (i, scale) in choices.enumerated() {
            XCTAssertEqual(StudioSize.read(scale.rawValue), scale)
            XCTAssertEqual(scale.adjusted(by: 1), i == 6 ? nil : choices[i + 1])
            XCTAssertEqual(scale.adjusted(by: -1), i == 0 ? nil : choices[i - 1])
            XCTAssertNil(scale.adjusted(by: 0))
            XCTAssertNil(scale.adjusted(by: 2))
            for (index, size) in ordinary.enumerated() {
                let expected = max(0, min(6, index + i - 5))
                XCTAssertEqual(scale.relative(to: size), ordinary[expected])
            }
            for size in accessible { XCTAssertEqual(scale.relative(to: size), size) }
            XCTAssertEqual(scale.extraTextSpacing, spacing[i])
            XCTAssertEqual(scale.metric(regular: 16, compact: 14, accessibility: false), padding[i])
            XCTAssertEqual(scale.metric(regular: 16, compact: 14, accessibility: true), 16)
        }
        XCTAssertEqual(StudioSize.read(99), .ultraCompact)
        XCTAssertEqual(StudioSize.read(-99), .ultraCompact)
    }

    func testStudioSearchRequiresAllTerms() {
        XCTAssertTrue(StudioQuery(" \n ").isEmpty)
        XCTAssertTrue(StudioQuery("").matches("All settings"))
        XCTAssertTrue(StudioQuery("  TeXt  size ").matches("Interface size and text"))
        XCTAssertTrue(StudioQuery("key replace").matches("Replace recovery key"))
        XCTAssertFalse(StudioQuery("text animals").matches("Interface size and text"))
    }
}
