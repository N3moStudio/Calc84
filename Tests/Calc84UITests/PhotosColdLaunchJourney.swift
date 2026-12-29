import XCTest

#if targetEnvironment(simulator)
extension Calc84UITests {
    private var coldLaunchPhotos: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
    }

    private var continuePhotos: XCUIElement { app.buttons["photos.resumeImport"].firstMatch }
    private var stopPhotos: XCUIElement { app.buttons["photos.requestStopImport"].firstMatch }
    private var savedPhotoCount: XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ of [0-9]+ saved'"))
    }

    private func checkNoPhotoReview() {
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ Snaps? Imported'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Originals Kept"].exists)
        XCTAssertFalse(app.buttons["Keep Originals"].exists)
        XCTAssertFalse(app.buttons["import.deleteOriginals"].exists)
    }

    private func checkNoPendingPhotos() {
        XCTAssertFalse(continuePhotos.exists)
        XCTAssertFalse(stopPhotos.exists)
        XCTAssertFalse(savedPhotoCount.firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Importing"].exists)
        XCTAssertFalse(app.staticTexts["Can’t read the import list"].exists)
        checkNoPhotoReview()
    }

    private func stopForPhotoRelaunch() {
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))
    }

    private func openSeededPhotos(expected: Int) {
        app.launch()
        waitForInteractive(app.buttons["Equals"].firstMatch)
        checkNoPendingPhotos()
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        XCTAssertEqual(coldLaunchPhotos.count, 0)
        // Never fall back to setup. This journey requires the seeded library.
        enter("963852")
        holdEquals()
        checkSavedPhotos(expected: expected)
    }

    private func checkSavedPhotos(expected: Int) {
        waitForInteractive(app.buttons["Add to Library"].firstMatch)
        let count = expected == 1 ? "1 Snap" : "\(expected) Snaps"
        XCTAssertTrue(app.buttons[count].waitForExistence(timeout: 15))
        XCTAssertTrue(observeUI { coldLaunchPhotos.count == expected })
        checkNoPhotoReview()
    }

    private func checkPhotoContinuation(saved: Int) {
        XCTAssertTrue(app.staticTexts["\(saved) of 3 saved"].waitForExistence(timeout: 15))
        XCTAssertEqual(savedPhotoCount.count, 1)
        waitForStableControl(continuePhotos)
        waitForInteractive(stopPhotos)
        XCTAssertEqual(continuePhotos.label, "Continue")
        XCTAssertEqual(stopPhotos.label, "Stop Import")
    }

    /// The hosted fixture queues three real assets after the picker journey
    /// saves one unrelated Snap. Only the first process pauses during import.
    func testPartialPhotoImportSurvivesColdLaunch() throws {
        let pause = "CALC84_PAUSE_SECOND_PHOTO"
        if app.state != .notRunning { stopForPhotoRelaunch() }
        app.launchEnvironment[pause] = "1"
        defer { app.launchEnvironment[pause] = nil }
        openSeededPhotos(expected: 1)
        checkPhotoContinuation(saved: 0)
        continuePhotos.tap()
        guard app.staticTexts["2 of 3"].waitForExistence(timeout: 45),
              app.staticTexts["Importing"].exists, app.buttons["Cancel"].firstMatch.isHittable else {
            return XCTFail("Did not reach the second transfer with one saved copy")
        }
        stopForPhotoRelaunch()
        app.launchEnvironment[pause] = nil

        openSeededPhotos(expected: 2)
        checkPhotoContinuation(saved: 1)
        // Only capture the idle, authenticated two-photo fixture. The shared
        // capture helper also rejects alerts, keyboards and credential screens.
        let equals = app.buttons["Equals"].firstMatch
        guard app.state == .runningForeground, !equals.exists || !equals.isHittable,
              app.staticTexts["1 of 3 saved"].exists, app.buttons["2 Snaps"].exists,
              coldLaunchPhotos.count == 2, continuePhotos.isHittable, stopPhotos.isHittable,
              !app.staticTexts["Importing"].exists, !app.staticTexts["setup.newRecoveryKey"].exists,
              !app.secureTextFields.firstMatch.exists, !app.keyboards.firstMatch.exists else {
            return XCTFail("Unexpected screen before partial import capture")
        }
        try captureCalculator("photos-partial")
        continuePhotos.tap()
        let imported = app.staticTexts["2 Snaps Imported"].firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout: 45))
        let keep = app.buttons["Keep Originals"].firstMatch
        waitForStableControl(keep)
        keep.tap()
        XCTAssertTrue(imported.waitForNonExistence(timeout: 15))
        checkSavedPhotos(expected: 4)
        checkNoPendingPhotos()

        stopForPhotoRelaunch()
        openSeededPhotos(expected: 4)
        checkNoPendingPhotos()
        guard app.state == .runningForeground, !equals.exists || !equals.isHittable,
              app.buttons["4 Snaps"].exists, coldLaunchPhotos.count == 4,
              !continuePhotos.exists, !stopPhotos.exists, !imported.exists else {
            return XCTFail("Unexpected screen after the second cold launch")
        }
        try captureCalculator("photos-resumed")
    }
}
#endif
