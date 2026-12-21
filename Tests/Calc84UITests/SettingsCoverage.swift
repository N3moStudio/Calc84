import XCTest

extension Calc84UITests {
    func testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary() {
        openDisposableLibrary()
        tap("Settings")
        func visit(_ label: String, title: String? = nil, capture name: String? = nil) {
            let link = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
            for _ in 0..<6 where !link.exists || !link.isHittable { app.swipeUp() }
            XCTAssertTrue(link.waitForExistence(timeout: 5))
            XCTAssertTrue(link.isHittable && link.isEnabled)
            link.tap()
            XCTAssertTrue(app.navigationBars[title ?? label].waitForExistence(timeout: 10))
            if let name, !app.alerts.firstMatch.exists && !app.keyboards.firstMatch.exists {
                capture("review-" + name)
            }
        }
        visit("Backups")
        visit("Connected Folder", capture: "folder"); back()
        visit("Backup Reminders", capture: "reminders"); back()
        visit("Backup Help", capture: "help")
        visit("How to Import from Files", title: "Import from Files"); back()
        visit("Recovery Key"); back()
        visit("Restore after reinstalling", title: "Restore Your Library"); back()
        back(); back()
        visit("Cloud Copies", title: "Cloud Backup", capture: "copies")
        for provider in ["MEGA","Koofr"] {
            let destination = app.buttons["cloud.service." + provider]
            reveal(destination)
            destination.tap()
            XCTAssertTrue(app.navigationBars[provider].waitForExistence(timeout: 10))
            XCTAssertTrue(app.textFields["Email"].exists)
            back()
        }
        visit("How Cloud Copies Work", title: "Cloud Copies"); back()
        back()
        visit("Privacy & Access", capture: "access")
        visit("Replace Recovery Key", capture: "replace")
        let generate = app.buttons["replacement.generate"]
        reveal(generate)
        XCTAssertGreaterThanOrEqual(generate.frame.height, 44)
        generate.tap()
        let save = app.buttons["replacement.save"]
        reveal(save)
        XCTAssertFalse(save.isEnabled)
        back()
        visit("Forgot Your Calculator Code?", title: "Recovery Key")
        back(); back()
        visit("About", capture: "about")
        visit("Recovery guide", title: "Recovery Guide"); back()
        visit("Privacy"); back()
        visit("Third-party notices", title: "Notices"); back()
        back(); tap("Done")
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        tap("Lock & Return to Calculator")
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
    }
}
