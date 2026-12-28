import XCTest
import UIKit

extension Calc84UITests {
    private func launchReviewCalculator() {
        #if CALC84_REVIEW_B || CALC84_BASELINE
        app.launchArguments += ["-arithen.theme.v1", "glacier"]
        #else
        // The old opt-out must not override the user's current theme.
        app.launchArguments += ["-arithen.theme.v1", "bloom", "-calculator.useThemeColors", "NO"]
        #endif
        launchBasicPortrait()
        enter("128"); tap("Add"); tap("3"); tap("6"); tap("Equals")
    }

    #if !CALC84_BASELINE
    // Keep the full rotation assertion independent of the library and editor.
    func testReviewWideScientific() throws {
        defer { XCUIDevice.shared.orientation = .portrait }
        launchReviewCalculator()
        // Scientific comparison begins
        tap("Calculator mode"); tap("Scientific Calculator")
        XCTAssertTrue(app.buttons["sin"].waitForExistence(timeout: 8))
        try recordReview("review-scientific")
        rotateCalculator(wide: true)
        try captureCalculator("scientific-wide")
        rotateCalculator(wide: false)
        tap("Calculator mode"); tap("Basic Calculator")
        XCTAssertTrue(app.buttons["sin"].waitForNonExistence(timeout: 8))
        // Scientific comparison ends
    }

