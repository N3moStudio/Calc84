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
        func revealSetting(_ item: XCUIElement) {
            for _ in 0..<6 {
                if item.exists && item.isHittable { return }
                settings.swipeUp()
            }
            XCTAssertTrue(item.exists && item.isHittable)
        }
        XCTAssertTrue(settings.navigationBars.firstMatch.waitForExistence(timeout: 8))
        for name in ["Accessibility", "Display & Text Size"] {
            let item = settings.staticTexts[name].firstMatch
            revealSetting(item)
            item.tap()
            XCTAssertTrue(settings.navigationBars[name].waitForExistence(timeout: 8))
        }
        let row = settings.switches["Reduce Transparency"].firstMatch
        revealSetting(row)
        let toggle = row.switches.firstMatch.exists ? row.switches.firstMatch : row
        if toggle.value as? String == "0" { toggle.tap() }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == '1'"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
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
