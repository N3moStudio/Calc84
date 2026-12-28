import XCTest

extension Calc84UITests {
    /// Check both provider flags with no connected accounts. The sample photo
    /// has no remote copy and must never gain a saved date by changing policy.
    func testCloudLockKeepsManualChoicesWithoutShowingAnUpload() throws {
        openDisposableLibrary()
        try importSeededPhoto()
        tap("Keep Originals")
        let entry = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
        tap("Snap Options"); tap("Details")
        let details = app.navigationBars["Details"]
        let status = app.descendants(matching: .any).matching(identifier: "media.backupStatus").firstMatch
        let providerPage = app.navigationBars["Backup Status"]
        func providers() {
            revealDetailsControl(status)
            XCTAssertEqual(status.value as? String, "No verified backup")
            status.tap()
            XCTAssertTrue(providerPage.waitForExistence(timeout: 6))
            XCTAssertFalse(app.staticTexts["Backup saved"].exists)
        }
        func finish() {
            providerPage.buttons["Done"].tap()
            XCTAssertTrue(details.waitForExistence(timeout: 6))
            XCTAssertTrue(providerPage.waitForNonExistence(timeout: 6))
        }
        @discardableResult
        func check(_ id: String, on: Bool, enabled: Bool = true, line: UInt = #line) -> XCUIElement {
            let row = app.switches[id].firstMatch
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                row.exists && row.isEnabled == enabled && (row.value as? String) == (on ? "1" : "0")
            }, object: nil)
            let outcome = XCTWaiter.wait(for: [ready], timeout: 10)
            if outcome != .completed {
                let exists = row.exists
                let matches = exists && (row.value as? String) == (on ? "1" : "0")
                print("QA_POLICY line=\(line) exists=\(exists) enabled=\(exists && row.isEnabled) matches=\(matches)")
            }
            XCTAssertEqual(outcome, .completed, line: line)
            let control = row.switches.firstMatch
            return control.exists ? control : row
        }
        let lock = app.switches["media.cloudLock"].firstMatch
        revealDetailsControl(lock)
        providers()
        check("backup.manual.mega", on: false).tap()
        check("backup.manual.mega", on: true)
        finish()
        revealDetailsControl(lock)
        check("media.cloudLock", on: false).tap()
        check("media.cloudLock", on: true)
        providers()
        for provider in ["mega", "koofr"] {
            check("backup.never." + provider, on: true)
            check("backup.manual." + provider, on: false, enabled: false)
        }
        let never = check("backup.never.mega", on: true)
        XCTAssertTrue(never.isHittable)
        never.tap()
        check("backup.never.mega", on: false)
        check("backup.manual.mega", on: true)
        check("backup.never.koofr", on: true)
        finish()
        check("media.cloudLock", on: false)
        XCTAssertEqual(status.value as? String, "No verified backup")
    }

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
            // In a native Form the identifier can belong to the containing
            // row. Only its own switch may supply a tap or a switch value.
            let id = "selection.protect." + kind
            let named = app.switches[id].firstMatch
            let row = named.exists ? named : app.descendants(matching: .any).matching(identifier: id).firstMatch
            let child = row.switches.firstMatch
            let expected = on ? "1" : "0"
            func state(_ element: XCUIElement) -> String? {
                let value = element.value
                return (value as? String) ?? (value as? NSNumber)?.stringValue
            }
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard row.exists, row.isEnabled else { return false }
                let nested = child.exists
                guard !nested || child.isEnabled else { return false }
                guard (nested && child.isHittable) || (row.elementType == .switch && row.isHittable)
                else { return false }
                // A grouped row can expose the state on either element.
                // Wait for both to agree if both expose a binary state.
                let values = [state(row), nested ? state(child) : nil]
                    .compactMap { $0 }.filter { $0 == "0" || $0 == "1" }
                return !values.isEmpty && values.allSatisfy { $0 == expected }
            }, object: nil)
            let outcome = XCTWaiter.wait(for: [ready], timeout: 10)
            if outcome != .completed {
                // Presence, enabled, hittable, expected value. No UI text.
                func flags(_ element: XCUIElement) -> String {
                    guard element.exists else { return "0000" }
                    return [true, element.isEnabled, element.isHittable, state(element) == expected]
                        .map { $0 ? "1" : "0" }.joined()
                }
                print("QA_PROTECT line=\(line) kind=\(kind) row=\(flags(row)) child=\(flags(child))")
            }
            XCTAssertEqual(outcome, .completed, "Expected a tappable \(kind) switch in the requested state", line: line)
            return child.exists && child.isHittable ? child : row
        }

        edit()
        try captureCalculator("walk-protect")
        for kind in ["preview", "photo", "cloud"] {
            try checkSwitchThumb(control(kind, false))
        }
        for kind in ["cloud", "photo", "preview"] {
            control(kind, false).tap()
            _ = control(kind, true)
        }
        try captureCalculator("walk-protected")
        for kind in ["preview", "photo", "cloud"] {
            try checkSwitchThumb(control(kind, true))
        }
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

        // Reuse these two synthetic originals to exercise the enabled Custom
        // Order control. The separate consent journey covers the one-item grid.
        edit()
        control("preview", false).tap()
        _ = control("preview", true)
        finish()
        XCTAssertTrue(protected.element(boundBy: 1).waitForExistence(timeout: 6))
        tap("Cancel")
        try checkHiddenCustomOrder()
    }

    private func checkHiddenCustomOrder() throws {
        let menu = app.buttons["hidden.sortMenu"].firstMatch
        let library = app.buttons["library.filterMenu"].firstMatch
        func ready(_ button: XCUIElement, value: String? = nil, line: UInt = #line) {
            let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                button.exists && button.isHittable && button.isEnabled &&
                (value == nil || button.value as? String == value)
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 10), .completed, line: line)
        }
        func openHidden(order: String) {
            ready(library, value: "All, Date Captured, newest first")
            app.tabBars.firstMatch.buttons["Collections"].tap()
            let shortcut = app.buttons["Hidden"].firstMatch
            ready(shortcut)
            shortcut.tap()
            ready(menu, value: order)
        }
        openHidden(order: "Date Captured, newest first")
        menu.tap()
        let custom = app.buttons["Custom Order"].firstMatch
        ready(custom)
        try captureCalculator("walk-hidden-menu")
        custom.tap()
        let editor = app.navigationBars["Custom Order"]
        let save = editor.buttons["Save"]
        ready(save)
        for title in ["Hidden photo 1", "Hidden photo 2"] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
        }
        XCTAssertFalse(app.staticTexts["Classic.png"].exists)
        try captureCalculator("walk-hidden-order")
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        ready(menu, value: "Custom Order")
        app.terminate()
        app.launch()
        ready(app.buttons["Equals"])
        enter("963852"); holdEquals()
        openHidden(order: "Custom Order")
        menu.tap()
        ready(app.buttons["Reorder Snaps"].firstMatch)
        try captureCalculator("walk-hidden-restored")
    }
}
