import UIKit
import XCTest
@testable import Calc84

@MainActor
final class CalculatorCopyTests: XCTestCase {
    func testLocalCopySeparatesEquationExpressionAndAnswer() throws {
        let name = UIPasteboard.Name(rawValue: "studio.n3mo.calc84.tests." + UUID().uuidString)
        let board = try XCTUnwrap(UIPasteboard(name: name, create: true))
        defer { UIPasteboard.remove(withName: name) }
        let record = CalculationRecord(expression: "9×4", result: "36", degrees: true, scientific: false)
        record.copy(.equation, to: board)
        XCTAssertEqual(board.string, "9×4 = 36")
        record.copy(.answer, to: board)
        XCTAssertEqual(board.string, "36")
        record.copy(.expression, to: board)
        XCTAssertEqual(board.string, "9×4")
        XCTAssertEqual(board.numberOfItems, 1)
    }
}

@MainActor
final class NativeSelectionAccessibilityTests: XCTestCase {
    func testSimulatorReduceMotionIsEnabled() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CALC84_MOTION_QA"] == "1",
                          "Runs in the dedicated Reduce Motion configuration.")
        // A preference write alone does not prove UIKit has applied it.
        print(UIAccessibility.isReduceTransparencyEnabled ? "QA_OPAQUE_ACTIVE" : "QA_OPAQUE_INACTIVE")
        XCTAssertTrue(UIAccessibility.isReduceTransparencyEnabled,
                      "UIKit must confirm the opaque fallback before approving these captures.")
        XCTAssertTrue(UIAccessibility.isReduceMotionEnabled,
                      "Enable Reduce Motion on the simulator before running the native tab journey.")
    }
}
