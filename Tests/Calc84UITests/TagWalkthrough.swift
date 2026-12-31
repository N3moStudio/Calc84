import XCTest

extension Calc84UITests {
    /// Use only the two disposable imports. Removing a shared tag must keep
    /// the other tag and the album membership on both originals.
    func testReusableTagsWalkthrough() throws {
        try selectTwoSeededPhotos()
        let photos = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
        let albumAction = app.buttons["library.selection.album"].firstMatch
        let editor = app.navigationBars["Albums & Tags"]
        let field = app.textFields["album.tags.field"].firstMatch
        let coastal = app.buttons.matching(NSPredicate(format: "label == %@", "coastal")).firstMatch
        let winter = app.buttons.matching(NSPredicate(format: "label == %@", "winter")).firstMatch

        func ready(_ control: XCUIElement, line: UInt = #line) {
            let deadline = ProcessInfo.processInfo.systemUptime + 8
            repeat {
                if control.exists && control.isEnabled && control.isHittable { return }
                Thread.sleep(forTimeInterval: 0.15)
            } while ProcessInfo.processInfo.systemUptime < deadline
            let exists = control.exists
            print("QA_TARGET line=\(line) exists=\(exists) enabled=\(exists && control.isEnabled) hit=\(exists && control.isHittable)")
            XCTFail("Editor control did not become available", line: line)
        }
        func enterText(_ text: String, in control: XCUIElement) {
            ready(control)
            control.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            control.typeText(text + "\n")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertTrue((control.value as? String) == text)
        }
        func switchMode(_ title: String, line: UInt = #line) {
            let segment = app.segmentedControls.firstMatch.buttons[title]
            let confirmation = editor.buttons[title]
            waitForStableControl(segment, line: line)
            XCTAssertFalse(segment.isSelected, line: line)
            segment.tap()
            // The form and its navigation bar are updated independently. A
            // disabled action must still have the correct accessible name.
            guard observeUI(timeout: 8, {
                segment.exists && segment.isSelected && confirmation.exists
            }) else {
                let selected = segment.exists && segment.isSelected
                print("QA_TAG_SWITCH line=\(line) selected=\(selected) confirmation=\(confirmation.exists)")
                return XCTFail("Mode and confirmation did not change together", line: line)
            }
        }
        func checkUnchanged(_ action: String, _ explanation: String, line: UInt = #line) {
            let note = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS %@", explanation)).firstMatch
            XCTAssertTrue(note.waitForExistence(timeout: 5), line: line)
            let button = editor.buttons[action]
            XCTAssertTrue(button.exists, line: line)
            XCTAssertFalse(button.isEnabled, line: line)
        }
        func expandTags(line: UInt = #line) {
            // The navigation bar appears before the form. Resolve this
            // presentation's controls only once the form accepts input.
            ready(app.textFields["album.name"].firstMatch, line: line)
            let tags = app.buttons["album.tags"]
            ready(tags, line: line)
            XCTAssertFalse(field.exists, line: line)
            tags.tap()
            ready(field, line: line)
        }
        func reopenForBoth(expectAlbum: Bool = true, checkExistingAlbum: Bool = false, line: UInt = #line) throws {
            XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
            ready(app.buttons["library.select"].firstMatch)
            let first = photos.element(boundBy: 0)
            let second = photos.element(boundBy: 1)
            ready(first)
            ready(second)
            XCTAssertEqual(photos.count, 2)
            first.press(forDuration: 0.85)
            XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 6))
            second.tap()
            XCTAssertTrue(app.staticTexts["2 Snaps Selected"].waitForExistence(timeout: 6))
            ready(albumAction)
            if !expectAlbum { try captureCalculator("walk-tag-selection") }
            albumAction.tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 6))
            if !expectAlbum { return }
            // Check membership before expanding the disclosure pushes the album down.
            let album = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Garden")).firstMatch
            XCTAssertTrue(album.waitForExistence(timeout: 6))
            let count = "2 of 2 already here"
            XCTAssertTrue(album.label.contains(count) || (album.value as? String)?.contains(count) == true)
            XCTAssertFalse(album.isSelected)
            if checkExistingAlbum {
                ready(album, line: line)
                album.tap()
                checkUnchanged("Add", "Every selected snap is already in this album.", line: line)
                XCTAssertTrue(album.isSelected, line: line)
                album.tap()
                XCTAssertFalse(album.isSelected, line: line)
                XCTAssertFalse(editor.buttons["Add"].isEnabled, line: line)
            }
            expandTags(line: line)
            ready(winter, line: line)
            XCTAssertTrue((winter.value as? String) == "2 of 2 tagged")
        }

        // Give one photo two labels, then apply those existing labels and
        // an album to both originals without retyping either tag.
        photos.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 6))
        ready(albumAction)
        XCTAssertTrue(albumAction.label == "Add to Album")
        albumAction.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        expandTags()
        enterText("coastal, winter", in: field)
        ready(editor.buttons["Add"])
        editor.buttons["Add"].tap()

        // The other photo has no tags of its own. These suggestions must
        // come from the visible library, even when nothing is shared yet.
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        ready(app.buttons["library.select"].firstMatch)
        let other = photos.element(boundBy: 1)
        ready(other)
        other.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 6))
        ready(albumAction)
        albumAction.tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 6))
        expandTags()
        for tag in [coastal, winter] {
            ready(tag)
            XCTAssertFalse(tag.isSelected)
            XCTAssertFalse((tag.value as? String)?.contains("tagged") == true)
        }
        XCTAssertFalse(editor.buttons["Add"].isEnabled)
        try captureCalculator("walk-tag-suggestions")
        editor.buttons["Cancel"].tap()

        try reopenForBoth(expectAlbum: false)
        enterText("Garden", in: app.textFields["album.name"].firstMatch)
        expandTags()
        ready(coastal)
        ready(winter)
        for tag in [coastal, winter] {
            XCTAssertEqual(tag.value as? String, "1 of 2 tagged")
            tag.tap()
            XCTAssertTrue(tag.isSelected)
        }
        switchMode("Remove")
        XCTAssertFalse(editor.buttons["Remove"].isEnabled)
        XCTAssertFalse(coastal.isSelected || winter.isSelected)
        // A missing album cannot be removed. Its name must stay out of Add.
        enterText("Orchard", in: app.textFields["album.name"].firstMatch)
        checkUnchanged("Remove", "No selected snaps are in this album.")
        switchMode("Add")
        ready(coastal)
        XCTAssertTrue(coastal.isSelected && winter.isSelected)
        XCTAssertEqual(app.textFields["album.name"].firstMatch.value as? String, "Garden")
        try captureCalculator("walk-tag-bulk")
        ready(editor.buttons["Add"])
        editor.buttons["Add"].tap()

        try reopenForBoth(checkExistingAlbum: true)
        ready(coastal)
        XCTAssertTrue((coastal.value as? String) == "2 of 2 tagged")
        XCTAssertFalse(editor.buttons["Add"].isEnabled)
        try captureCalculator("walk-tag-options")
        switchMode("Remove")
        let confirm = editor.buttons["Remove"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(confirm.isEnabled)
        ready(coastal)
        coastal.tap()
        ready(confirm)
        XCTAssertTrue(coastal.isSelected)
        XCTAssertFalse(winter.isSelected)
        try captureCalculator("walk-tag-remove")
        confirm.tap()

        try reopenForBoth()
        XCTAssertFalse(coastal.exists)

        // A sixth label falls beyond the initial five shown. Find it by a
        // partial search, check it, and cancel without modifying either photo.
        enterText("work, yard, yellow, zebra, zone", in: field)
        ready(editor.buttons["Add"])
        editor.buttons["Add"].tap()
        try reopenForBoth()
        let search = app.textFields["album.tags.search"].firstMatch
        let zone = app.buttons.matching(NSPredicate(format: "label == %@", "zone")).firstMatch
        ready(search)
        XCTAssertFalse(zone.exists)
        enterText("zon", in: search)
        ready(zone)
        XCTAssertFalse(winter.exists)
        XCTAssertEqual(zone.value as? String, "2 of 2 tagged")
        zone.tap()
        checkUnchanged("Add", "Every selected snap already has this tag.")
        XCTAssertTrue(zone.isSelected)
        try captureCalculator("walk-tag-find")
        // A new label alongside that duplicate immediately makes Add useful.
        enterText("harbor", in: field)
        ready(editor.buttons["Add"])
        XCTAssertTrue(zone.isSelected)
        switchMode("Remove")
        enterText("harbor", in: field)
        checkUnchanged("Remove", "No selected snaps have this tag.")
        ready(winter)
        winter.tap()
        ready(editor.buttons["Remove"])
        XCTAssertTrue(winter.isSelected)
        editor.buttons["Cancel"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 6))
        ready(app.buttons["library.select"].firstMatch)
    }
}
