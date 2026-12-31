import XCTest
import UIKit

extension Calc84UITests {
    // This page reports capture status only. An ordinary Photos import must
    // not create a pending camera save or reveal a library item here.
    func checkCameraSaves(captureEmpty: Bool = false) {
        let link = app.buttons["settings.cameraSaves"].firstMatch
        reveal(link)
        waitForInteractive(link)
        XCTAssertTrue(link.label.hasPrefix("Camera Saves"))
        for old in ["Library Tools", "Largest Items", "Find Exact Copies", "Storage Optimizer"] {
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", old)).firstMatch.exists, old)
        }
        link.tap()
        let page = app.navigationBars["Camera Saves"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        let empty = app.staticTexts["All Caught Up"].firstMatch
        let status = app.descendants(matching: .any).matching(identifier: "cameraSaves.status").firstMatch
        XCTAssertTrue(observeUI { empty.exists || status.exists })
        XCTAssertFalse(app.switches.firstMatch.exists)
        XCTAssertFalse(app.buttons["Take photo"].exists)
        XCTAssertFalse(app.buttons["Record video"].exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Photo, ' OR label == 'Hidden photo'")).firstMatch.exists)
        if captureEmpty { XCTAssertNoThrow(try captureCalculator("camera-saves")) }
        back()
        XCTAssertTrue(page.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8))
    }

    func testSettingsAndRecoveryMenusReturnWithoutChangingTheLibrary() {
        openDisposableLibrary()
        openLibrarySettings()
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
                if name == "about" {
                    let size = app.descendants(matching: .any).matching(identifier: "settings.librarySize").firstMatch
                    XCTAssertFalse(size.exists)
                    XCTAssertFalse(app.staticTexts["Library size"].exists)
                    XCTAssertFalse(app.staticTexts["Stored resources"].exists)
                    XCTAssertFalse(app.staticTexts["Originals and resources"].exists)
                    XCTAssertFalse(app.staticTexts["MEGA forecast"].exists)
                    XCTAssertFalse(app.staticTexts["Koofr forecast"].exists)
                    XCTAssertFalse(app.staticTexts["iCloud Drive & Files"].exists)
                }
                XCTAssertNoThrow(try captureCalculator(name))
            }
        }
        visit("Backups")
        visit("Connected Folder", capture: "folder"); back()
        let reminders = app.switches["backup.reminders"].firstMatch
        reveal(reminders)
        XCTAssertNoThrow(try captureCalculator("reminders"))
        let original = reminders.value as? String
        XCTAssertTrue(original == "0" || original == "1")
        func toggleReminder() {
            let toggle = reminders.switches.firstMatch
            (toggle.exists ? toggle : reminders).tap()
        }
        toggleReminder()
        XCTAssertEqual(reminders.value as? String, original == "1" ? "0" : "1")
        back()
        visit("Backups")
        reveal(reminders)
        XCTAssertEqual(reminders.value as? String, original == "1" ? "0" : "1")
        toggleReminder()
        XCTAssertEqual(reminders.value as? String, original)
        visit("Backup Help", capture: "help")
        visit("How to Save a Backup")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Save a fresh copy. Use Check a Backup")).firstMatch.waitForExistence(timeout: 5))
        back()
        visit("How to Import from Files", title: "Import from Files", capture: "files-guide")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@",
            "recovery key or file password for each backup")).firstMatch.waitForExistence(timeout: 5))
        back()
        visit("Recovery Key", capture: "key-guide"); back()
        visit("Restore after reinstalling", title: "Restore Your Library", capture: "restore-guide"); back()
        back(); back()
        visit("Cloud Backups", capture: "copies")
        let run = app.buttons["Back Up Now"].firstMatch
        XCTAssertTrue(run.waitForExistence(timeout: 6))
        XCTAssertFalse(run.isEnabled, "No cloud account has been approved")
        XCTAssertGreaterThanOrEqual(run.frame.height, 48)
        XCTAssertGreaterThan(run.frame.width, app.frame.width * 0.6)
        // Sample the centered label and its gray fill on the default black theme.
        // The old disabled rendering mixed both layers and lost the black ink.
        let middle = CGPoint(x: run.frame.midX, y: run.frame.midY)
        if let pixels = try? calculatorPixels(at: middle) {
            XCTAssertTrue(pixels.contains { $0 < 32 }, "Disabled action lost its ink")
            XCTAssertTrue(pixels.contains { (115...160).contains($0) }, "Expected a muted button fill")
        } else { XCTFail("Missing disabled cloud button pixels") }
        for provider in ["MEGA","Koofr"] {
            let destination = app.buttons["cloud.service." + provider]
            reveal(destination)
            destination.tap()
            XCTAssertTrue(app.navigationBars[provider].waitForExistence(timeout: 10))
            XCTAssertTrue(app.textFields["Email"].exists)
            back()
        }
        visit("How Cloud Backups Work", capture: "cloud-guide")
        for start in ["In Manual selection", "Automatic mode", "Photo Lock and Never Upload"] {
            let explanation = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
            XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        }
        back()
        back()
        visit("Code & Recovery", capture: "access")
        visit("Replace Recovery Key", capture: "replace")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@",
            "original recovery key or file password")).firstMatch.waitForExistence(timeout: 5))
        let generate = app.buttons["replacement.generate"]
        reveal(generate)
        XCTAssertGreaterThanOrEqual(generate.frame.height, 44)
        generate.tap()
        let save = app.buttons["replacement.save"]
        reveal(save)
        XCTAssertFalse(save.isEnabled)
        back()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        visit("Recovery Help", title: "Recovery Key", capture: "code-guide")
        back(); back()
        visit("Photo Indexing", capture: "indexing"); back()
        checkCameraSaves(captureEmpty: true)
        visit("Backup Help")
        for (label, title) in [("How to Save a Backup", "How to Save a Backup"),
                               ("How to Import from Files", "Import from Files"),
                               ("How Cloud Backups Work", "How Cloud Backups Work"),
                               ("Recovery Key", "Recovery Key"),
                               ("Restore after reinstalling", "Restore Your Library")] {
            visit(label, title: title)
            back()
            XCTAssertTrue(app.navigationBars["Backup Help"].waitForExistence(timeout: 8))
        }
        back()
        visit("About", capture: "about")
        visit("Recovery guide", title: "Recovery Guide", capture: "recovery-guide"); back()
        visit("Privacy", capture: "privacy-guide"); back()
        visit("Third-party notices", title: "Notices", capture: "notices"); back()
        back(); closeLibrarySettings()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        tap("Lock & Return to Calculator")
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
    }
}
