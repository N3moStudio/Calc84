import XCTest

extension Calc84UITests {
    func testNativeTabsWithReduceMotion() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CALC84_MOTION_QA"] == "1",
                          "Runs in the dedicated Reduce Motion configuration.")
        // This test has its own simulator. Use the real setup UI on first launch.
        openDisposableLibrary()

        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        XCTAssertEqual(app.tabBars.count, 1)
        let library = bar.buttons["Library"]
        let albums = bar.buttons["Albums"]
        let search = bar.buttons["Search"]
        XCTAssertTrue(library.isSelected)
        XCTAssertFalse(albums.isSelected)
        XCTAssertFalse(search.isSelected)

        albums.tap()
        XCTAssertTrue(albums.isSelected)
        XCTAssertFalse(library.isSelected)
        XCTAssertFalse(search.isSelected)
        let recentlyDeleted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Recently Deleted")).firstMatch
        XCTAssertTrue(recentlyDeleted.waitForExistence(timeout: 5))

        try captureCalculator("albums")
        search.tap()
        XCTAssertTrue(search.isSelected)
        XCTAssertFalse(library.isSelected)
        XCTAssertFalse(albums.isSelected)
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

        library.tap()
        XCTAssertTrue(library.isSelected)
        XCTAssertFalse(albums.isSelected)
        XCTAssertFalse(search.isSelected)
        XCTAssertTrue(app.buttons["Add to Library"].isHittable)
    }
}
