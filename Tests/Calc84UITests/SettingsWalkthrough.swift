import XCTest

extension Calc84UITests {
    func testSettingsSearchAndReturnWalkthrough() throws {
        openDisposableLibrary()
        let empty = app.staticTexts["Your memories go here"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        let card = app.buttons["settings.appearance"].firstMatch
        let field = app.searchFields.firstMatch
        let emergency = app.switches["privacy.doubleEquals"].firstMatch
        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        func visit(_ name: String, title: String? = nil) {
            tap(name)
            XCTAssertTrue(app.navigationBars[title ?? name].waitForExistence(timeout: 10))
        }
        func returnTo(_ title: String) {
            back()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
        }

        // Only the empty library's directory and three read-only overviews
        // are recorded. Do this before focusing search or opening any editor.
        tap("Settings")
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        let originalAppearance = card.label
        for (name, purpose) in [("Backups", "Files"), ("Cloud Copies", "MEGA or Koofr"),
                                ("Privacy & Access", "emergency lock"), ("Hide Preview", "before viewing"),
                                ("Photo Lock", "Block deletion")] {
            let destination = row(name)
            XCTAssertTrue(destination.waitForExistence(timeout: 5), name)
            XCTAssertTrue(destination.label.contains(purpose) || (destination.value as? String)?.contains(purpose) == true, name)
        }
        try captureCalculator("walkthrough-settings")

        visit("Privacy & Access")
        XCTAssertTrue(emergency.waitForExistence(timeout: 8))
        XCTAssertEqual(emergency.value as? String, "0")
        XCTAssertFalse(app.switches["privacy.publicMath"].firstMatch.exists)
        try captureCalculator("walkthrough-privacy")
        for (identifier, emptyState) in [("privacy.photoLock", "No Unlocked Items"),
                                         ("privacy.hidePreview", "No Visible Items")] {
            let link = app.buttons[identifier].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 8))
            link.tap()
            XCTAssertTrue(app.staticTexts[emptyState].waitForExistence(timeout: 8))
            returnTo("Privacy & Access")
        }
        returnTo("Settings")

        visit("Backups")
        XCTAssertTrue(row("Create Backup").waitForExistence(timeout: 8))
        XCTAssertTrue(row("Check a Backup").isEnabled)
        Thread.sleep(forTimeInterval: 0.25)
        try captureCalculator("walkthrough-backups")
        returnTo("Settings")
        reveal(row("About"))
        visit("About")
        let size = app.descendants(matching: .any).matching(identifier: "settings.librarySize").firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 8))
        XCTAssertTrue(row("Recovery guide").waitForExistence(timeout: 8))
        try captureCalculator("walkthrough-about")
        visit("Recovery guide", title: "Recovery Guide")
        Thread.sleep(forTimeInterval: 2.5)
        returnTo("About")
        returnTo("Settings")
        tap("Done")
        XCTAssertTrue(empty.waitForExistence(timeout: 10))

        // Narrow a shared term, replace the query in the same focused field,
        // and follow the filtered destination without changing its switches.
        tap("Settings")
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("backup")
        let backups = row("Backups")
        let cloud = row("Cloud Copies")
        let privacy = row("Privacy & Access")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertTrue(backups.exists && cloud.exists)
        XCTAssertFalse(privacy.exists)
        field.typeText(" reminders")
        XCTAssertTrue(cloud.waitForNonExistence(timeout: 5))
        XCTAssertTrue(backups.isHittable)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "backup reminders".count))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("choose backup files")
        XCTAssertTrue(cloud.waitForNonExistence(timeout: 5))
        XCTAssertTrue(backups.isHittable)
        XCTAssertFalse(privacy.exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "choose backup files".count))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("hide preview\n")
        XCTAssertTrue(backups.waitForNonExistence(timeout: 5))
        XCTAssertTrue(privacy.isHittable)
        visit("Privacy & Access")
        XCTAssertTrue(app.buttons["privacy.hidePreview"].waitForExistence(timeout: 8))
        XCTAssertEqual(emergency.value as? String, "0")
        back()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        tap("Lock & Return to Calculator")
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 10))
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Add to Library"].exists)

        enter("963852")
        holdEquals()
        XCTAssertTrue(empty.waitForExistence(timeout: 15))
        tap("Settings")
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertEqual(card.label, originalAppearance)
        XCTAssertTrue(backups.exists && cloud.exists && privacy.exists)
        tap("Done")
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        XCTAssertTrue(empty.exists)
    }
}
