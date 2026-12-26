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
            if let name {
                guard !app.buttons["replacement.save"].exists else {
                    XCTFail("Replacement form must be closed before capture")
                    return
                }
                if name == "optimizer" {
                    let estimate = app.staticTexts["Add photos or files to your library to estimate storage."].firstMatch
                    XCTAssertTrue(estimate.waitForExistence(timeout: 10))
                }
                XCTAssertNoThrow(try captureCalculator(name))
            }
        }
        visit("Backups")
        visit("Connected Folder", capture: "folder"); back()
        visit("Backup Reminders", capture: "reminders"); back()
        visit("Backup Help", capture: "help")
        visit("How to Import from Files", title: "Import from Files", capture: "files-guide"); back()
        visit("Recovery Key", capture: "key-guide"); back()
        visit("Restore after reinstalling", title: "Restore Your Library", capture: "restore-guide"); back()
        back(); back()
        visit("Cloud Copies", capture: "copies")
        for provider in ["MEGA","Koofr"] {
            let destination = app.buttons["cloud.service." + provider]
            reveal(destination)
            destination.tap()
            XCTAssertTrue(app.navigationBars[provider].waitForExistence(timeout: 10))
            XCTAssertTrue(app.textFields["Email"].exists)
            back()
        }
        visit("How Cloud Copies Work", capture: "cloud-guide")
        for start in ["In Manual selection", "Automatic mode", "Photo Lock and Never Upload"] {
            let explanation = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
            XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        }
        back()
        back()
        visit("Privacy & Access", capture: "access")
        visit("Photo Indexing", capture: "indexing"); back()
        visit("Replace Recovery Key", capture: "replace")
        let generate = app.buttons["replacement.generate"]
        reveal(generate)
        XCTAssertGreaterThanOrEqual(generate.frame.height, 44)
        generate.tap()
        let save = app.buttons["replacement.save"]
        reveal(save)
        XCTAssertFalse(save.isEnabled)
        back()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        visit("Forgot Your Calculator Code?", title: "Recovery Key", capture: "code-guide")
        back(); back()
        visit("Largest Items", capture: "largest-items"); back()
        visit("Storage Optimizer", capture: "optimizer"); back()
        visit("About", capture: "about")
        visit("Recovery guide", title: "Recovery Guide", capture: "recovery-guide"); back()
        visit("Privacy", capture: "privacy-guide"); back()
        visit("Third-party notices", title: "Notices", capture: "notices"); back()
        back(); tap("Done")
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        tap("Lock & Return to Calculator")
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
    }
}
