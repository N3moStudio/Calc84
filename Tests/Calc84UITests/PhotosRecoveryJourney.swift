import XCTest

extension Calc84UITests {
    private var photoResume: XCUIElement { app.buttons["photos.resumeImport"].firstMatch }
    private var photoStop: XCUIElement { app.buttons["photos.requestStopImport"].firstMatch }
    private var photoProgress: XCUIElement { app.staticTexts["0 of 1 saved"].firstMatch }
    private var libraryPhotoCells: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
    }

    private func assertNoPhotoProgress() {
        XCTAssertFalse(photoResume.exists)
        XCTAssertFalse(photoStop.exists)
        XCTAssertFalse(photoProgress.exists)
        XCTAssertFalse(app.alerts["Stop Import?"].exists)
    }

    private func unlockPhotoLibrary() {
        waitForInteractive(app.buttons["Equals"].firstMatch)
        assertNoPhotoProgress()
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        XCTAssertEqual(libraryPhotoCells.count, 0)
        enter("963852")
        holdEquals()
        waitForInteractive(app.buttons["Add to Library"].firstMatch)
    }

    private func relaunchPhotoLibrary() {
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))
        app.launch()
        unlockPhotoLibrary()
    }

    private func checkEmptyPhotoLibrary() {
        XCTAssertTrue(app.buttons["0 Snaps"].waitForExistence(timeout: 10))
        XCTAssertEqual(libraryPhotoCells.count, 0)
    }

    private func checkSingleSavedPhoto() {
        // Verify the whole library count as well as the visible photo cells.
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 15))
        XCTAssertTrue(libraryPhotoCells.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(libraryPhotoCells.count, 1)
        assertNoPhotoProgress()
    }

    private func checkPendingPhoto() {
        XCTAssertTrue(photoProgress.waitForExistence(timeout: 10))
        waitForInteractive(photoResume)
        waitForInteractive(photoStop)
        XCTAssertEqual(photoResume.label, "Select Photos")
        XCTAssertEqual(photoStop.label, "Stop Import")
        for control in [photoResume, photoStop] {
            XCTAssertGreaterThanOrEqual(control.frame.height, 43.9)
            XCTAssertGreaterThanOrEqual(control.frame.width, 43.9)
        }
        checkEmptyPhotoLibrary()
    }

    /// Use a fresh simulator and the real picker. First permission is requested
    /// after the queue commit, but before the app reads the selected bytes.
    private func interruptPhotoAtAccessPrompt() throws {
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
        guard app.wait(for: .notRunning, timeout: 15) else {
            return XCTFail("Calc84 must be stopped before answering any leftover system prompt")
        }
        // SpringBoard may keep its own prompt after the requesting process
        // is gone. Decline it only after proving Calc84 could not receive an
        // answer. Recovery must work with picker-only access.
        if !access.waitForNonExistence(timeout: 3) {
            let deny = system.buttons.matching(NSPredicate(
                format: "label == %@ OR label == %@", "Don't Allow", "Don’t Allow"
            )).firstMatch
            guard app.state == .notRunning, access.exists, access.isHittable,
                  deny.exists, deny.isHittable else {
                return XCTFail("The remaining Photos prompt was not ready to decline")
            }
            deny.tap()
            XCTAssertTrue(access.waitForNonExistence(timeout: 15))
            XCTAssertTrue(deny.waitForNonExistence(timeout: 15))
        }
        XCTAssertEqual(app.state, .notRunning)
        app.launch()
        unlockPhotoLibrary()
        checkPendingPhoto()
    }

    private func respondToStopImport(keepImporting: Bool) {
        photoStop.tap()
        let alert = app.alerts["Stop Import?"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        let stop = alert.buttons["Stop Import"].firstMatch
        let keep = alert.buttons["Keep Importing"].firstMatch
        waitForInteractive(stop)
        waitForInteractive(keep)
        if keepImporting {
            // This one approved in-app alert is safe only over the empty
            // synthetic Library. Keep the general screenshot guards strict.
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            guard app.state == .runningForeground, app.alerts.count == 1,
                  alert.exists, alert.buttons.count == 2,
                  keep.isEnabled, keep.isHittable, stop.isEnabled, stop.isHittable,
                  !system.alerts.firstMatch.exists, !app.keyboards.firstMatch.exists,
                  !app.secureTextFields.firstMatch.exists, !app.staticTexts["setup.newRecoveryKey"].exists,
                  libraryPhotoCells.count == 0 else {
                return XCTFail("Unexpected screen over the pending Photos selection")
            }
            capture("review-photos-stop-confirm")
        }
        (keepImporting ? keep : stop).tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 10))
    }

    func testPhotosImportSurvivesTerminationAtAccessPrompt() throws {
        try interruptPhotoAtAccessPrompt()
        try captureCalculator("photos-interrupted")

        respondToStopImport(keepImporting: true)
        checkPendingPhoto()
        // A second interruption must not clear pending work or unlock the app.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(observeUI { app.state == .runningBackground || app.state == .runningBackgroundSuspended })
        app.activate()
        unlockPhotoLibrary()
        checkPendingPhoto()
        photoResume.tap()
        try selectSeededPhoto()
        let imported = app.staticTexts["1 Snap Imported"].firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout: 45))
        XCTAssertFalse(app.buttons["Delete 1 Original"].exists)
        XCTAssertFalse(app.buttons["import.deleteOriginals"].exists)
        let done = app.buttons["Done"].firstMatch
        waitForInteractive(done)
        done.tap()
        XCTAssertTrue(imported.waitForNonExistence(timeout: 12))
        checkSingleSavedPhoto()
        relaunchPhotoLibrary()
        checkSingleSavedPhoto()
        XCTAssertFalse(imported.exists)
        try captureCalculator("photos-after-retry")
    }

    func testPhotosStopInterruptedImportPreservesOriginal() throws {
        try interruptPhotoAtAccessPrompt()
        respondToStopImport(keepImporting: false)
        XCTAssertTrue(photoResume.waitForNonExistence(timeout: 10))
        waitForInteractive(app.buttons["Add to Library"].firstMatch)
        assertNoPhotoProgress()
        checkEmptyPhotoLibrary()
        relaunchPhotoLibrary()
        assertNoPhotoProgress()
        checkEmptyPhotoLibrary()

        // The same synthetic artwork must still be in Photos. An interrupted
        // system prompt may be offered again or leave only picker access.
        try importSeededPhoto()
        let keep = app.buttons["Keep Originals"].firstMatch
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(observeUI { (keep.exists && keep.isHittable) || (done.exists && done.isHittable) })
        if keep.exists && keep.isHittable {
            keep.tap()
        } else {
            XCTAssertFalse(app.buttons["import.deleteOriginals"].exists)
            waitForInteractive(done)
            done.tap()
        }
        XCTAssertTrue(app.staticTexts["1 Snap Imported"].waitForNonExistence(timeout: 12))
        checkSingleSavedPhoto()
    }
}
