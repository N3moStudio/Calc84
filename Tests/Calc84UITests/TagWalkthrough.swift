import XCTest

extension Calc84UITests {
    func testReusableTagsWalkthrough() throws {
        try selectTwoSeededPhotos()
        let photos = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
        let action = app.buttons["library.selection.album"].firstMatch
        let editor = app.navigationBars["Albums & Tags"]
        let field = app.textFields["album.tags.field"].firstMatch
        let save = app.buttons["album.save"]
        let choices = app.buttons["album.choices"]
        let keyboard = app.keyboards.firstMatch

        func tag(_ text: String, current: Bool) -> XCUIElement {
            app.buttons.matching(identifier: current ? "album.tags.remove" : "album.tags.suggestion")
                .matching(NSPredicate(format: "label == %@", text)).firstMatch
        }
        func touch(_ control: XCUIElement, line: UInt = #line) {
            waitForStableControl(control, line: line)
            control.tap()
        }
        func type(_ text: String, in control: XCUIElement, line: UInt = #line) {
            touch(control, line: line)
            XCTAssertTrue(keyboard.waitForExistence(timeout: 6), line: line)
            control.typeText(text + "\n")
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 6), line: line)
        }
        func reopen(_ both: Bool = true, capture: Bool = false) throws {
            XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
            waitForStableControl(app.buttons["library.select"].firstMatch)
            XCTAssertEqual(photos.count, 2)
            let first = photos.element(boundBy: both ? 0 : 1)
            waitForStableControl(first)
            first.press(forDuration: 0.85)
            XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 6))
            if both {
                touch(photos.element(boundBy: 1))
                XCTAssertTrue(app.staticTexts["2 Snaps Selected"].waitForExistence(timeout: 6))
            }
            if capture { try captureCalculator("walk-tag-selection") }
            touch(action)
            XCTAssertTrue(editor.waitForExistence(timeout: 8))
            waitForStableControl(field)
            XCTAssertFalse(save.isEnabled)
        }

        touch(photos.element(boundBy: 1))
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 6))
        XCTAssertEqual(action.label, "Albums & Tags")
        touch(action)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        type("coastal, winter, Lake Trip, travel, friends, skiing, weekend, mountains, sunset", in: field)
        waitForStableControl(tag("lake-trip", current: true))
        XCTAssertEqual(app.buttons.matching(identifier: "album.tags.remove").count, 9)
        touch(save)

        try reopen(false)
        waitForStableControl(tag("winter", current: false))
        XCTAssertFalse(tag("winter", current: true).exists)
        XCTAssertFalse((tag("winter", current: false).value as? String)?.contains("tagged") == true)
        touch(choices)
        type("Ski trip", in: app.textFields["album.name"].firstMatch)
        touch(choices)
        type("family, snow", in: field)
        waitForStableControl(tag("snow", current: true))
        try captureCalculator("walk-tag-suggestions")
        touch(tag("winter", current: false))
        type("LAKE TRIP", in: field)
        waitForStableControl(tag("lake-trip", current: true))
        XCTAssertEqual(app.buttons.matching(identifier: "album.tags.remove").count, 4)
        try captureCalculator("walk-tag-moved")
        touch(tag("winter", current: true))
        waitForStableControl(tag("winter", current: false))
        touch(editor.buttons["Cancel"])

        try reopen(capture: true)
        for label in ["winter", "coastal"] {
            let suggestion = tag(label, current: false)
            waitForStableControl(suggestion)
            XCTAssertEqual(suggestion.value as? String, "1 of 2 tagged")
            suggestion.tap()
            waitForStableControl(tag(label, current: true))
            XCTAssertFalse(suggestion.exists)
        }
        type("LAKE TRIP", in: field)
        waitForStableControl(tag("lake-trip", current: true))
        XCTAssertFalse(tag("lake-trip", current: false).exists)
        type("Lake Trip", in: field)
        XCTAssertEqual(app.buttons.matching(identifier: "album.tags.remove").count, 3)
        touch(choices)
        type("Garden", in: app.textFields["album.name"].firstMatch)
        touch(choices)
        waitForStableControl(save)
        try captureCalculator("walk-tag-bulk")
        save.tap()

        try reopen()
        touch(choices)
        let garden = app.buttons["Garden"]
        waitForStableControl(garden)
        XCTAssertTrue(garden.isSelected)
        XCTAssertEqual(garden.value as? String, "2 of 2 already here")
        touch(choices)
        waitForStableControl(tag("coastal", current: true))
        XCTAssertEqual(tag("winter", current: true).value as? String, "2 of 2 tagged")
        try captureCalculator("walk-tag-options")
        touch(tag("coastal", current: true))
        waitForStableControl(tag("coastal", current: false))
        try captureCalculator("walk-tag-remove")
        touch(save)

        try reopen()
        XCTAssertFalse(tag("coastal", current: true).exists)
        XCTAssertFalse(tag("coastal", current: false).exists)
        XCTAssertTrue(tag("winter", current: true).exists)
        type("work, yard, yellow, zebra, zone", in: field)
        touch(save)
        try reopen()
        touch(tag("zone", current: true))
        touch(app.buttons["album.tags.find"])
        type("zon", in: app.textFields["album.tags.search"].firstMatch)
        waitForStableControl(tag("zone", current: false))
        XCTAssertFalse(tag("winter", current: false).exists)
        try captureCalculator("walk-tag-find")
        touch(editor.buttons["Cancel"])
        try reopen()
        XCTAssertTrue(tag("zone", current: true).exists)
        touch(choices)
        waitForStableControl(garden)
        XCTAssertTrue(garden.isSelected)
        touch(editor.buttons["Cancel"])
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
    }
}
