import XCTest

extension Calc84UITests {
    func testDeletedOrderWalkthrough() throws {
        try selectTwoSeededPhotos()
        let trash = app.buttons["library.selection.delete"]
        XCTAssertTrue(trash.isEnabled && trash.isHittable)
        trash.tap()
        let confirm = app.alerts["Delete 2 Items?"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        XCTAssertTrue(confirm.buttons["Cancel"].isHittable)
        confirm.buttons["Move"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Your memories go here"].waitForExistence(timeout: 8))

        let menu = app.buttons["recentlyDeleted.sortMenu"].firstMatch
        openOrderMenu("Recently Deleted", menu: menu)
        try captureCalculator("walk-deleted-menu")
        let editor = openOrderEditor()
        try captureCalculator("walk-deleted-order")
        editor.buttons["Cancel"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        XCTAssertEqual(menu.value as? String, "Date Captured, newest first")
        menu.tap()
        XCTAssertTrue(app.buttons["Custom Order"].firstMatch.waitForExistence(timeout: 5))
        saveOrderAndRelaunch(openOrderEditor(), menu: menu)
        openOrderMenu("Recently Deleted", menu: menu, restored: true)
        try captureCalculator("walk-deleted-restored")
    }
}
