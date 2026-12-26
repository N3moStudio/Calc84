import XCTest
import CalcCore

final class BasicKeypadTests: XCTestCase {
    func testPortraitUsesPhoneWidth() {
        let layout = BasicKeypadLayout(available: CGSize(width: 440, height: 860))
        XCTAssertEqual(layout.keyWidth, 96)
        XCTAssertEqual(layout.keyHeight, 90)
        XCTAssertEqual(layout.gap, 8)
        XCTAssertEqual(layout.width, 408)
        XCTAssertEqual(layout.height, 482)
        XCTAssertEqual(layout.bottomInset, 28)
        XCTAssertEqual(layout.resultSize, 72)
        XCTAssertEqual(860 - layout.height - layout.bottomInset, 350)
        let smaller = BasicKeypadLayout(available: CGSize(width: 402, height: 780))
        XCTAssertEqual(smaller.width, 370)
        XCTAssertEqual(smaller.keyWidth, 86.5)
        XCTAssertEqual(smaller.keyHeight, 81)
    }

    func testFitsSafeAreaAndPreservesNearRoundKeys() {
        for width in [320, 375, 390, 402, 430, 440, 768] {
            for height in [480, 550, 700, 860, 900] {
                let layout = BasicKeypadLayout(available: CGSize(width: width, height: height))
                XCTAssertGreaterThanOrEqual(min(layout.keyWidth, layout.keyHeight), 44)
                XCTAssertGreaterThanOrEqual(layout.gap, 6)
                XCTAssertLessThanOrEqual(layout.keyWidth / layout.keyHeight, 1.08)
                XCTAssertLessThanOrEqual(layout.width, CGFloat(width) - 32)
                XCTAssertLessThanOrEqual(layout.height + layout.bottomInset, CGFloat(height) - 180)
            }
        }
    }
}
