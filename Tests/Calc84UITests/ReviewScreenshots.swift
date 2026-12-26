import XCTest

extension Calc84UITests {
    #if !CALC84_BASELINE
    func testCompactPalettesAndSizing() throws {
        let themes = ["bloom", "glacier", "alpine", "afterhours", "ion", "ember", "porcelain", "blueprint", "sand", "petal"]
        var reference: [CGRect]?
        for (index, theme) in themes.enumerated() {
            app.launchArguments = ["-arithen.theme.v1", theme, "-personal.studio.interfaceSize.v1", String(index % 7 - 2)]
            app.launch()
            XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
            enter("128"); tap("Add"); tap("3"); tap("6"); tap("Equals")
            let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
            XCTAssertEqual(display.value as? String, "164")
            let frames = ["Delete last character", "Divide", "5", "1", "0", "Equals"].map { app.buttons[$0].firstMatch.frame }
            XCTAssertTrue(frames.allSatisfy { $0.width >= 44 && $0.height >= 44 })
            XCTAssertEqual(display.frame.maxX, frames[5].maxX, accuracy: 2)
            if let reference { XCTAssertEqual(reference, frames) }
            else { reference = frames }
            try recordReview("review-palette-" + theme)
            app.terminate()
        }
    }
    #endif

    func testReviewScreenshots() throws {
        #if CALC84_REVIEW_B || CALC84_BASELINE
        app.launchArguments += ["-arithen.theme.v1", "glacier"]
        #else
        // The old opt-out must not override the user's current theme.
        app.launchArguments += ["-arithen.theme.v1", "bloom", "-calculator.useThemeColors", "NO"]
        #endif
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 20))
        enter("128"); tap("Add"); tap("3"); tap("6"); tap("Equals")
        try recordReview("review-calculator")
        #if !CALC84_BASELINE
        // Scientific comparison begins
        tap("Calculator mode"); tap("Scientific Calculator")
        XCTAssertTrue(app.buttons["sin"].waitForExistence(timeout: 8))
        try recordReview("review-scientific")
        rotateCalculator(wide: true)
        recordWideCalculator()
        rotateCalculator(wide: false)
        tap("Calculator mode"); tap("Basic Calculator")
        XCTAssertTrue(app.buttons["sin"].waitForNonExistence(timeout: 8))
        // Scientific comparison ends
        #endif
        enter("1234567890123"); try recordReview("review-long")
        enter("1"); tap("Divide"); tap("0"); tap("Equals")
        try recordReview("review-error")
        #if CALC84_BASELINE
        app.terminate()
        openDisposableLibrary()
        #else
        startReviewLibrary()
        #endif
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
        // A screen-centred swipe may land on the viewer behind the half sheet.
        // Start below Details and require a fully visible, stationary row.
        let bar = app.navigationBars["Details"]
        let window = app.windows.firstMatch
        func ready() -> Bool {
            guard bar.exists, editor.exists, editor.isEnabled, editor.isHittable else { return false }
            let row = editor.frame
            return row.minY >= bar.frame.maxY && row.maxY < window.frame.maxY - 34
        }
        for _ in 0..<4 where !ready() {
            XCTAssertTrue(bar.exists)
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.86))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -195)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(ready(), "Editor outside the Details sheet or disabled")
        let row = editor.frame
        XCTAssertEqual(editor.frame, row)
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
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
