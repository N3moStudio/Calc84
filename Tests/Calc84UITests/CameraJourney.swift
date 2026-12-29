import XCTest

extension Calc84UITests {
    /// Verify both public calculator toolbars. This empty simulator has
    /// neither a camera nor a configured destination. Never request access.
    func testCalculatorCameraTwoPairsAndDoneReturnsToTheSameMode() {
        launchBasicPortrait()
        for mode in ["Basic", "Scientific"] {
            if mode == "Scientific" { tap("Calculator mode"); tap("Scientific Calculator") }
            let keys = ["History", "Settings", "Calculator mode", "Camera"].map { app.buttons[$0].firstMatch }
            for key in keys {
                waitForInteractive(key)
                XCTAssertGreaterThanOrEqual(key.frame.width, 43.9)
                XCTAssertGreaterThanOrEqual(key.frame.height, 43.9)
            }
            for (left, right) in zip(keys, keys.dropFirst()) {
                XCTAssertLessThan(left.frame.maxX, right.frame.minX)
                XCTAssertEqual(left.frame.midY, right.frame.midY, accuracy: 1)
            }
            let gap = keys[2].frame.minX - keys[1].frame.maxX
            XCTAssertGreaterThan(gap, keys[1].frame.minX - keys[0].frame.maxX)
            XCTAssertGreaterThan(gap, keys[3].frame.minX - keys[2].frame.maxX)
            tap("Camera")
            let done = app.buttons["Done"].firstMatch
            waitForInteractive(done)
            XCTAssertFalse(app.buttons["Add to Library"].exists)
            XCTAssertFalse(app.buttons["View Library"].exists)
            XCTAssertFalse(app.buttons["Library"].exists)
            XCTAssertFalse(app.buttons["Take photo"].exists && app.buttons["Take photo"].isEnabled)
            done.tap()
            waitForInteractive(keys[3])
            XCTAssertEqual(keys[2].value as? String, mode)
            XCTAssertTrue(app.buttons["Equals"].isHittable)
        }
    }
}
