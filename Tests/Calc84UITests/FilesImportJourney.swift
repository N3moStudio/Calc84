import XCTest

extension Calc84UITests {
    private func filesNavigation(_ host: XCUIApplication) -> XCUIElement {
        host.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
    }

    func openProviderRoot(_ files: XCUIApplication, from browse: XCUIElement) -> XCUIElement {
        XCTAssertTrue(browse.waitForExistence(timeout: 60))
        browse.tap()
        browse.tap()
        let location = files.staticTexts["On My iPhone"].firstMatch
        XCTAssertTrue(location.waitForExistence(timeout: 30))
        location.tap()
        return files.navigationBars.firstMatch.descendants(matching: .any).matching(NSPredicate(
            format: "identifier != 'BackButton' AND (label == 'On My iPhone' OR label BEGINSWITH 'On My iPhone,')")).firstMatch
    }

    private func openLocalRoot(_ host: XCUIApplication) {
        let bar = filesNavigation(host)
        XCTAssertTrue(bar.waitForExistence(timeout: 30), host.debugDescription)
        let title = bar.descendants(matching: .any).matching(NSPredicate(
            format: "identifier != 'BackButton' AND (label == 'On My iPhone' OR label BEGINSWITH 'On My iPhone,')")).firstMatch
        if title.waitForExistence(timeout: 2) { return }
        let back = bar.buttons["BackButton"]
        if back.exists && back.label == "On My iPhone" { back.tap() }
        if title.waitForExistence(timeout: 2) { return }
        let browse = host.tabBars["DOC.browsingModeTabBar"].buttons["Browse"]
        if browse.exists && browse.isHittable { browse.tap(); browse.tap() }
        else if back.exists { back.tap() }
        let local = host.staticTexts["On My iPhone"].firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 15), host.debugDescription)
        let row = host.cells.containing(.staticText, identifier: "On My iPhone").firstMatch
        if row.exists { row.tap() } else { local.tap() }
        XCTAssertTrue(title.waitForExistence(timeout: 15), host.debugDescription)
    }

    private func fileCell(_ name: String, in host: XCUIApplication) -> XCUIElement {
        let stem = (name as NSString).deletingPathExtension
        return host.cells.matching(NSPredicate(format: "label BEGINSWITH %@ OR label == %@ OR label BEGINSWITH %@",
                                               name, stem, stem + ",")).firstMatch
    }

    private func openSampleDownloads(_ host: XCUIApplication) {
        let bar = filesNavigation(host)
        XCTAssertTrue(bar.waitForExistence(timeout: 30), host.debugDescription)
        func title(_ name: String) -> XCUIElement {
            bar.descendants(matching: .any).matching(NSPredicate(
                format: "identifier != 'BackButton' AND (label == %@ OR label BEGINSWITH %@)", name, name + ",")).firstMatch
        }
        if title("Downloads").waitForExistence(timeout: 3) { return }
        if !title("Calc84 Samples").exists {
            openLocalRoot(host)
            let samples = fileCell("Calc84 Samples", in: host)
            XCTAssertTrue(samples.waitForExistence(timeout: 25), host.debugDescription)
            samples.tap()
        }
        let folder = fileCell("Downloads", in: host)
        XCTAssertTrue(folder.waitForExistence(timeout: 15), host.debugDescription)
        folder.tap()
        XCTAssertTrue(title("Downloads").waitForExistence(timeout: 15), host.debugDescription)
    }

    func saveSamples(includeVacation: Bool = false) {
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        files.activate()
        let browse = files.tabBars["DOC.browsingModeTabBar"].buttons["Browse"]
        let title = openProviderRoot(files, from: browse)
        XCTAssertTrue(title.waitForExistence(timeout: 30))

        let exporter = XCUIApplication(bundleIdentifier: "studio.n3mo.files-sample-exporter")
        if includeVacation { exporter.launchArguments.append("--include-vacation") }
        exporter.launch()
        let seed = exporter.buttons["Prepare sample files"]
        XCTAssertTrue(seed.waitForExistence(timeout: 15))
        seed.tap()
        let saved = includeVacation ? "Saved seven samples to Downloads" : "Saved six samples to Downloads"
        XCTAssertTrue(exporter.staticTexts[saved].waitForExistence(timeout: 30), exporter.debugDescription)
        exporter.terminate()
    }

    private func selectSample(_ name: String, until destination: XCUIElement, line: UInt = #line) {
        openSampleDownloads(app)
        let cell = fileCell(name, in: app)
        XCTAssertTrue(cell.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(cell.isEnabled)
        capture("files-select-" + name)
        let picker = filesNavigation(app)
        tapSettledSample(cell, in: picker, line: line)

        // Single-file pickers may dismiss immediately. For multi-selection
        // prefer an actionable Open in Files over a hidden first match.
        let label = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "Open", "Open (")
        let deadline = Date().addingTimeInterval(65)
        var attempts = 0
        var confirmations = 0
        while Date() < deadline && !picker.waitForNonExistence(timeout: 1) {
            // Files can animate the first cell into place while the initial tap lands.
            // Never change a confirmed selection or handle a system alert here.
            if attempts < 3, confirmations == 0, !app.buttons.matching(label).allElementsBoundByIndex.contains(where: { $0.isEnabled }),
               cell.exists, cell.isHittable, !cell.isSelected, !app.alerts.firstMatch.exists,
               !picker.progressIndicators.firstMatch.exists {
                if attempts == 1 {
                    cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27)).tap()
                } else if attempts == 2 && cell.images.firstMatch.exists && cell.images.firstMatch.isHittable {
                    cell.images.firstMatch.tap()
                }
                attempts += 1
            }
            // Retry a missed tap once, only if the same disposable file is
            // still in the picker and the Open button is still actionable.
            if confirmations < 2, picker.exists, cell.exists, let open = openFilesButton(in: picker, matching: label),
               !app.alerts.firstMatch.exists,
               confirmations == 0 || (cell.exists && !picker.progressIndicators.firstMatch.exists) {
                open.tap()
                confirmations += 1
                if picker.waitForNonExistence(timeout: 8) { break }
            }
        }
        // The filename alone could also match a cell still visible in Files.
        if picker.exists {
            let selected = cell.exists && cell.isSelected
            print("QA_FILES line=\(line) selected=\(selected) confirmations=\(confirmations) alert=\(app.alerts.firstMatch.exists)")
        }
        XCTAssertFalse(picker.exists, "Files did not dismiss after sample selection", line: line)
        XCTAssertTrue(destination.waitForExistence(timeout: 85), "Calc84 did not handle the selection", line: line)
    }

    private func openFilesButton(in picker: XCUIElement, matching label: NSPredicate) -> XCUIElement? {
        for buttons in [picker.buttons, app.buttons] {
            let matches = buttons.matching(label).allElementsBoundByIndex
            if let button = matches.first(where: { $0.isEnabled && $0.isHittable }) {
                return button
            }
        }
        return nil
    }

    private func tapSettledSample(_ cell: XCUIElement, in picker: XCUIElement, attempt: Int = 0,
                                  line: UInt = #line, stillNeeded: () -> Bool = { true }) {
        // Files can reflow as previews arrive. Let the named cell settle
        // clear of the navigation bar before selecting it.
        if !cell.isHittable && !observeUI(timeout: 1.5, { cell.exists && cell.isHittable }) {
            app.swipeUp()
        }
        var previous = CGRect.zero
        // One accessibility snapshot can itself take several seconds. Require
        // two observations, with a fresh pair if the provider changes its grid.
        let settled = observeUI(timeout: 15, minimumSamples: 2) {
            guard picker.exists, cell.exists, cell.isHittable, cell.isEnabled,
                  !picker.progressIndicators.firstMatch.exists else {
                previous = .zero
                return false
            }
            let rect = cell.frame
            let valid = !rect.isEmpty && rect.midY > picker.frame.maxY
            guard valid else { previous = .zero; return false }
            defer { previous = rect }
            return rect == previous
        }
        guard stillNeeded() else { return }
        guard settled else { return XCTFail("The sample did not settle in Files", line: line) }
        if attempt == 1 {
            // Hit the document icon, clear of the label in grid view.
            cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.27)).tap()
        } else if attempt == 2 {
            cell.tap()
        } else {
            cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    /// Pick one or two named files in one trip. The caller checks which
    /// logical archives reached Calc84 before entering any credentials.
    func selectBackupSamples(_ names: [String] = ["Family.calc84backup", "School.calc84backup"],
                             atRoot: Bool = false, line: UInt = #line) {
        guard (1...2).contains(names.count), Set(names).count == names.count else {
            return XCTFail("Expected one or two distinct sample names")
        }
        if atRoot { openLocalRoot(app) } else { openSampleDownloads(app) }
        let picker = filesNavigation(app)
        let label = NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "Open", "Open (")
        let samples = names.map { fileCell($0, in: app) }
        // Some versions expose a count, some expose selected cells, others
        // only expose an enabled Open. Never toggle a selection on a guess.
        func selectedCount(_ open: XCUIElement) -> Int? {
            let title = open.label
            if title.hasPrefix("Open (") {
                return Int(title.dropFirst(6).prefix(while: { $0.isNumber }))
            }
            let selected = samples.filter { $0.exists && $0.isSelected }.count
            return selected == 0 ? nil : selected
        }
        func ready(_ count: Int) -> Bool {
            guard picker.exists, !app.alerts.firstMatch.exists,
                  !picker.progressIndicators.firstMatch.exists,
                  let open = openFilesButton(in: picker, matching: label) else { return false }
            return selectedCount(open).map { $0 == count } ?? true
        }
        func canRetry(_ cell: XCUIElement, after index: Int) -> Bool {
            guard picker.exists, !app.alerts.firstMatch.exists, !picker.progressIndicators.firstMatch.exists,
                  cell.exists, cell.isEnabled, cell.isHittable, !cell.isSelected else { return false }
            if index == 0 {
                return !app.buttons.matching(label).allElementsBoundByIndex.contains { $0.isEnabled }
            }
            // Only the first requested file is selected. The prior iteration
            // confirmed it before tapping the second, even on a count-only OS.
            guard let open = openFilesButton(in: picker, matching: label) else { return false }
            return selectedCount(open) == index
        }
        for (index, cell) in samples.enumerated() {
            guard cell.waitForExistence(timeout: 15) else { return XCTFail("Sample missing in Files", line: line) }
            tapSettledSample(cell, in: picker, line: line)
            let count = index + 1
            for attempt in 1...2 {
                if observeUI(timeout: 5, { ready(count) }) { break }
                guard canRetry(cell, after: index) else { continue }
                tapSettledSample(cell, in: picker, attempt: attempt, line: line) {
                    canRetry(cell, after: index)
                }
            }
            guard observeUI({ ready(count) }) else {
                let button = openFilesButton(in: picker, matching: label)
                let observed = button.flatMap { selectedCount($0) } ?? -1
                let state = [picker.exists, cell.exists, cell.exists && cell.isSelected, button != nil,
                             app.alerts.firstMatch.exists, picker.progressIndicators.firstMatch.exists]
                    .map { $0 ? "1" : "0" }.joined()
                print("QA_FILE_GROUP line=\(line) step=\(count) observed=\(observed) state=\(state)")
                return XCTFail("Files did not confirm the selected sample count: \(count)", line: line)
            }
        }
        for _ in 0..<2 {
            guard ready(samples.count), let button = openFilesButton(in: picker, matching: label) else { break }
            button.tap()
            if picker.waitForNonExistence(timeout: 8) { return }
        }
        XCTAssertTrue(picker.waitForNonExistence(timeout: 45), "Files did not return the selected sample files", line: line)
    }

    func verifyNativeFilesImport() throws {
        app.terminate()
        app.launchArguments = []
        app.launch()
        enter("963852"); holdEquals()
        let seededPhoto = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "Photo, ")).firstMatch
        XCTAssertTrue(seededPhoto.waitForExistence(timeout: 10), app.debugDescription)
        let originalPhoto = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", seededPhoto.label)).firstMatch
        tap("Add to Library"); tap("From a Backup")
        tap("Choose Backup Files")
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        cancel.tap()
        XCTAssertTrue(app.staticTexts["No file selected."].waitForExistence(timeout: 10))
        tap("Choose Backup Files")
        let invalid = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Couldn’t prepare this backup")).firstMatch
        selectSample("Invalid-sample.calc84backup", until: invalid)
        XCTAssertFalse(app.buttons["Review Backup"].isEnabled)
        tap("Close")
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(originalPhoto.waitForExistence(timeout: 10) && originalPhoto.isHittable, app.debugDescription)

        tap("Add to Library"); tap("From a Backup"); tap("Choose Backup Files")
        selectSample("Invalid-sample.calc84backup", until: invalid)
        XCTAssertFalse(app.buttons["Review Backup"].isEnabled)
        tap("Choose Backup Files")
        selectSample("Orchard-sample.calc84backup", until: app.staticTexts["Orchard-sample.calc84backup"])
        func authenticate() {
            let key = app.secureTextFields["Backup key or file password"]
            waitForInteractive(key)
            key.tap(); key.typeText("orchard-rain-test-key")
            tap("Review Backup")
            XCTAssertTrue(app.staticTexts["Orchard-rain-47.txt"].waitForExistence(timeout: 30), app.debugDescription)
        }
        authenticate()
        capture("files-authenticated-review")
        tap("Cancel Review"); tap("Close")
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(originalPhoto.waitForExistence(timeout: 10) && originalPhoto.isHittable, app.debugDescription)

        // The ordinary Files entrance must also recognize an archive that a
        // provider presents as generic binary data.
        tap("Add to Library"); tap("Import from Files"); tap("Choose Files")
        selectSample("Generic-sample.bin", until: app.staticTexts["Generic-sample.bin"])
        authenticate()
        app.buttons["backup.apply"].tap()
        XCTAssertTrue(app.buttons["View Library"].waitForExistence(timeout: 30), app.debugDescription)
        tap("View Library")
        XCTAssertTrue(app.buttons["2 Snaps"].waitForExistence(timeout: 10), app.debugDescription)
        tap("Add to Library"); tap("Import from Files"); tap("Choose Files")
        selectSample("River-reading-52.txt", until: app.staticTexts["River-reading-52.txt"])
        app.buttons["files.apply"].tap()
        XCTAssertTrue(app.staticTexts["1 file imported"].waitForExistence(timeout: 30), app.debugDescription)
        app.terminate(); app.launch()
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["3 Snaps"].waitForExistence(timeout: 15), app.debugDescription)
        let orchard = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Orchard-rain-47.txt")).firstMatch
        XCTAssertTrue(orchard.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "River-reading-52.txt")).firstMatch.exists)
        capture("files-relaunched-library")
    }

    /// Use a fresh simulator and its local Files provider. The export is the
    /// only Library- file at the root. Never capture the entered password.
    func testFilePasswordExportCheckAndImport() throws {
        openDisposableLibrary()
        try importSeededPhoto()
        tap("Keep Originals")
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10))
        openLibrarySettings(); tap("Backups"); tap("Create Backup")
        XCTAssertTrue(app.navigationBars["Create Backup"].waitForExistence(timeout: 8))
        let save = app.buttons["backup.saveToFiles"]
        let first = app.secureTextFields["backup.password"]
        let second = app.secureTextFields["backup.repeatPassword"]
        XCTAssertFalse(first.exists)
        XCTAssertTrue(save.isEnabled)
        try captureCalculator("file-protection")
        tap("File Password")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        // Keep every secure field out of captures, even when empty.
        XCTAssertTrue(second.exists && !app.keyboards.firstMatch.exists)
        XCTAssertTrue(first.isHittable && second.isHittable)
        XCTAssertFalse(first.frame.intersects(second.frame))
        first.tap(); first.typeText("short")
        second.tap(); second.typeText("short")
        XCTAssertFalse(save.isEnabled)
        tap("Recovery Key")
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertTrue(save.isEnabled)
        tap("File Password")
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        let sample = "violet meadow pond"
        first.tap(); first.typeText(sample)
        second.tap(); second.typeText(sample + "x")
        XCTAssertFalse(save.isEnabled)
        second.typeText(XCUIKeyboardKey.delete.rawValue + "\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
        XCTAssertTrue(save.isEnabled && save.isHittable)
        save.tap()
        let picker = filesNavigation(app)
        XCTAssertTrue(picker.waitForExistence(timeout: 60))
        openLocalRoot(app)
        let confirm = app.buttons["Save"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        XCTAssertTrue(confirm.isHittable && confirm.isEnabled)
        confirm.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 30))
        let saved = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Backup saved. Use Check a Backup with")).firstMatch
        let requiresCheck = app.staticTexts["Files reported a save, but this copy still needs checking."].firstMatch
        let cancelled = app.staticTexts["Save cancelled. No new backup was confirmed."].firstMatch
        let failed = app.staticTexts["Files couldn’t save the backup."].firstMatch
        let dismissed = app.staticTexts["Save not confirmed. If you saved a file, use Check a Backup."].firstMatch
        let outcome = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            saved.exists || requiresCheck.exists || cancelled.exists || failed.exists || dismissed.exists
        }, object: nil)
        let finished = XCTWaiter.wait(for: [outcome], timeout: 30)
        print("QA_EXPORT verified=\(saved.exists) check=\(requiresCheck.exists) cancelled=\(cancelled.exists) locked=\(app.buttons["Equals"].firstMatch.exists && app.buttons["Equals"].firstMatch.isHittable)")
        XCTAssertEqual(finished, .completed)
        XCTAssertFalse(failed.exists)
        XCTAssertFalse(cancelled.exists)
        let missingCallback = dismissed.exists
        if missingCallback { print("QA_EXPORT_NO_CALLBACK") }
        XCTAssertEqual([saved, requiresCheck, dismissed].filter { $0.exists }.count, 1)
        if requiresCheck.exists {
            // A write-only provider response alone cannot pass. Require the
            // warning, then reopen and authenticate the exact exported bytes.
            let warning = NSPredicate(format: "label CONTAINS %@", "Use Check a Backup with this file’s password")
            XCTAssertTrue(app.descendants(matching: .any).matching(warning).firstMatch.exists)
        }
        let selected = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Library-")).firstMatch
        tap("Check a Backup")
        let verify = app.secureTextFields["Recovery key or file password"]
        XCTAssertTrue(verify.waitForExistence(timeout: 8))
        XCTAssertFalse(verify.isEnabled)
        tap("Choose Backup File")
        // Both entrances present the multi-file picker. Confirm that Files
        // selected one document and the app actually received it each time.
        selectBackupSamples(["Library-"], atRoot: true)
        XCTAssertTrue(selected.waitForExistence(timeout: 85))
        let checkedName = selected.label
        XCTAssertTrue(verify.waitForExistence(timeout: 8))
        enterBackupKey(sample, in: "Recovery key or file password")
        tap("Check Backup")
        let proof = app.staticTexts["This file matches your latest Files export. Your library is unchanged."]
        XCTAssertTrue(proof.waitForExistence(timeout: 30))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Recovery test passed")).firstMatch.exists)
        // A file that opens cannot by itself prove the picker delivered its URL.
        // Keep this outcome for a distinct assertion after import and relaunch.
        back()
        tap("Import Backup")
        let key = app.secureTextFields["Backup key or file password"]
        XCTAssertTrue(key.waitForExistence(timeout: 8))
        XCTAssertFalse(key.isEnabled)
        tap("Choose Backup Files")
        selectBackupSamples([checkedName], atRoot: true)
        // Check a Backup uses selectable text. Import uses a SwiftUI Label,
        // which Files can return to as a combined accessibility element.
        // Require the exact checked filename and a usable single-file field.
        let received = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@ OR value == %@", checkedName, checkedName)).firstMatch
        guard observeUI(timeout: 85, { key.exists && key.isEnabled && received.exists }) else {
            let flags = [key.exists, key.exists && key.isEnabled, received.exists,
                         app.buttons["Choose Backup Files"].exists, app.buttons["Equals"].exists,
                         app.staticTexts["No file selected."].exists, app.alerts.firstMatch.exists,
                         app.progressIndicators.firstMatch.exists,
                         app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", checkedName)).firstMatch.exists]
            print("QA_FILE_RETURN state=\(flags.map { $0 ? "1" : "0" }.joined())")
            return XCTFail("Import did not show the verified filename with an enabled password field")
        }
        let review = app.buttons["Review Backup"]
        XCTAssertFalse(review.isEnabled)
        // Use the same keyboard Done action as the multipart import. Wait for
        // the form to settle before tapping once, even on a busy simulator.
        enterBackupKey(sample, in: "Backup key or file password")
        waitForStableControl(review)
        review.tap()
        let apply = app.buttons["backup.apply"]
        guard apply.waitForExistence(timeout: 30) else {
            // Keep field contents, filenames and errors out of the log.
            let inline = app.descendants(matching: .any)["backup.reviewError"].firstMatch
            if inline.exists {
                // Only emit a fixed category for this synthetic test. Never
                // include the underlying error, which can name a Files URL.
                let categories = [
                    "password is incorrect", "incomplete or unsupported",
                    "Free up at least", "already exists", "Unlock your library",
                    "could not be found", "library changed", "this version supports",
                    "permission", "doesn’t exist", "couldn’t be opened", "couldn’t be saved",
                    "no such file", "cancelled", "Use at least 14", "couldn’t be moved"
                ]
                let label = inline.label
                let category = categories.firstIndex { label.localizedCaseInsensitiveContains($0) } ?? categories.count
                let recover = app.buttons["Recover Intact Files"].exists
                print("QA_FILE_ERROR kind=\(category) recover=\(recover)")
            }
            let state = [review.exists && review.isEnabled, app.buttons["Cancel Check"].exists,
                         inline.exists, app.alerts["Couldn’t Add Backup"].exists,
                         app.navigationBars["Review Import"].exists, key.exists,
                         app.buttons["backup.seeMissing"].exists].map { $0 ? "1" : "0" }.joined()
            print("QA_REIMPORT state=\(state)")
            return XCTFail("The verified password backup did not reach duplicate review")
        }
        XCTAssertTrue(app.navigationBars["Review Import"].waitForExistence(timeout: 5))
        XCTAssertFalse(apply.isEnabled)
        let skipRow = app.switches["backup.skip"].firstMatch
        XCTAssertTrue(skipRow.waitForExistence(timeout: 5))
        let skip = skipRow.switches.firstMatch.exists ? skipRow.switches.firstMatch : skipRow
        XCTAssertEqual(skip.value as? String, "1")
        skip.tap()
        XCTAssertEqual(skip.value as? String, "0")
        let incoming = app.buttons.matching(NSPredicate(format: "value == %@", "Not selected")).firstMatch
        XCTAssertTrue(incoming.waitForExistence(timeout: 8))
        XCTAssertTrue(incoming.isEnabled && incoming.isHittable)
        incoming.tap()
        XCTAssertEqual(apply.label, "Import 1 item")
        XCTAssertTrue(apply.isEnabled)
        apply.tap()
        XCTAssertTrue(app.buttons["View Library"].waitForExistence(timeout: 30))
        tap("View Library")
        XCTAssertTrue(app.buttons["2 Snaps"].waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["2 Snaps"].waitForExistence(timeout: 15))
        XCTAssertFalse(missingCallback, "Files closed after Save without delivering the export destination")
    }

    func checkReviewActions(beside primary: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let cancel = app.buttons["backup.cancelReview"].firstMatch
        waitForStableControl(cancel, file: file, line: line)
        XCTAssertEqual(cancel.label, "Cancel Review", file: file, line: line)
        let window = app.windows.firstMatch.frame
        let left = cancel.frame, right = primary.frame
        for frame in [left, right] {
            XCTAssertTrue(window.contains(frame), "Review action clipped", file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.width, 43.9, file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.height, 43.9, file: file, line: line)
        }
        XCTAssertLessThan(left.maxX, right.minX, file: file, line: line)
        XCTAssertEqual(left.midY, right.midY, accuracy: 1, file: file, line: line)
    }

    private func checkHarborOrganization() throws {
        let created = app.staticTexts["backup.created"]
        XCTAssertTrue(created.waitForExistence(timeout: 8))
        XCTAssertTrue(created.label.hasPrefix("Backup created "))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(created.frame))
        let row = app.buttons["backup.organization"]
        let summary = "1 new item · 2 albums · 2 tags"
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        XCTAssertEqual(row.label, "Albums, folders & tags")
        XCTAssertEqual(row.value as? String, summary)
        XCTAssertTrue(row.isHittable)
        checkReviewActions(beside: app.buttons["backup.apply"])
        try captureCalculator("overlap-review")
        row.tap()
        let done = app.buttons["backup.organization.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 8))
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(app.navigationBars["Albums, folders & tags"].exists)

        // Rows expose the count as an accessibility value. Match case exactly
        // so a single tag cannot pass as both "beach" and "Beach".
        let window = app.windows.firstMatch.frame
        @discardableResult func visible(_ name: String, line: UInt = #line) -> XCUIElement {
            let element = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
            XCTAssertTrue(element.exists, "Missing \(name)", line: line)
            let frame = element.frame
            XCTAssertTrue(!frame.isEmpty && window.contains(frame), "Offscreen \(name)", line: line)
            return element
        }
        visible("1 new item")
        let personal = visible("Personal"), garden = visible("Garden")
        let trip = visible("trip"), coast = visible("Coast")
        XCTAssertLessThan(personal.frame.midY, garden.frame.midY)
        XCTAssertLessThan(garden.frame.midY, trip.frame.midY)
        XCTAssertLessThan(trip.frame.midY, coast.frame.midY)
        XCTAssertEqual(garden.value as? String, "1 more item")
        XCTAssertEqual(coast.value as? String, "New album · 1 item")
        for text in ["beach", "Beach", "2 duplicates will be skipped."] { visible(text) }
        try captureCalculator("overlap-organization")

        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Review Import"].waitForExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, summary)
        XCTAssertFalse(app.buttons["View Library"].exists)
    }

    private func reviewSample(_ name: String) {
        tap("Choose Backup Files")
        let archive = "\(name)-sample.calc84backup"
        selectSample(archive, until: app.staticTexts[archive])
        enterBackupKey("orchard-rain-test-key", in: "Backup key or file password")
        let review = app.buttons["Review Backup"]
        waitForStableControl(review)
        review.tap()
    }

    private func document(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@", "File, \(name),")).firstMatch
    }

    private func restoreVacationDetails() throws {
        let meadow = document("Meadow.txt")
        XCTAssertTrue(meadow.waitForExistence(timeout: 8))
        XCTAssertFalse(meadow.label.contains("Protected from deletion"))
        tap("Add to Library")
        tap("From a Backup")
        reviewSample("Vacation")

        let see = app.buttons["backup.seeMissing"]
        let cancel = app.buttons["backup.cancelDetails"]
        let restore = app.buttons["backup.restoreDetails"]
        let library = app.buttons["View Library"]
        func checkReview() {
            XCTAssertTrue(see.waitForExistence(timeout: 30))
            XCTAssertEqual(see.label, "See What’s Missing")
            XCTAssertTrue(see.isEnabled && see.isHittable)
            let row = app.switches["backup.skip"].firstMatch
            let skip = row.switches.firstMatch.exists ? row.switches.firstMatch : row
            XCTAssertEqual(skip.value as? String, "1")
            XCTAssertFalse(library.exists)
        }
        func checkText(_ text: String, line: UInt = #line) {
            let label = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            XCTAssertTrue(label.waitForExistence(timeout: 5), "Missing \(text)", line: line)
        }
        checkReview()
        checkReviewActions(beside: see)
        try captureCalculator("overlap-missing")
        see.tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 8))
        XCTAssertEqual(cancel.label, "Cancel")
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Review Import"].waitForExistence(timeout: 5))
        checkReview()

        // Cancel returns to the same verified batch without another picker
        // or password entry. Only this second confirmation may change it.
        see.tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 8))
        XCTAssertEqual(restore.label, "Restore Details")
        XCTAssertTrue(restore.isEnabled && restore.isHittable)
        checkText("Restore from Backup")
        checkText("No extra copies.")
        checkText("Create Vacation and add 2 items.")
        checkText("Tag 2 items with “sunset”.")
        checkText("Turn on Photo Lock for 1 item.")
        try captureCalculator("overlap-confirm")
        restore.tap()
        XCTAssertTrue(library.waitForExistence(timeout: 30))
        checkText("Details Restored")
        checkText("2 items updated. No extra copies.")
        try captureCalculator("overlap-updated")
        library.tap()
        XCTAssertTrue(app.buttons["3 Snaps"].waitForExistence(timeout: 10))
        XCTAssertTrue(meadow.waitForExistence(timeout: 8))
        XCTAssertTrue(meadow.label.contains("Protected from deletion"))
    }

    private func checkReopenedVacation() throws {
        let orchard = document("Orchard-rain-47.txt"), meadow = document("Meadow.txt")
        let harbor = document("Harbor.txt")
        for file in [orchard, meadow, harbor] { XCTAssertTrue(file.waitForExistence(timeout: 8)) }
        XCTAssertTrue(meadow.label.contains("Protected from deletion"))
        XCTAssertFalse(orchard.label.contains("Protected from deletion"))
        XCTAssertFalse(harbor.label.contains("Protected from deletion"))
        app.buttons["library.select"].firstMatch.tap()
        orchard.tap()
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 5))
        meadow.tap()
        XCTAssertTrue(app.staticTexts["2 Snaps Selected"].waitForExistence(timeout: 5))
        app.buttons["library.selection.album"].tap()
        let editor = app.navigationBars["Albums & Tags"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        waitForStableControl(app.buttons["album.choices"])
        app.buttons["album.choices"].tap()
        let album = app.buttons["Vacation"].firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 6))
        XCTAssertEqual(album.value as? String, "2 of 2 already here")
        XCTAssertEqual(app.buttons["Garden"].firstMatch.value as? String, "1 of 2 already here")
        try captureCalculator("overlap-restored")
        app.buttons["album.choices"].tap()
        let tag = app.buttons.matching(NSPredicate(format: "label == %@", "sunset")).firstMatch
        XCTAssertTrue(tag.waitForExistence(timeout: 6))
        XCTAssertEqual(tag.value as? String, "2 of 2 tagged")
        editor.buttons["Cancel"].tap()
    }

    func testBackupQueueAndNestedImportsReturnToLibrary() throws {
        saveSamples(includeVacation: true)
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        enter(""); holdEquals()
        XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 15))
        let restore = app.switches["Start from Existing Backups"].firstMatch
        revealSetup(restore)
        (restore.switches.firstMatch.exists ? restore.switches.firstMatch : restore).tap()
        let sourceKey = app.secureTextFields["Source recovery key or file password"]
        let add = app.buttons["Add Backup to Setup"]
        let clear = app.buttons["Clear Selection"]
        func choose(_ name: String) {
            let choose = app.buttons["backup.chooseFile"]
            revealSetup(choose, earlier: true)
            XCTAssertFalse(app.staticTexts["Sharing from Files is also available."].exists)
            choose.tap()
            let file = name + "-sample.calc84backup"
            selectSample(file, until: app.staticTexts[file].firstMatch)
            revealSetup(sourceKey)
            XCTAssertTrue(sourceKey.isEnabled)
            revealSetup(add)
            XCTAssertFalse(add.isEnabled)
        }
        func typeSourceKey(_ secret: String) {
            revealSetup(sourceKey, earlier: true)
            sourceKey.tap(); sourceKey.typeText(secret)
            dismissSetupKeyboard()
            revealSetup(add)
            XCTAssertTrue(add.isEnabled)
        }
        choose("Orchard")
        typeSourceKey("orchard-rain-test-key")
        waitForStableControl(add)
        add.tap()
        XCTAssertTrue(observeUI(timeout: 30) { !add.exists || self.app.alerts.firstMatch.exists })
        XCTAssertFalse(app.alerts.firstMatch.exists || add.exists)
        let queued = app.staticTexts["Orchard-sample.calc84backup"].firstMatch
        revealSetup(queued)
        XCTAssertTrue(queued.exists)
        choose("Meadow")
        typeSourceKey("unused-test-key")
        choose("Harbor")
        revealSetup(clear)
        clear.tap()
        XCTAssertTrue(sourceKey.waitForNonExistence(timeout: 5))
        revealSetup(queued)
        XCTAssertTrue(queued.exists)
        createDisposableLibrary(fromBackups: true)
        let orchard = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Orchard-rain-47.txt")).firstMatch
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10))
        XCTAssertTrue(orchard.waitForExistence(timeout: 10))

        // The return action must dismiss the owning sheet through either
        // navigation depth. Each overlapping archive adds just one file.
        for (sample, total) in [("Meadow", 2), ("Harbor", 3)] {
            let viaTransfer = sample == "Harbor"
            openLibrarySettings()
            tap("Backups")
            if viaTransfer {
                tap("Send via AirDrop")
                XCTAssertTrue(app.navigationBars["Send via AirDrop"].waitForExistence(timeout: 8))
            }
            tap("Import Backup")
            reviewSample(sample)
            let apply = app.buttons["backup.apply"]
            XCTAssertTrue(apply.waitForExistence(timeout: 30))
            XCTAssertEqual(apply.label, "Import 1 item")
            XCTAssertTrue(apply.isEnabled && apply.isHittable)
            XCTAssertFalse(app.buttons["backup.seeMissing"].exists)
            if viaTransfer {
                try checkHarborOrganization()
                XCTAssertEqual(apply.label, "Import 1 item")
                XCTAssertTrue(apply.isEnabled && apply.isHittable)
            }
            apply.tap()
            let viewLibrary = app.buttons["View Library"]
            XCTAssertTrue(viewLibrary.waitForExistence(timeout: 30))
            XCTAssertTrue(viewLibrary.isHittable)
            XCTAssertGreaterThanOrEqual(viewLibrary.frame.height, 43.9)
            XCTAssertGreaterThanOrEqual(viewLibrary.frame.width, 43.9)
            if viaTransfer { try captureCalculator("overlap-complete") }
            viewLibrary.tap()
            let count = app.buttons["\(total) Snaps"]
            XCTAssertTrue(count.waitForExistence(timeout: 10))
            XCTAssertTrue(count.isHittable)
            XCTAssertTrue(app.tabBars.firstMatch.buttons["Library"].isSelected)
            XCTAssertFalse(app.navigationBars["Backups"].exists)
            XCTAssertFalse(app.navigationBars["Send via AirDrop"].exists)
            let added = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", "\(sample).txt")).firstMatch
            XCTAssertTrue(added.waitForExistence(timeout: 10))
            XCTAssertTrue(orchard.exists)
            if viaTransfer { try captureCalculator("overlap-library") }
        }
        try restoreVacationDetails()
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        XCTAssertFalse(document("Meadow.txt").exists)
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["3 Snaps"].waitForExistence(timeout: 15))
        XCTAssertTrue(orchard.exists)
        try checkReopenedVacation()
    }
}
