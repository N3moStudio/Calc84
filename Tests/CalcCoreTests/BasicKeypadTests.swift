import XCTest
import CalcCore

final class BasicKeypadTests: XCTestCase {
    func testCompactPortrait() {
        let layout = BasicKeypadLayout(available: CGSize(width: 402, height: 780))
        XCTAssertEqual(layout.diameter, 64)
        XCTAssertEqual(layout.gap, 16)
        XCTAssertEqual(layout.width, 304)
        XCTAssertEqual(layout.height, 384)
    }

    func testCompactFitsSafeArea() {
        for width in [320, 375, 390, 402, 430, 768] {
            for height in [480, 550, 700, 900] {
                let layout = BasicKeypadLayout(available: CGSize(width: width, height: height))
                XCTAssertGreaterThanOrEqual(layout.diameter, 44)
                XCTAssertGreaterThan(layout.gap, 0)
                XCTAssertLessThanOrEqual(layout.width, CGFloat(width) - 16)
                XCTAssertLessThanOrEqual(layout.height, CGFloat(height) - 180)
            }
        }
    }
}
