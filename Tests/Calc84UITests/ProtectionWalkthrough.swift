import XCTest

extension Calc84UITests {
    func testBulkProtectionWalkthrough() throws {
        openDisposableLibrary()
        let entries = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
        let protected = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hidden photo'"))
        for count in ["1 Snap", "2 Snaps"] {
            try importSeededPhoto()
            tap("Keep Originals")
            XCTAssertTrue(app.buttons[count].waitForExistence(timeout: 10))
        }
        XCTAssertTrue(entries.element(boundBy: 1).waitForExistence(timeout: 8))
        entries.element(boundBy: 0).press(forDuration: 0.85)
        let protect = app.buttons["library.protect"].firstMatch
        XCTAssertTrue(protect.waitForExistence(timeout: 6))
        XCTAssertTrue(protect.isHittable && app.buttons["library.selection.album"].isHittable)
        entries.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["2 Snaps Selected"].waitForExistence(timeout: 6))
        let sheet = app.navigationBars["Protect"]
        let done = sheet.buttons["Done"]
        func edit() {
            XCTAssertTrue(protect.isHittable)
            protect.tap()
            XCTAssertTrue(sheet.waitForExistence(timeout: 6))
        }
        func finish() {
            done.tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 6))
        }
        func control(_ kind: String, _ on: Bool, line: UInt = #line) -> XCUIElement {
            let item = app.switches["selection.protect." + kind].firstMatch
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                item.exists && item.isHittable && item.isEnabled && (item.value as? String) == (on ? "1" : "0")
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed, line: line)
            let toggle = item.switches.firstMatch
            return toggle.exists ? toggle : item
        }

        edit()
        for kind in ["preview", "photo", "cloud"] { _ = control(kind, false) }
        try captureCalculator("walk-protect")
        for kind in ["cloud", "photo", "preview"] {
            control(kind, false).tap()
            _ = control(kind, true)
        }
        try captureCalculator("walk-protected")
        finish()
        XCTAssertTrue(protected.element(boundBy: 1).waitForExistence(timeout: 6))
        XCTAssertFalse(entries.firstMatch.exists)
        XCTAssertFalse(app.buttons["library.selection.delete"].isEnabled)
        edit()
        for (kind, title, label) in [("preview", "Show Selected Previews?", "Show"),
                                      ("photo", "Unlock Selected Items?", "Unlock"),
                                      ("cloud", "Turn Off Cloud Lock?", "Turn Off")] {
            let alert = app.alerts[title]
            control(kind, true).tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 6))
            alert.buttons["Cancel"].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 6))
            control(kind, true).tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 6))
            alert.buttons[label].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 6))
            _ = control(kind, false)
        }
        finish()
        XCTAssertTrue(entries.element(boundBy: 1).waitForExistence(timeout: 6))
        XCTAssertFalse(protected.firstMatch.exists)
        XCTAssertTrue(app.buttons["library.selection.delete"].isEnabled)
        XCTAssertTrue(app.buttons["library.selection.album"].isHittable)
    }
}
