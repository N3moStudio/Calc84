import XCTest

extension Calc84UITests {
    /// Only a synthetic photo is present. Do not connect a provider or change
    /// Photo Lock while exercising the two Cloud Lock lists.
    func testCloudLockSettings() throws {
        openDisposableLibrary()
        try importSeededPhoto()
        tap("Keep Originals")
        let count = app.buttons["1 Snap"].firstMatch
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch
        func ready(_ element: XCUIElement, line: UInt = #line) {
            let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                element.exists && element.isEnabled && element.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 10), .completed, line: line)
        }
        ready(count)
        ready(photo)
        let original = photo.label
        XCTAssertFalse(original.contains("Protected from deletion"))
        openLibrarySettings()
        let settings = app.navigationBars["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        let row = app.buttons["settings.cloudLock"].firstMatch
        reveal(row)
        XCTAssertTrue(row.label.hasPrefix("Cloud Lock"))
        try captureCalculator("cloud-settings")
        row.tap()
        XCTAssertTrue(app.navigationBars["Cloud Lock"].waitForExistence(timeout: 8))
        let off = app.segmentedControls.buttons["Off"].firstMatch
        let on = app.segmentedControls.buttons["On"].firstMatch
        let apply = app.buttons["cloudLock.apply"].firstMatch
        func selectPhoto(_ action: String, line: UInt = #line) {
            ready(photo, line: line)
            XCTAssertTrue(photo.label == original, line: line)
            XCTAssertTrue(apply.waitForExistence(timeout: 6), line: line)
            XCTAssertEqual(apply.label, action, line: line)
            XCTAssertFalse(apply.isEnabled, line: line)
            photo.tap()
            XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 6), line: line)
            ready(apply, line: line)
        }
        ready(off)
        XCTAssertTrue(off.isSelected)
        selectPhoto("Turn On")
        try captureCalculator("cloud-manager")
        apply.tap()
        XCTAssertTrue(app.staticTexts["No Items With Cloud Lock Off"].waitForExistence(timeout: 10))
        ready(on)
        on.tap()
        XCTAssertTrue(on.isSelected)
        selectPhoto("Turn Off")
        try captureCalculator("cloud-locked")
        let alert = app.alerts["Turn Off Cloud Lock?"]
        apply.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 6))
        ready(apply)
        XCTAssertTrue(on.isSelected && app.staticTexts["1 selected"].exists)
        apply.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 6))
        alert.buttons["Turn Off"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["No Items With Cloud Lock On"].waitForExistence(timeout: 10))
        ready(off)
        off.tap()
        ready(photo)
        XCTAssertTrue(off.isSelected && photo.label == original)
        XCTAssertTrue(apply.waitForExistence(timeout: 6))
        XCTAssertFalse(apply.isEnabled)
        back()
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        closeLibrarySettings()
        ready(count)
        ready(photo)
        XCTAssertTrue(app.tabBars.firstMatch.buttons["Library"].isSelected)
        XCTAssertTrue(photo.label == original)
        XCTAssertFalse((photo.value as? String)?.contains("Never upload") == true)
    }
}
