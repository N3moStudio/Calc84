import XCTest

extension Calc84UITests {
    // These credentials match the disposable FilesSampleExporter app only.
    private var familyKey: String { "orchard-family-test" }
    private var schoolKey: String { "orchard-school-test" }

    private func prepareBackupPair(includeParts: Bool = false) {
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        files.activate()
        let browse = files.tabBars["DOC.browsingModeTabBar"].buttons["Browse"]
        let title = openProviderRoot(files, from: browse)
        XCTAssertTrue(title.waitForExistence(timeout: 30))

        let exporter = XCUIApplication(bundleIdentifier: "studio.n3mo.files-sample-exporter")
        if includeParts { exporter.launchArguments.append("--numbered-backup") }
        exporter.launch()
        waitForInteractive(exporter.buttons["Prepare backup pair"])
        exporter.buttons["Prepare backup pair"].tap()
        XCTAssertTrue(exporter.staticTexts["Saved two backups to Downloads"].waitForExistence(timeout: 30))
        exporter.terminate()
    }

    private func checkPairForm() {
        let first = app.secureTextFields["backup.password.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 45))
        waitForInteractive(first)
        let open = app.buttons["backup.openAll"]
        let priority = app.buttons["backup.priority.1"]
        waitForInteractive(priority)
        XCTAssertFalse(first.frame.intersects(priority.frame))
        XCTAssertTrue(app.buttons["backup.addPassword"].isHittable)
        // A system PasteButton can be disabled when the pasteboard is empty.
        // Verify its presence without reading or setting clipboard contents.
        let paste = app.descendants(matching: .any)["backup.pasteList"].firstMatch
        XCTAssertTrue(paste.exists && !paste.frame.isEmpty && app.frame.contains(paste.frame))
        XCTAssertEqual(open.label, "Open 2 Backups")
        XCTAssertFalse(open.isEnabled)
        XCTAssertFalse(app.buttons["backup.apply"].exists)
        XCTAssertFalse(app.buttons["Add Backup to Setup"].exists)
    }

    func enterBackupKey(_ key: String, in id: String) {
        let field = app.secureTextFields[id]
        waitForStableControl(field)
        field.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 8))
        field.typeText(key)
        field.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
    }

    private func openPair(_ first: String, _ second: String) {
        enterBackupKey(first, in: "backup.password.1")
        let add = app.buttons["backup.addPassword"]
        waitForInteractive(add)
        add.tap()
        enterBackupKey(second, in: "backup.password.2")
        let open = app.buttons["backup.openAll"]
        waitForInteractive(open)
        open.tap()
    }

    private func checkPairReady() {
        XCTAssertTrue(app.staticTexts["2 of 2 ready"].waitForExistence(timeout: 60))
        waitForInteractive(app.buttons["backup.reviewAll"])
        XCTAssertFalse(app.buttons["backup.retry"].exists)
        XCTAssertFalse(app.buttons["backup.apply"].exists)
    }

    private func checkPairReview() {
        app.buttons["backup.reviewAll"].tap()
        let apply = app.buttons["backup.apply"]
        XCTAssertTrue(apply.waitForExistence(timeout: 45))
        waitForInteractive(apply)
        XCTAssertEqual(apply.label, "Import 2 items")
        checkReviewActions(beside: apply)
        XCTAssertTrue(app.navigationBars["Review Import"].exists)
        XCTAssertEqual(app.buttons["backup.more"].label, "2 backups")
        for name in ["Picnic.txt", "Timetable.txt"] {
            XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 8))
        }
        XCTAssertFalse(app.buttons["View Library"].exists)
    }

    private func libraryFile(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "File, \(name),")).firstMatch
    }

    private func checkPairInLibraryAfterRelaunch() {
        func checkLibrary() {
            XCTAssertTrue(app.buttons["2 Snaps"].waitForExistence(timeout: 15))
            XCTAssertTrue(libraryFile("Picnic.txt").waitForExistence(timeout: 8))
            XCTAssertTrue(libraryFile("Timetable.txt").waitForExistence(timeout: 8))
        }
        checkLibrary()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        XCTAssertFalse(libraryFile("Picnic.txt").exists)
        XCTAssertFalse(libraryFile("Timetable.txt").exists)
        enter("963852"); holdEquals()
        checkLibrary()
    }

    func testMultipleBackupsCreateLibraryInOneSelection() throws {
        prepareBackupPair()
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        enter(""); holdEquals()
        XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 15))
        let restore = app.switches["Start from Existing Backups"].firstMatch
        revealSetup(restore)
        (restore.switches.firstMatch.exists ? restore.switches.firstMatch : restore).tap()
        let choose = app.buttons["backup.chooseFile"]
        revealSetup(choose)
        XCTAssertEqual(choose.label, "Choose Backup Files")
        choose.tap()
        selectBackupSamples()
        let next = app.buttons["backup.openMultiple"]
        revealSetup(next)
        XCTAssertFalse(app.secureTextFields["Source recovery key or file password"].exists)
        next.tap()
        checkPairForm()
        openPair(familyKey, schoolKey)
        checkPairReady()
        app.buttons["backup.reviewAll"].tap()
        XCTAssertTrue(app.navigationBars["Welcome"].waitForExistence(timeout: 10))
        for name in ["Family", "School"] {
            let queued = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            revealSetup(queued)
        }
        createDisposableLibrary(fromBackups: true)
        checkPairInLibraryAfterRelaunch()
        try captureCalculator("multi-setup-library")
    }

    func testMultipleBackupsRetryThenReviewAndAdd() throws {
        prepareBackupPair()
        openDisposableLibrary()
        tap("Add to Library"); tap("From a Backup"); tap("Choose Backup Files")
        selectBackupSamples()
        checkPairForm()
        app.buttons["backup.priority.1"].tap()
        let choices = [app.buttons["backup.priorityChoice.1"], app.buttons["backup.priorityChoice.2"]]
        for choice in choices { waitForInteractive(choice) }
        guard let family = choices.first(where: { $0.label.hasPrefix("Family") }),
              let school = choices.first(where: { $0.label.hasPrefix("School") }) else {
            return XCTFail("The selected backups could not be assigned separately")
        }
        family.tap()
        XCTAssertTrue(observeUI { family.isSelected && !school.isSelected })
        school.tap()
        XCTAssertTrue(observeUI { family.isSelected && school.isSelected })
        waitForInteractive(app.buttons["Done"].firstMatch)
        try captureCalculator("multi-priority")
        school.tap()
        XCTAssertTrue(observeUI { family.isSelected && !school.isSelected })
        tap("Done")
        let priority = app.buttons["backup.priority.1"]
        waitForInteractive(priority)
        XCTAssertTrue((priority.value as? String)?.contains("Family") == true)
        openPair(familyKey, "unused-credential-test")
        let retry = app.buttons["backup.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["1 of 2 ready"].exists)
        XCTAssertFalse(app.buttons["backup.reviewAll"].exists)
        XCTAssertFalse(app.buttons["backup.apply"].exists)
        XCTAssertFalse(app.secureTextFields["backup.password.1"].exists)
        XCTAssertFalse(retry.isEnabled)
        enterBackupKey(schoolKey, in: "backup.retryPassword")
        waitForInteractive(retry)
        retry.tap()
        checkPairReady()
        try captureCalculator("multi-ready")
        checkPairReview()
        try captureCalculator("multi-review")
        app.buttons["backup.apply"].tap()
        XCTAssertTrue(app.buttons["View Library"].waitForExistence(timeout: 45))
        tap("View Library")
        checkPairInLibraryAfterRelaunch()
        try captureCalculator("multi-library")
    }

    func testMultipleBackupsFromFilesCancelBeforeImport() throws {
        prepareBackupPair(includeParts: true)
        openDisposableLibrary()
        tap("Add to Library"); tap("Import from Files"); tap("Choose Files")
        selectBackupSamples()
        checkPairForm()
        // Skip is local to this review. It must neither import nor change the
        // Files selection when we close the sheet without confirming.
        enterBackupKey(familyKey, in: "backup.password.1")
        let open = app.buttons["backup.openAll"]
        waitForInteractive(open)
        open.tap()
        let skip = app.buttons["backup.skipFile"]
        XCTAssertTrue(skip.waitForExistence(timeout: 60))
        XCTAssertEqual(skip.label, "Skip School")
        waitForInteractive(skip)
        skip.tap()
        waitForInteractive(app.buttons["backup.reviewAll"])
        XCTAssertTrue(app.staticTexts["1 of 1 ready"].exists)
        XCTAssertTrue(app.staticTexts["School was skipped. The file is still in Files."].exists)
        XCTAssertFalse(app.secureTextFields["backup.retryPassword"].exists)
        XCTAssertFalse(app.buttons["backup.apply"].exists)
        tap("Close")
        let reopen = app.buttons["backup.openMultiple"]
        waitForInteractive(reopen)
        reopen.tap()
        checkPairForm()
        // Automatic must work even when keys are entered in reverse order.
        openPair(schoolKey, familyKey)
        checkPairReady()
        checkPairReview()
        try captureCalculator("multi-files-review")
        tap("Cancel Review")
        XCTAssertTrue(app.buttons["backup.apply"].waitForNonExistence(timeout: 10))
        tap("Close")
        XCTAssertTrue(app.navigationBars["Import from Files"].waitForExistence(timeout: 10))
        waitForInteractive(app.buttons["Choose Files"])
        XCTAssertFalse(app.buttons["files.apply"].isEnabled)
        tap("Close")
        XCTAssertTrue(app.buttons["0 Snaps"].waitForExistence(timeout: 10))
        verifyNumberedBackupRetry()
    }

    private func verifyNumberedBackupRetry() {
        // The cancelled pair must not carry over. Choose only Family's outer
        // parts, in reverse order, then supply the missing middle part alone.
        func part(_ ordinal: Int) -> String {
            String(format: "Library %03d of 3 - 84C0FFEE.calc84part", ordinal)
        }
        tap("Add to Library"); tap("From a Backup"); tap("Choose Backup Files")
        selectBackupSamples([part(3), part(1)])
        let missing = app.staticTexts["backup.missingParts"]
        XCTAssertTrue(missing.waitForExistence(timeout: 30))
        XCTAssertEqual(missing.label, "Missing part 2 of 3. Your other selections are still here.")
        let key = app.secureTextFields["Backup key or file password"]
        XCTAssertFalse(key.exists || app.buttons["backup.openMultiple"].exists)
        XCTAssertFalse(app.buttons["Review Backup"].exists || app.buttons["backup.apply"].exists)
        tap("Add Missing Parts")
        selectBackupSamples([part(2)])
        XCTAssertTrue(app.staticTexts["Library · 3 parts"].waitForExistence(timeout: 30))
        XCTAssertFalse(missing.exists || app.buttons["Add Missing Parts"].exists)
        XCTAssertFalse(app.buttons["backup.openMultiple"].exists || app.buttons["backup.openAll"].exists)
        waitForInteractive(key)
        XCTAssertFalse(app.buttons["Review Backup"].isEnabled)
        enterBackupKey(familyKey, in: "Backup key or file password")
        let review = app.buttons["Review Backup"]
        waitForInteractive(review)
        review.tap()
        let apply = app.buttons["backup.apply"]
        guard apply.waitForExistence(timeout: 45) else {
            // Only location markers, never field values, errors or filenames.
            let inline = app.descendants(matching: .any)["backup.reviewError"].firstMatch.exists
            let state = [
                review.exists && review.isEnabled, app.buttons["Cancel Check"].exists,
                inline, app.alerts["Couldn’t Add Backup"].exists,
                app.navigationBars["Review Import"].exists, key.exists,
                app.staticTexts["Library · 3 parts"].exists
            ].map { $0 ? "1" : "0" }.joined()
            print("QA_NUMBERED state=\(state)")
            return XCTFail("The three-part backup did not reach review")
        }
        waitForInteractive(apply)
        XCTAssertEqual(apply.label, "Import 1 item")
        XCTAssertEqual(app.buttons["backup.more"].label, "1 backup")
        XCTAssertTrue(app.staticTexts["Picnic.txt"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Timetable.txt"].exists || app.buttons["View Library"].exists)
        apply.tap()
        XCTAssertTrue(app.buttons["View Library"].waitForExistence(timeout: 45))
        tap("View Library")
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 15))
        XCTAssertTrue(libraryFile("Picnic.txt").waitForExistence(timeout: 8))
        XCTAssertFalse(libraryFile("Timetable.txt").exists)
    }
}
