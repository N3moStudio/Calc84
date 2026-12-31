import XCTest

final class ExistingLibraryTests: XCTestCase {
    @MainActor func testHoldEquals() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for _ in 0..<2 {
            app.launch()
            let equals = app.buttons["Equals"]
            XCTAssertTrue(equals.waitForExistence(timeout: 20))
            for key in "963852" { app.buttons[String(key)].tap() }
            equals.press(forDuration: 0.7)
            let count = app.buttons["74 Snaps"]
            XCTAssertTrue(count.waitForExistence(timeout: 25))
            XCTAssertTrue(app.buttons["library.select"].waitForExistence(timeout: 10))
            app.swipeDown()
            XCTAssertTrue(count.isHittable)
            XCTAssertEqual(app.state, .runningForeground)
            app.terminate()
        }
    }
}
