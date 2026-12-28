import XCTest

extension Calc84UITests {
    // Each order journey starts with its own disposable library. A failure in
    // the multi-switch confirmation flow must not mask a grid regression.
    func testHiddenOrderWalkthrough() throws {
        try selectTwoSeededPhotos()
        app.buttons["library.protect"].firstMatch.tap()
        let sheet = app.navigationBars["Protect"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 6))
        try hideSelectedPreviews()
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 6))
        let hidden = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hidden photo'"))
        XCTAssertTrue(hidden.element(boundBy: 1).waitForExistence(timeout: 6))
        tap("Cancel")
        let menu = app.buttons["hidden.sortMenu"].firstMatch
        openOrderMenu("Hidden", menu: menu)
        try captureCalculator("walk-hidden-menu")
        let editor = openOrderEditor()
        for title in ["Hidden photo 1", "Hidden photo 2"] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
        }
        XCTAssertFalse(app.staticTexts["Classic.png"].exists)
        try captureCalculator("walk-hidden-order")
        saveOrderAndRelaunch(editor, menu: menu)
        openOrderMenu("Hidden", menu: menu, restored: true)
        try captureCalculator("walk-hidden-restored")
    }

    private func orderControl(_ button: XCUIElement, value: String? = nil,
                              file: StaticString = #filePath, line: UInt = #line) {
        let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            button.exists && button.isHittable && button.isEnabled &&
            (value == nil || button.value as? String == value)
        }, object: nil)
        let result = XCTWaiter.wait(for: [available], timeout: 10)
        if result != .completed {
            let exists = button.exists
            print("QA_TARGET line=\(line) exists=\(exists) enabled=\(exists && button.isEnabled) hit=\(exists && button.isHittable)")
        }
        XCTAssertEqual(result, .completed, file: file, line: line)
    }

    func openOrderMenu(_ name: String, menu: XCUIElement, restored: Bool = false) {
        let library = app.buttons["library.filterMenu"].firstMatch
        orderControl(library, value: "All, Date Captured, newest first")
        let collections = app.tabBars.firstMatch.buttons["Collections"]
        orderControl(collections)
        collections.tap()
        let shortcut = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        orderControl(shortcut)
        shortcut.tap()
        orderControl(menu, value: restored ? "Custom Order" : "Date Captured, newest first")
        XCTAssertGreaterThanOrEqual(min(menu.frame.width, menu.frame.height), 43.9)
        menu.tap()
        for label in ["Date Imported", "Date Captured", "Newest First", "Oldest First", "Custom Order"] {
            orderControl(app.buttons[label].firstMatch)
        }
        if restored { orderControl(app.buttons["Reorder Snaps"].firstMatch) }
    }

    func openOrderEditor() -> XCUIElement {
        app.buttons["Custom Order"].firstMatch.tap()
        let editor = app.navigationBars["Custom Order"]
        orderControl(editor.buttons["Save"])
        orderControl(editor.buttons["Cancel"])
        return editor
    }

    func saveOrderAndRelaunch(_ editor: XCUIElement, menu: XCUIElement) {
        editor.buttons["Save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        orderControl(menu, value: "Custom Order")
        app.terminate()
        app.launch()
        orderControl(app.buttons["Equals"])
        enter("963852"); holdEquals()
    }
}
