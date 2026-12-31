import XCTest

extension Calc84UITests {
    #if targetEnvironment(simulator)
    /// The preference file alone can report an enabled value while UIKit
    /// continues to use translucent materials. Use Settings on the QA device.
    private func enableReduceTransparencyOnReviewSimulator() throws {
        let env = ProcessInfo.processInfo.environment
        guard let expected = env["CALC84_REVIEW_DEVICE"], UUID(uuidString: expected) != nil,
              env["SIMULATOR_UDID"] == expected else {
            throw XCTSkip("Requires the disposable review simulator.")
        }
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        defer { settings.terminate() }
        func revealSetting(_ item: XCUIElement, label: String) -> Bool {
            // Settings can use a short navigation title or a large title
            // outside the bar. Require the destination control itself.
            _ = item.waitForExistence(timeout: 3)
            for step in 0...6 {
                if item.exists, item.isHittable, item.isEnabled {
                    print("QA_ACCESS ready " + label)
                    return true
                }
                if step < 6 { settings.swipeUp() }
            }
            XCTFail("Missing accessible Settings control " + label)
            return false
        }
        XCTAssertTrue(settings.navigationBars.firstMatch.waitForExistence(timeout: 8))
        for name in ["Accessibility", "Display & Text Size"] {
            let names = NSPredicate(format: "label ==[c] %@", name)
            let item = settings.descendants(matching: .any).matching(names).firstMatch
            guard revealSetting(item, label: name) else { return }
            item.tap()
        }
        let name = "Reduce Transparency"
        let label = NSPredicate(format: "label BEGINSWITH[c] %@", name)
        let named = settings.switches.matching(label).firstMatch
        let cell = settings.cells.containing(label).firstMatch
        // Some Settings builds put the label on the row and give the
        // switch inside it only a value. Never tap an unrelated switch.
        _ = settings.switches.firstMatch.waitForExistence(timeout: 6)
        let row = named.exists ? named : cell.switches.firstMatch
        guard revealSetting(row, label: name) else { return }
        let toggle = row.switches.firstMatch.exists ? row.switches.firstMatch : row
        if toggle.value as? String == "0" { toggle.tap() }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        XCTAssertEqual(toggle.value as? String, "1")
    }
    #endif

    func testNativeTabsWithReduceMotion() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CALC84_MOTION_QA"] == "1",
                          "Runs in the dedicated Reduce Motion configuration.")
        #if targetEnvironment(simulator)
        try enableReduceTransparencyOnReviewSimulator()
        #endif
        // This test has its own simulator. Use the real setup UI on first launch.
        openDisposableLibrary()

        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        XCTAssertEqual(app.tabBars.count, 1)
        let library = bar.buttons["Library"]
        let collections = bar.buttons["Collections"]
        let search = librarySearchTab
        assertLibraryTabSelected("Library")
        XCTAssertFalse(collections.frame.intersects(search.frame))

        collections.tap()
        assertLibraryTabSelected("Collections")
        let recentlyDeleted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Recently Deleted")).firstMatch
        XCTAssertTrue(recentlyDeleted.waitForExistence(timeout: 5))

        try captureCalculator("collections")
        let settings = app.buttons["collections.settings"].firstMatch
        let create = app.buttons["collections.add"].firstMatch
        waitForInteractive(settings)
        XCTAssertFalse(create.exists)
        XCTAssertFalse(app.buttons["Duplicates"].exists)
        XCTAssertFalse(app.buttons["album.smart.large"].exists)
        for label in ["Favorites", "Hidden", "Recently Deleted"] {
            let shortcut = app.buttons[label].firstMatch
            XCTAssertTrue(shortcut.isHittable, label)
            XCTAssertGreaterThanOrEqual(shortcut.frame.height, 43.9, label)
        }
        app.buttons["Favorites"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No Favs Yet"].waitForExistence(timeout: 8))
        collections.tap()
        XCTAssertTrue(recentlyDeleted.waitForExistence(timeout: 8))
        app.buttons["Hidden"].firstMatch.tap()
        let hidden = app.navigationBars["Hidden"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["No Hidden Items"].waitForExistence(timeout: 8))
        let show = app.buttons["preview.temporary"].firstMatch
        XCTAssertTrue(show.exists)
        XCTAssertFalse(show.isEnabled)
        XCTAssertFalse(app.segmentedControls.buttons["Visible"].exists)
        XCTAssertFalse(hidden.buttons["Done"].exists)
        hidden.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(hidden.waitForNonExistence(timeout: 8))

        let directory = app.descendants(matching: .any).matching(identifier: "album.seeAll").firstMatch
        waitForInteractive(directory)
        XCTAssertEqual(directory.label, "Albums & Folders")
        directory.tap()
        let albums = app.navigationBars["Albums"]
        XCTAssertTrue(albums.waitForExistence(timeout: 8))
        XCTAssertFalse(albums.buttons["Done"].exists)
        waitForInteractive(create)
        create.tap()
        let addAlbum = app.buttons["New Album"].firstMatch
        waitForInteractive(addAlbum)
        XCTAssertTrue(app.buttons["New Folder"].firstMatch.isHittable)
        addAlbum.tap()
        let draft = app.navigationBars["New Album"]
        XCTAssertTrue(draft.waitForExistence(timeout: 8))
        XCTAssertFalse(draft.buttons["Create"].isEnabled)
        draft.buttons["Cancel"].tap()
        XCTAssertTrue(draft.waitForNonExistence(timeout: 8))
        waitForInteractive(albums.buttons.element(boundBy: 0))
        albums.buttons.element(boundBy: 0).tap()
        waitForInteractive(settings)
        XCTAssertFalse(create.exists)

        search.tap()
        assertLibraryTabSelected("Search")
        let searchField = app.textFields.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR placeholderValue BEGINSWITH %@", "Search names, albums", "Search names, albums"
        )).firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        if app.keyboards.firstMatch.exists {
            // Do not record a keyboard or any suggestion bar. Exercise search
            // with the empty field and only authenticate its tab state.
            XCTAssertTrue(search.isSelected)
        } else {
            try captureCalculator("search")
        }

        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(recentlyDeleted.waitForExistence(timeout: 8))
        assertLibraryTabSelected("Collections")
        library.tap()
        assertLibraryTabSelected("Library")
        XCTAssertTrue(app.buttons["Add to Library"].isHittable)
    }
}
