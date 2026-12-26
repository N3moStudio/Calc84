import XCTest

extension Calc84UITests {
    private func filesNavigation(_ host: XCUIApplication) -> XCUIElement {
        host.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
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

    func saveSamples() {
        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        files.activate()
        let browse = files.tabBars["DOC.browsingModeTabBar"].buttons["Browse"]
        XCTAssertTrue(browse.waitForExistence(timeout: 60))
        browse.tap()
        browse.tap()
        let location = files.staticTexts["On My iPhone"].firstMatch
        XCTAssertTrue(location.waitForExistence(timeout: 30))
        location.tap()
        let title = files.navigationBars.firstMatch.descendants(matching: .any).matching(NSPredicate(
            format: "identifier != 'BackButton' AND (label == 'On My iPhone' OR label BEGINSWITH 'On My iPhone,')")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 30))

        let exporter = XCUIApplication(bundleIdentifier: "studio.n3mo.files-sample-exporter")
        exporter.launch()
        let seed = exporter.buttons["Prepare sample files"]
        XCTAssertTrue(seed.waitForExistence(timeout: 15))
        seed.tap()
        XCTAssertTrue(exporter.staticTexts["Saved six samples to Downloads"].waitForExistence(timeout: 30), exporter.debugDescription)
        exporter.terminate()
    }

    private func selectSample(_ name: String, until destination: XCUIElement) {
        openSampleDownloads(app)
        let cell = fileCell(name, in: app)
        XCTAssertTrue(cell.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(cell.isEnabled)
        capture("files-select-" + name)
        if !cell.isHittable { app.swipeUp() }
        XCTAssertTrue(cell.isHittable)
        cell.tap()
        // Single-file pickers can close on selection. Multi-select pickers
        // enable Open while the selection animation is still in progress.
        // Wait for either dismissal or an actionable Open in this picker.
        let picker = filesNavigation(app)
        let open = app.buttons.matching(NSPredicate(
            format: "label == %@ OR label BEGINSWITH %@", "Open", "Open (")).firstMatch
        let deadline = Date().addingTimeInterval(65)
        var attempts = 0
        var confirmations = 0
        while Date() < deadline && !picker.waitForNonExistence(timeout: 1) {
            // Files can animate the first cell into place while the initial tap lands.
            // Never change a confirmed selection or handle a system alert here.
            if attempts < 3, confirmations == 0, !(open.exists && open.isEnabled),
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
            if confirmations < 2, open.exists, open.isEnabled, open.isHittable,
               !app.alerts.firstMatch.exists,
               confirmations == 0 || (cell.exists && !picker.progressIndicators.firstMatch.exists) {
                open.tap()
                confirmations += 1
                if picker.waitForNonExistence(timeout: 8) { break }
            }
        }
        // The filename alone could also match a cell still visible in Files.
        XCTAssertFalse(picker.exists, "Files still open for \(name) after \(confirmations) confirmations.\n\(app.debugDescription)")
        XCTAssertTrue(destination.waitForExistence(timeout: 85), "Expected Calc84 to handle fixture \(name) after Files closed.\n\(app.debugDescription)")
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
            let key = app.secureTextFields["Backup recovery key"]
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

    func testBackupQueueAndNestedImportsReturnToLibrary() throws {
        saveSamples()
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        enter(""); holdEquals()
        XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 15))
        let restore = app.switches["Start from Existing Backups"].firstMatch
        revealSetup(restore)
        (restore.switches.firstMatch.exists ? restore.switches.firstMatch : restore).tap()
        let sourceKey = app.secureTextFields["Source recovery key or original password"]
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
        add.tap()
        XCTAssertTrue(add.waitForNonExistence(timeout: 5))
        choose("Meadow")
        typeSourceKey("unused-test-key")
        choose("Harbor")
        revealSetup(clear)
        clear.tap()
        XCTAssertTrue(sourceKey.waitForNonExistence(timeout: 5))
        let queued = app.staticTexts["Orchard-sample.calc84backup"].firstMatch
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
            if viaTransfer {
                let albums = app.tabBars.firstMatch.buttons["Albums"]
                albums.tap()
                XCTAssertTrue(albums.isSelected)
            }
            tap("Settings")
            tap("Backups")
            if viaTransfer {
                tap("Transfer to iPhone")
                XCTAssertTrue(app.navigationBars["Transfer to iPhone"].waitForExistence(timeout: 8))
            }
            tap("Import Backup")
            tap("Choose Backup Files")
            let archive = "\(sample)-sample.calc84backup"
            selectSample(archive, until: app.staticTexts[archive])
            let key = app.secureTextFields["Backup recovery key"]
            key.tap()
            key.typeText("orchard-rain-test-key")
            tap("Review Backup")
            let apply = app.buttons["backup.apply"]
            XCTAssertTrue(apply.waitForExistence(timeout: 30))
            XCTAssertEqual(apply.label, "Import 1 item")
            XCTAssertTrue(apply.isEnabled && apply.isHittable)
            if viaTransfer { try captureCalculator("overlap-review") }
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
            XCTAssertFalse(app.navigationBars["Transfer to iPhone"].exists)
            let added = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", "\(sample).txt")).firstMatch
            XCTAssertTrue(added.waitForExistence(timeout: 10))
            XCTAssertTrue(orchard.exists)
            if viaTransfer { try captureCalculator("overlap-library") }
        }
        app.terminate(); app.launch()
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["3 Snaps"].waitForExistence(timeout: 15))
        XCTAssertTrue(orchard.exists)
    }
}