    /// Run on its own fresh simulator with the single synthetic picker seed.
    /// Keep these captures separate from the matched designs and swipe journey.
    func testLibraryFiltersAndViewer() throws {
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        startReviewLibrary()
        let tabs = app.tabBars.firstMatch
        let library = tabs.buttons["Library"]
        let search = tabs.buttons["Search"]
        let menu = app.buttons["library.filterMenu"].firstMatch
        let filterNames = ["All", "Photos", "Videos", "Favs", "Not in an Album"]
        let noVideos = app.staticTexts["No Videos"]
        let entries = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
        let photo = entries.firstMatch

        var menuFrame: CGRect?
        func selected(_ filter: String = "All", by date: String = "Date Captured",
                      newest: Bool = true, line: UInt = #line) {
            let order = newest ? "newest first" : "oldest first"
            let expected = "\(filter), \(date), \(order)"
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                library.exists && library.isSelected && library.isHittable &&
                menu.exists && menu.isHittable && menu.value as? String == expected
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed, expected, line: line)
            XCTAssertEqual(menu.label, "Filter and Sort", line: line)
            let frame = menu.frame
            if let menuFrame {
                XCTAssertEqual(frame.midX, menuFrame.midX, accuracy: 1, line: line)
                XCTAssertEqual(frame.midY, menuFrame.midY, accuracy: 1, line: line)
            } else { menuFrame = frame }
        }
        func option(_ title: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        }
        func choose(_ title: String, line: UInt = #line) {
            menu.tap()
            let item = option(title)
            XCTAssertTrue(item.waitForExistence(timeout: 5), title, line: line)
            XCTAssertTrue(item.isHittable, title, line: line)
            item.tap()
            XCTAssertTrue(item.waitForNonExistence(timeout: 5), title, line: line)
        }
        func checkPhoto(line: UInt = #line) {
            XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 8), line: line)
            let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                guard photo.exists && photo.isHittable else { return false }
                return !(photo.value as? String ?? "").contains("Loading preview")
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 8), .completed, line: line)
            XCTAssertFalse((photo.value as? String ?? "").contains("Preview unavailable"), line: line)
            XCTAssertEqual(entries.count, 1, line: line)
            XCTAssertFalse(noVideos.exists, line: line)
        }

        XCTAssertTrue(app.staticTexts["Your memories go here"].waitForExistence(timeout: 8))
        selected()
        XCTAssertTrue(app.buttons["0 Snaps"].exists)
        XCTAssertGreaterThanOrEqual(min(menu.frame.width, menu.frame.height), 43.9)
        for title in filterNames { XCTAssertFalse(option(title).exists, title) }
        XCTAssertEqual(entries.count, 0)
        let plus = app.buttons["Add to Library"].firstMatch
        XCTAssertTrue(plus.isHittable)
        XCTAssertEqual(plus.frame.width, 44, accuracy: 1)
        XCTAssertEqual(plus.frame.height, 44, accuracy: 1)
        XCTAssertFalse(app.buttons["library.hidden"].exists)
        try recordReview("review-library-all")

        try importSeededPhoto()
        tap("Keep Originals")
        let snooze = app.buttons["backup.reminder.snooze"]
        XCTAssertTrue(snooze.waitForExistence(timeout: 8))
        XCTAssertTrue(snooze.isHittable)
        snooze.tap()
        XCTAssertTrue(snooze.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["backup.reminder.open"].exists)
        selected()
        checkPhoto()
        let originalLabel = photo.label
        try recordReview("review-library-added")

        choose("Photos")
        selected("Photos")
        checkPhoto()
        choose("Videos")
        selected("Videos")
        XCTAssertTrue(noVideos.waitForExistence(timeout: 6))
        XCTAssertTrue(photo.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["0 Snaps"].exists)
        XCTAssertTrue(app.buttons["Show All Snaps"].isHittable)
        try recordReview("review-library-videos")

        // Reselecting Library pops exactly one filter at a time.
        library.tap()
        selected("Photos")
        checkPhoto()
        library.tap()
        selected()
        checkPhoto()
        choose("Photos")
        selected("Photos")
        choose("Favs")
        selected("Favs")
        XCTAssertTrue(app.staticTexts["No Favs Yet"].waitForExistence(timeout: 6))
        XCTAssertTrue(photo.waitForNonExistence(timeout: 6))
        choose("All")
        selected()
        checkPhoto()
        choose("Not in an Album")
        selected("Not in an Album")
        checkPhoto()
        library.tap()
        selected()
        checkPhoto()

        // A real miss followed by a filename hit proves Search finished its
        // debounced query. PhotoKit can rename the same seed on different OSes.
        choose("Photos")
        selected("Photos")
        let name = try XCTUnwrap(originalLabel.components(separatedBy: ", ").dropFirst().first)
        let token = try XCTUnwrap(name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).first)
        let query = token.prefix(8).lowercased()
        let field = app.textFields.matching(NSPredicate(
            format: "label BEGINSWITH 'Search names, albums' OR placeholderValue BEGINSWITH 'Search names, albums'"
        )).firstMatch
        search.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertTrue(search.isSelected && field.isHittable)
        field.tap()
        field.typeText("no-such-snap\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No Matches"].waitForExistence(timeout: 6))
        XCTAssertTrue(photo.waitForNonExistence(timeout: 5))
        let clear = option("Clear Search")
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        clear.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText(query + "\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, query)
        checkPhoto()
        XCTAssertEqual(photo.label, originalLabel)
        library.tap()
        selected("Photos")
        checkPhoto()
        search.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertTrue(search.isSelected)
        XCTAssertEqual(field.value as? String, query)
        checkPhoto()
        XCTAssertEqual(photo.label, originalLabel)
        library.tap()
        selected("Photos")
        library.tap()
        selected()

        menu.tap()
        let imported = option("Date Imported")
        let newest = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Newest First'")).firstMatch
        XCTAssertTrue(imported.waitForExistence(timeout: 5))
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Jump to Month"].exists)
        for title in filterNames + ["Date Captured", "Date Imported"] {
            XCTAssertTrue(option(title).isHittable, title)
        }
        XCTAssertTrue(newest.isHittable)
        try recordReview("review-library-sort")
        imported.tap()
        XCTAssertTrue(imported.waitForNonExistence(timeout: 5))
        selected(by: "Date Imported")
        choose("Date Captured")
        selected()
        for newestFirst in [false, true] {
            menu.tap()
            XCTAssertTrue(newest.waitForExistence(timeout: 5))
            newest.tap()
            XCTAssertTrue(newest.waitForNonExistence(timeout: 5))
            selected(newest: newestFirst)
        }
        checkPhoto()

        photo.tap()
        let info = app.buttons["media.viewer.details"]
        let close = app.buttons["media.viewer.close"]
        XCTAssertTrue(info.waitForExistence(timeout: 8))
        XCTAssertTrue(info.isHittable && close.isHittable)
        XCTAssertGreaterThanOrEqual(min(info.frame.width, info.frame.height), 43.9)
        info.tap()
        let details = app.navigationBars["Details"]
        XCTAssertTrue(details.waitForExistence(timeout: 8))
        XCTAssertTrue(details.buttons["Done"].isHittable)
        try recordReview("review-library-details")
        let status = app.descendants(matching: .any).matching(identifier: "media.backupStatus").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 6))
        XCTAssertTrue(status.isHittable)
        XCTAssertEqual(status.value as? String, "No verified backup")
        details.buttons["Done"].tap()
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        XCTAssertTrue(info.waitForExistence(timeout: 5))
        XCTAssertTrue(info.isHittable && close.isHittable)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertTrue(info.waitForNonExistence(timeout: 5))
        // Closing the viewer starts UIKit's zoom back to the source thumbnail.
        // Wait for the grid to be usable without tapping anything to reset it.
        checkPhoto()
        selected()
        XCTAssertTrue(photo.label == originalLabel)

        // Two rows in landscape make the real handle scrollable without a
        // test-only entry path or modifying the library outside the app.
        for total in 2...4 {
            try importSeededPhoto()
            tap("Keep Originals")
            XCTAssertTrue(app.buttons["\(total) Snaps"].waitForExistence(timeout: 10))
        }
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        let handle = app.descendants(matching: .any).matching(identifier: "library.monthScrubber").firstMatch
        let window = app.windows.firstMatch
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            window.frame.width > window.frame.height && handle.exists && abs(handle.frame.height - 64) < 1
                && !(handle.value as? String ?? "").isEmpty
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let start = handle.frame
        let touch = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
            dx: start.midX - window.frame.minX, dy: start.midY - window.frame.minY))
        let travel: CGFloat = start.midY < window.frame.midY ? 80 : -80
        touch.press(forDuration: 0.65, thenDragTo: touch.withOffset(CGVector(dx: 0, dy: travel)))
        XCTAssertTrue(handle.waitForExistence(timeout: 5))
        XCTAssertGreaterThan((handle.frame.midY - start.midY) * (travel > 0 ? 1 : -1), 20)
        XCTAssertFalse(app.buttons["library.selection.delete"].exists)
    }
    #endif

    func testReviewScreenshots() throws {
        launchReviewCalculator()
        try recordReview("review-calculator")
        enter("1234567890123"); try recordReview("review-long")
        enter("1"); tap("Divide"); tap("0"); tap("Equals")
        try recordReview("review-error")
        #if CALC84_BASELINE
        app.terminate()
        openDisposableLibrary()
        #else
        startReviewLibrary()
        #endif
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 25))
        #if !CALC84_BASELINE
        let snooze = app.buttons["backup.reminder.snooze"]
        let reminder = app.buttons["backup.reminder.open"]
        XCTAssertFalse(reminder.exists || snooze.exists)
        #endif
        try recordReview("review-empty")
        tap("Settings")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Backups")).firstMatch.waitForExistence(timeout: 12))
        try recordReview("review-settings")
        #if CALC84_BASELINE
        let card = app.buttons.matching(NSPredicate(format:"label CONTAINS %@", "Make it yours")).firstMatch
        #else
        let card = app.buttons["settings.appearance"].firstMatch
        #endif
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        if card.isHittable {
            card.tap()
            XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
            try recordReview("review-appearance")
            back()
        }
        tap("Backups")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format:"label BEGINSWITH %@", "Create Backup")).firstMatch.waitForExistence(timeout: 10))
        try recordReview("review-backup")
        tap("Import Backup")
        XCTAssertTrue(app.buttons["Choose Backup Files"].waitForExistence(timeout: 10))
        try recordReview("review-restore")
        tap("Close")
        tap("Check a Backup")
        XCTAssertTrue(app.buttons["Choose Backup File"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Sharing from Files is also available."].exists)
        try recordReview("review-verify")
        back(); back(); tap("Done")
        tap("Add to Library"); tap("Import from Files")
        XCTAssertTrue(app.buttons["Choose Files"].waitForExistence(timeout: 10))
        try recordReview("review-import")
        tap("Close")
        try importSeededPhoto()
        tap("Keep Originals")
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 15))
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, ")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        #if !CALC84_BASELINE
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        XCTAssertTrue(snooze.isHittable)
        XCTAssertGreaterThanOrEqual(reminder.frame.height, 43.9)
        XCTAssertGreaterThanOrEqual(snooze.frame.width, 43.9)
        XCTAssertFalse(snooze.frame.intersects(reminder.frame))
        #endif
        try recordReview("review-library")
        photo.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 10))
        #if !CALC84_BASELINE
        XCTAssertTrue(reminder.waitForNonExistence(timeout: 5))
        XCTAssertFalse(snooze.exists)
        #endif
        try recordReview("review-selection")
        tap("Cancel")
        #if !CALC84_BASELINE
        XCTAssertTrue(snooze.waitForExistence(timeout: 8))
        XCTAssertTrue(reminder.isHittable)
        XCTAssertGreaterThanOrEqual(snooze.frame.height, 43.9)
        reminder.tap()
        let backups = app.navigationBars["Backups"]
        XCTAssertTrue(backups.waitForExistence(timeout: 8))
        tap("Done")
        XCTAssertTrue(backups.waitForNonExistence(timeout: 5))
        XCTAssertTrue(snooze.waitForExistence(timeout: 5))
        XCTAssertTrue(snooze.isHittable)
        snooze.tap()
        XCTAssertTrue(snooze.waitForNonExistence(timeout: 5))
        XCTAssertFalse(reminder.exists)
        XCTAssertTrue(app.buttons["1 Snap"].exists)
        #endif
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        XCTAssertTrue(app.buttons["Snap Options"].waitForExistence(timeout: 10))
        try recordReview("review-viewer")
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.63))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -110)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(app.navigationBars["Details"].waitForExistence(timeout: 10))
        try recordReview("review-details")
        let editor = app.buttons["media.editMetadata"].firstMatch
        revealDetailsControl(editor)
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Date & Location"].waitForExistence(timeout: 10))
        #if !CALC84_BASELINE
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Seconds'")).firstMatch.exists)
        XCTAssertFalse(app.switches["Store a location"].exists)
        #endif
        try recordReview("review-metadata")
    }

    private func recordReview(_ name: String) throws {
        guard app.state == .runningForeground,
              !app.alerts.firstMatch.exists, !app.keyboards.firstMatch.exists,
              !XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists,
              !app.staticTexts["setup.newRecoveryKey"].exists,
              !app.secureTextFields["New calculator code"].exists,
              !app.secureTextFields["Confirm calculator code"].exists else {
            throw ReviewCaptureError.unexpectedState
        }
        // The restore form is captured before any file or recovery key is supplied.
        for field in app.secureTextFields.allElementsBoundByIndex {
            let value = field.value as? String ?? ""
            guard value.isEmpty || value == field.placeholderValue else {
                throw ReviewCaptureError.unexpectedState
            }
        }
        capture(name)
    }
    private enum ReviewCaptureError: Error { case unexpectedState }
}

