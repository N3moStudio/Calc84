import XCTest

extension Calc84UITests {
    /// Use a fresh simulator and the real picker. First permission is requested
    /// after the queue commit, but before the app reads the selected bytes.
    func testPhotosImportSurvivesTerminationAtAccessPrompt() throws {
        openDisposableLibrary()
        openPhotosFromLibrary()
        try selectSeededPhoto()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let access = system.buttons["Allow Full Access"].firstMatch
        guard access.waitForExistence(timeout: 30) else {
            return XCTFail("Expected the fresh simulator's Photos permission prompt")
        }
        // Terminate with the prompt unanswered. The old picker and its access
        // token cannot be relied upon after reopening the app.
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))
        XCTAssertTrue(access.waitForNonExistence(timeout: 15))
        let retry = app.buttons["Retry 1 Unimported Items"].firstMatch
        let photos = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
        func unlock() {
            waitForInteractive(app.buttons["Equals"].firstMatch)
            XCTAssertFalse(retry.exists)
            XCTAssertFalse(app.buttons["Add to Library"].exists)
            XCTAssertEqual(photos.count, 0)
            enter("963852")
            holdEquals()
            waitForInteractive(app.buttons["Add to Library"].firstMatch)
        }
        app.launch()
        unlock()
        waitForInteractive(retry)
        XCTAssertEqual(photos.count, 0)
        XCTAssertGreaterThanOrEqual(retry.frame.height, 43.9)
        try captureCalculator("photos-interrupted")

        // A second interruption must not clear pending work or unlock the app.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(observeUI { app.state == .runningBackground || app.state == .runningBackgroundSuspended })
        app.activate()
        unlock()
        waitForInteractive(retry)
        retry.tap()
        try selectSeededPhoto()
        let imported = app.staticTexts["1 Snap Imported"].firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout: 45))
        XCTAssertFalse(app.buttons["Delete 1 Original"].exists)
        XCTAssertFalse(app.buttons["import.deleteOriginals"].exists)
        let done = app.buttons["Done"].firstMatch
        waitForInteractive(done)
        done.tap()
        XCTAssertTrue(imported.waitForNonExistence(timeout: 12))
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(photos.count, 1)
        XCTAssertFalse(retry.exists)
        app.terminate()
        app.launch()
        unlock()
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(photos.count, 1)
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(imported.exists)
        try captureCalculator("photos-after-retry")
    }
}
