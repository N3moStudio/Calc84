import XCTest
import UIKit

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

    func selectTwoSeededPhotos() throws {
        openDisposableLibrary()
        let entries = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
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
    }

    func protectionControl(_ kind: String, _ on: Bool, line: UInt = #line) -> XCUIElement {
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
        let ready = observeUI {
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
        }
        if !ready {
            // Presence, enabled, hittable, expected value. No UI text.
            func flags(_ element: XCUIElement) -> String {
                guard element.exists else { return "0000" }
                return [true, element.isEnabled, element.isHittable, state(element) == expected]
                    .map { $0 ? "1" : "0" }.joined()
            }
            print("QA_PROTECT line=\(line) kind=\(kind) row=\(flags(row)) child=\(flags(child))")
        }
        XCTAssertTrue(ready, "Expected a tappable \(kind) switch in the requested state", line: line)
        return child.exists && child.isHittable ? child : row
    }

    func hideSelectedPreviews(file: StaticString = #filePath, line: UInt = #line) throws {
        let toggle = protectionControl("preview", false)
        waitForStableControl(toggle, file: file, line: line)
        try checkSwitchThumb(toggle, file: file, line: line)
        toggle.tap()
        let on = protectionControl("preview", true, line: line)
        try checkSwitchThumb(on, file: file, line: line)
    }

    func testBulkProtectionWalkthrough() throws {
        try selectTwoSeededPhotos()
        let entries = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
        let covered = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hidden photo'"))
        let protect = app.buttons["library.protect"].firstMatch
        let sheet = app.navigationBars["Protect"]
        let done = sheet.buttons["Done"]
        func edit() {
            waitForStableControl(protect)
            protect.tap()
            XCTAssertTrue(sheet.waitForExistence(timeout: 6))
        }
        func finish() {
            done.tap()
            XCTAssertTrue(sheet.waitForNonExistence(timeout: 6))
        }

        edit()
        try captureCalculator("walk-protect")
        for kind in ["preview", "photo", "cloud"] {
            try checkSwitchThumb(protectionControl(kind, false))
        }
        for kind in ["cloud", "photo", "preview"] {
            protectionControl(kind, false).tap()
            _ = protectionControl(kind, true)
        }
        try captureCalculator("walk-protected")
        for kind in ["preview", "photo", "cloud"] {
            try checkSwitchThumb(protectionControl(kind, true))
        }
        finish()
        XCTAssertTrue(covered.element(boundBy: 1).waitForExistence(timeout: 6))
        XCTAssertFalse(entries.firstMatch.exists)
        let trash = app.buttons["library.selection.delete"].firstMatch
        let reviewLocked = app.buttons["library.selection.reviewLocked"].firstMatch
        let lockedList = app.navigationBars["Photo Locked"]
        let lockedRows = app.descendants(matching: .any).matching(identifier: "library.delete.lockedItem")
        let move = app.buttons["library.delete.eligible"].firstMatch
        waitForStableControl(reviewLocked)
        XCTAssertFalse(trash.exists)
        reviewLocked.tap()
        let closeLocked = lockedList.buttons["Done"].firstMatch
        waitForStableControl(closeLocked)
        XCTAssertTrue(observeUI { lockedRows.count == 2 })
        for row in lockedRows.allElementsBoundByIndex {
            XCTAssertEqual(row.label, "Hidden photo")
        }
        XCTAssertFalse(move.exists)
        XCTAssertFalse(trash.exists)
        try captureCalculator("walk-delete-locked")
        closeLocked.tap()
        XCTAssertTrue(lockedList.waitForNonExistence(timeout: 8))
        waitForInteractive(reviewLocked)
        XCTAssertTrue(app.staticTexts["2 Snaps Selected"].exists)
        edit()
        for (kind, title, label) in [("preview", "Show Selected Previews?", "Show"),
                                      ("photo", "Unlock Selected Items?", "Unlock"),
                                      ("cloud", "Turn Off Cloud Lock?", "Turn Off")] {
            let alert = app.alerts[title]
            protectionControl(kind, true).tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 6))
            alert.buttons["Cancel"].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 6))
            protectionControl(kind, true).tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 6))
            alert.buttons[label].tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 6))
            _ = protectionControl(kind, false)
            if kind == "preview" || kind == "photo" {
                // Verify the independent badges after removing Hide Preview,
                // then after taking off Photo Lock but keeping Cloud Lock.
                finish()
                let expectsPhotoLock = kind == "preview"
                waitForStableControl(expectsPhotoLock ? reviewLocked : trash)
                XCTAssertTrue(observeUI {
                    let selected = entries.allElementsBoundByIndex
                    return selected.count == 2 && selected.allSatisfy {
                        $0.isSelected && ($0.value as? String)?.contains("Cloud Lock") == true &&
                            $0.label.contains("Protected from deletion") == expectsPhotoLock
                    }
                })
                if expectsPhotoLock {
                    XCTAssertFalse(trash.exists)
                    try captureCalculator("walk-both-locks")
                } else {
                    XCTAssertFalse(reviewLocked.exists)
                    try captureCalculator("walk-cloud-only")
                }
                edit()
            }
        }
        finish()
        XCTAssertTrue(entries.element(boundBy: 1).waitForExistence(timeout: 6))
        XCTAssertFalse(covered.firstMatch.exists)
        waitForInteractive(trash)
        XCTAssertTrue(app.buttons["library.selection.album"].isHittable)

        // Reopen after removing all three protections. The first tap must
        // cover both photos again without enabling either other lock.
        edit()
        try hideSelectedPreviews()
        _ = protectionControl("photo", false)
        _ = protectionControl("cloud", false)
        finish()
        XCTAssertTrue(covered.element(boundBy: 1).waitForExistence(timeout: 6))
        XCTAssertFalse(entries.firstMatch.exists)
        tap("Cancel")
        assertLibraryTabSelected("Library")

        // The two imports can share a filename. Keep the locked photo visible
        // and the eligible one covered so we can identify both after the move.
        waitForStableControl(covered.firstMatch)
        covered.firstMatch.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 6))
        edit()
        protectionControl("photo", false).tap()
        _ = protectionControl("photo", true)
        protectionControl("preview", true).tap()
        let show = app.alerts["Show Selected Previews?"]
        waitForInteractive(show.buttons["Show"])
        show.buttons["Show"].tap()
        XCTAssertTrue(show.waitForNonExistence(timeout: 6))
        _ = protectionControl("preview", false)
        finish()
        let kept = entries.firstMatch
        waitForInteractive(reviewLocked)
        waitForStableControl(kept)
        XCTAssertTrue(kept.isSelected && kept.label.contains("Protected from deletion"))
        let keptLabel = kept.label
        XCTAssertFalse((kept.value as? String)?.contains("Cloud Lock") == true)
        waitForInteractive(covered.firstMatch)
        XCTAssertFalse(covered.firstMatch.isSelected)
        try captureCalculator("walk-photo-only")
        covered.firstMatch.tap()
        let review = app.navigationBars["Review Selection"]
        let inspect = app.descendants(matching: .any).matching(identifier: "library.delete.reviewLocked").firstMatch
        func reviewMixed() {
            waitForStableControl(trash)
            XCTAssertFalse(reviewLocked.exists)
            XCTAssertTrue(app.staticTexts["2 Snaps Selected"].exists)
            XCTAssertTrue(kept.isSelected && covered.firstMatch.isSelected)
            XCTAssertEqual(kept.label, keptLabel)
            trash.tap()
            XCTAssertTrue(review.waitForExistence(timeout: 6))
            XCTAssertTrue(app.staticTexts["Delete 1 of 2?"].waitForExistence(timeout: 6))
            waitForStableControl(inspect)
            waitForInteractive(move)
            XCTAssertEqual(move.label, "Move 1 to Recently Deleted")
        }
        reviewMixed()
        try captureCalculator("walk-delete-mixed")
        inspect.tap()
        let backToReview = lockedList.buttons.firstMatch
        waitForStableControl(backToReview)
        XCTAssertTrue(observeUI { lockedRows.count == 1 })
        let name = lockedRows.firstMatch.label
        XCTAssertFalse(name.isEmpty)
        XCTAssertTrue(keptLabel.hasPrefix("Photo, " + name + ", "))
        XCTAssertFalse(move.exists && move.isHittable)
        backToReview.tap()
        let cancel = app.buttons["library.delete.cancel"].firstMatch
        waitForStableControl(cancel)
        cancel.tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 8))
        reviewMixed()
        move.tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 8))
        waitForInteractive(app.buttons["1 Snap"].firstMatch)
        assertLibraryTabSelected("Library")
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(kept.label, keptLabel)
        XCTAssertFalse(covered.firstMatch.exists)
        waitForStableControl(kept)
        kept.tap()
        let lockedViewer = app.buttons["media.viewer.reviewLocked"].firstMatch
        let closeViewer = app.buttons["media.viewer.close"].firstMatch
        waitForStableControl(lockedViewer)
        XCTAssertFalse(app.buttons["media.viewer.delete"].firstMatch.exists)
        lockedViewer.tap()
        waitForStableControl(closeLocked)
        XCTAssertTrue(observeUI { lockedRows.count == 1 && lockedRows.firstMatch.label == name })
        XCTAssertFalse(move.exists)
        closeLocked.tap()
        XCTAssertTrue(lockedList.waitForNonExistence(timeout: 8))
        waitForStableControl(closeViewer)
        closeViewer.tap()
        XCTAssertTrue(closeViewer.waitForNonExistence(timeout: 8))
        waitForStableControl(kept)
        XCTAssertEqual(kept.label, keptLabel)
        app.tabBars.firstMatch.buttons["Collections"].tap()
        let deleted = app.buttons.matching(NSPredicate(format: "label == 'Recently Deleted'")).firstMatch
        waitForInteractive(deleted)
        deleted.tap()
        waitForInteractive(app.buttons["recentlyDeleted.sortMenu"].firstMatch)
        waitForInteractive(covered.firstMatch)
        XCTAssertEqual(covered.count, 1)
        XCTAssertFalse(entries.firstMatch.exists)
    }
}