// Matched calculator captures
extension Calc84UITests {
    /// The same test is compiled against the unchanged comparison app.
    func testCompactPalettesAndSizing() throws {
        let themes = ["bloom", "glacier", "alpine", "afterhours", "ion", "ember", "porcelain", "blueprint", "sand", "petal"]
        let keys = ["Delete last character", "Clear all", "Percent", "Divide",
                    "7", "8", "9", "Multiply", "4", "5", "6", "Subtract",
                    "1", "2", "3", "Add", "Change sign", "0", ".", "Equals"]
        var reference: [CGRect]?
        for (index, theme) in themes.enumerated() {
            app.launchArguments = ["-arithen.theme.v1", theme, "-personal.studio.interfaceSize.v1", String(index % 7 - 2)]
            if index == 0 {
                launchBasicPortrait()
            } else {
                // Changing theme or size must retain the explicitly selected Basic keypad.
                app.launch()
                XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
                XCTAssertFalse(app.buttons["sin"].exists)
            }
            enter("128"); tap("Add"); tap("3"); tap("6"); tap("Equals")
            let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
            XCTAssertEqual(display.value as? String, "164")
            let buttons = keys.map { app.buttons[$0].firstMatch }
            let frames = buttons.map { $0.frame }
            XCTAssertTrue(buttons.allSatisfy { $0.isHittable })
            XCTAssertTrue(frames.allSatisfy { $0.width >= 44 && $0.height >= 44 })
            for (n, frame) in frames.enumerated() {
                XCTAssertFalse(frames.prefix(n).contains { $0.intersects(frame) })
                #if !CALC84_COMPARISON
                if abs(app.frame.width - 402) <= 1 || abs(app.frame.width - 440) <= 1 {
                    let keyWidth = (app.frame.width - 56) / 4
                    let keyHeight = (keyWidth * 15 / 16).rounded()
                    XCTAssertEqual(frame.width, keyWidth, accuracy: 1)
                    XCTAssertEqual(frame.height, keyHeight, accuracy: 1)
                    XCTAssertEqual(frame.minX, 16 + (keyWidth + 8) * CGFloat(n % 4), accuracy: 1)
                    XCTAssertEqual(frame.minY - frames[0].minY, (keyHeight + 8) * CGFloat(n / 4), accuracy: 1)
                }
                #endif
            }
            #if !CALC84_COMPARISON
            XCTAssertEqual(display.frame.maxX, frames[19].maxX, accuracy: 2)
            #endif
            if let reference { XCTAssertEqual(reference, frames) }
            else { reference = frames }
            try captureCalculator("palette-" + theme)
            if index == 0 {
                tap("History")
                XCTAssertTrue(app.buttons["history.equation"].firstMatch.waitForExistence(timeout: 6))
                XCTAssertTrue(app.buttons["history.copy"].firstMatch.isHittable)
                try captureCalculator("history")
            }
            app.terminate()
        }
    }

    func captureCalculator(_ state: String) throws {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Separate lines identify the blocker in sanitized reports without logging content.
        guard app.state == .runningForeground else { throw CaptureError.interruption }
        guard !app.alerts.firstMatch.exists else { throw CaptureError.interruption }
        guard !system.alerts.firstMatch.exists else { throw CaptureError.interruption }
        guard !app.keyboards.firstMatch.exists else { throw CaptureError.interruption }
        guard !app.secureTextFields.firstMatch.exists else { throw CaptureError.interruption }
        guard !app.staticTexts["setup.newRecoveryKey"].exists else { throw CaptureError.interruption }
        if state.hasSuffix("-wide") {
            guard app.buttons["Equals"].firstMatch.isHittable,
                  state == "basic-wide" || app.buttons["sin"].exists else { throw CaptureError.interruption }
        }
        capture("review-" + state)
    }

    private enum CaptureError: Error { case interruption }
}
