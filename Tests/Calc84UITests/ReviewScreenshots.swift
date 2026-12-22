import XCTest

extension Calc84UITests {
    func testReviewScreenshots() throws {
        app.launchArguments += ["-arithen.theme.v1","glacier"]
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 20))
        enter("128"); tap("Add"); tap("3"); tap("6"); tap("Equals")
        try recordReview("review-calculator")
        #if !CALC84_BASELINE
        // Scientific comparison begins
        tap("Calculator mode"); tap("Scientific Calculator")
        XCTAssertTrue(app.buttons["sin"].waitForExistence(timeout: 8))
        try recordReview("review-scientific")
        XCUIDevice.shared.orientation = .landscapeLeft
        let untilWide = Date().addingTimeInterval(15)
        while app.frame.width <= app.frame.height && Date() < untilWide { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        XCTAssertTrue(app.buttons["Equals"].isHittable)
        try recordReview("review-scientific-wide")
        XCUIDevice.shared.orientation = .portrait
        let untilTall = Date().addingTimeInterval(15)
        while app.frame.width >= app.frame.height && Date() < untilTall { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertLessThan(app.frame.width, app.frame.height)
        tap("Calculator mode"); tap("Basic Calculator")
        XCTAssertTrue(app.buttons["sin"].waitForNonExistence(timeout: 8))
        // Scientific comparison ends
        #endif
        enter("1234567890123"); try recordReview("review-long")
        enter("1"); tap("Divide"); tap("0"); tap("Equals")
        try recordReview("review-error")
        app.terminate()
        openDisposableLibrary()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 25))
        try recordReview("review-empty")
        tap("Settings")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Backups")).firstMatch.waitForExistence(timeout: 12))
        try recordReview("review-settings")
        #if CALC84_BASELINE
        let card = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Make it yours")).firstMatch
        #else
        let card = app.buttons["settings.appearance"].firstMatch
        #endif
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        if card.isHittable {
            card.tap()
            XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
            try recordReview("review-appearance")
            back()
        }
        tap("Backups")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Create Backup")).firstMatch.waitForExistence(timeout: 10))
        try recordReview("review-backup")
        tap("Import Backup")
        XCTAssertTrue(app.buttons["Import"].waitForExistence(timeout: 10))
        try recordReview("review-restore")
        tap("Close")
        tap("Check a Backup")
        XCTAssertTrue(app.buttons["Choose Backup File"].waitForExistence(timeout: 10))
        try recordReview("review-verify")
        back(); back(); tap("Done")
        tap("Add to Library"); tap("Import from Files")
        XCTAssertTrue(app.buttons["Import"].waitForExistence(timeout: 10))
        try recordReview("review-import")
        tap("Close")
        try importSeededPhoto()
        tap("Keep Originals")
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 15))
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, ")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        try recordReview("review-library")
        photo.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 10))
        try recordReview("review-selection")
        tap("Cancel")
        #if !CALC84_BASELINE
        let snooze = app.buttons["backup.reminder.snooze"]
        let reminder = app.buttons["backup.reminder.open"]
        XCTAssertTrue(snooze.waitForExistence(timeout: 8))
        XCTAssertTrue(reminder.isHittable)
        XCTAssertGreaterThanOrEqual(snooze.frame.height, 43.9)
        snooze.tap()
        XCTAssertTrue(snooze.waitForNonExistence(timeout: 5))
        XCTAssertFalse(reminder.exists)
        XCTAssertTrue(app.buttons["1 Snap"].exists)
        #endif
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        XCTAssertTrue(app.buttons["Snap Options"].waitForExistence(timeout: 10))
        try recordReview("review-viewer")
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.63))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -110)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 10))
        try recordReview("review-details")
        let editor = app.buttons["media.editMetadata"].firstMatch
        reveal(editor)
        editor.tap()
        XCTAssertTrue(app.navigationBars["Date & Location"].waitForExistence(timeout: 10))
        try recordReview("review-metadata")
    }

    private func recordReview(_ name: String) throws {
        guard app.state == .runningForeground,
              !app.alerts.firstMatch.exists, !app.keyboards.firstMatch.exists,
              !XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists,
              !app.staticTexts["setup.newRecoveryKey"].exists,
              !app.secureTextFields["New calculator code"].exists,
              !app.secureTextFields["Confirm calculator code"].exists else {
            throw ReviewCaptureError.unexpectedState
        }
        capture(name)
    }
    private enum ReviewCaptureError: Error { case unexpectedState }
}
