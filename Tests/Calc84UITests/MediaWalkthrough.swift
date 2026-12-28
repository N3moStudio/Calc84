import XCTest

extension Calc84UITests {
    /// A fresh disposable simulator contains just the synthetic picker seed.
    /// Import it twice so the two grid cells have identical names but distinct identities.
    func testMediaWalkthrough() throws {
        openDisposableLibrary()
        let tabs = app.tabBars.firstMatch
        let library = tabs.buttons["Library"]
        let albums = tabs.buttons["Albums"]
        let search = tabs.buttons["Search"]
        let photos = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '"))
        let first = photos.element(boundBy: 0)
        let second = photos.element(boundBy: 1)
        let close = app.buttons["media.viewer.close"]
        let options = app.buttons["Snap Options"]

        func ready(_ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
            let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                control.exists && control.isEnabled && control.isHittable
            }, object: nil)
            let result = XCTWaiter.wait(for: [available], timeout: 10)
            if result != .completed {
                let exists = control.exists
                print("QA_TARGET line=\(line) exists=\(exists) enabled=\(exists && control.isEnabled) hit=\(exists && control.isHittable)")
            }
            XCTAssertEqual(result, .completed, file: file, line: line)
        }
        func visit(_ tab: XCUIElement, showing destination: XCUIElement, line: UInt = #line) {
            ready(tab, line: line)
            tab.tap()
            // The tab highlight can change before its pane accepts touches.
            // Check the actual destination before another tab switch, including
            // reselecting Albums to pop an open album back to its root.
            let arrived = destination.waitForExistence(timeout: 5)
            let selected = tab.exists && tab.isSelected
            if !arrived || !selected {
                print("QA_TAB line=\(line) arrived=\(arrived) library=\(library.isSelected) albums=\(albums.isSelected) search=\(search.isSelected)")
            }
            XCTAssertTrue(arrived, line: line)
            XCTAssertTrue(selected, line: line)
            ready(destination, line: line)
            XCTAssertEqual(app.tabBars.count, 1, line: line)
            XCTAssertEqual([library, albums, search].filter { $0.isSelected }.count, 1, line: line)
        }
        func checkGrid(line: UInt = #line) {
            ready(first, line: line)
            ready(second, line: line)
            XCTAssertEqual(photos.count, 2)
            XCTAssertFalse(first.frame.intersects(second.frame))
        }
        func checkTarget(_ button: XCUIElement, beside others: [XCUIElement] = [],
                         file: StaticString = #filePath, line: UInt = #line) {
            ready(button, file: file, line: line)
            let bounds = button.frame
            print("QA_BOUNDS line=\(line) x=\(Int(bounds.minX)) y=\(Int(bounds.minY)) w=\(Int(bounds.width)) h=\(Int(bounds.height))")
            XCTAssertGreaterThanOrEqual(bounds.width, 43.9, file: file, line: line)
            XCTAssertGreaterThanOrEqual(bounds.height, 43.9, file: file, line: line)
            for other in others {
                XCTAssertFalse(bounds.intersects(other.frame), file: file, line: line)
            }
        }

        ready(library)
        XCTAssertTrue(library.isSelected)
        XCTAssertTrue(app.staticTexts["Your memories go here"].waitForExistence(timeout: 10))
        // The picker helper verifies the actual seed pixels on each import.
        // PhotoKit may give the same seed a different filename on each OS.
        for count in ["1 Snap", "2 Snaps"] {
            try importSeededPhoto()
            tap("Keep Originals")
            ready(app.buttons[count])
        }
        checkGrid()
        try captureCalculator("walk-library")

        let newAlbum = app.buttons["album.new"]
        visit(albums, showing: newAlbum)
        let utilities = app.descendants(matching: .any).matching(identifier: "album.utilities").firstMatch
        let anniversary = app.buttons["album.smart.anniversary"]
        let deleted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Recently Deleted")).firstMatch
        checkTarget(utilities)
        ready(anniversary)
        try captureCalculator("walk-utilities")
        utilities.tap()
        XCTAssertTrue(anniversary.waitForNonExistence(timeout: 5))
        ready(deleted)
        try captureCalculator("walk-collapsed")
        visit(library, showing: app.buttons["library.filterMenu"])
        visit(albums, showing: newAlbum)
        ready(utilities)
        XCTAssertFalse(anniversary.exists)
        utilities.tap()
        ready(anniversary)

        checkTarget(newAlbum)
        newAlbum.tap()
        let creation = app.navigationBars["New Album"]
        let create = creation.buttons["Create"]
        let name = app.textFields["album.create.name"]
        ready(name)
        XCTAssertTrue(create.exists && !create.isEnabled)
        name.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        name.typeText("Coast\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        ready(create)
        XCTAssertEqual(name.value as? String, "Coast")
        try captureCalculator("walk-new-album")
        create.tap()
        XCTAssertTrue(creation.waitForNonExistence(timeout: 10))
        ready(app.buttons["Coast, 0 items"])
        visit(library, showing: app.buttons["library.filterMenu"])
        checkGrid()

        first.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 5))
        second.tap()
        XCTAssertTrue(app.staticTexts["2 Snaps Selected"].waitForExistence(timeout: 5))
        // Save the approved synthetic state even if one of the targets below fails.
        try captureCalculator("walk-selection")
        let share = app.buttons["library.selection.share"]
        let add = app.buttons["library.selection.album"]
        let delete = app.buttons["library.selection.delete"]
        checkTarget(share)
        XCTAssertEqual(share.label, "Share")
        checkTarget(add, beside: [share])
        XCTAssertEqual(add.label, "Add to Album")
        checkTarget(delete, beside: [share, add])
        XCTAssertEqual(delete.label, "Delete")
        XCTAssertFalse(app.buttons["library.selection.more"].exists)
        XCTAssertFalse(library.exists && library.isHittable)
        XCTAssertTrue(first.isSelected && second.isSelected)

        add.tap()
        let editor = app.navigationBars["Albums & Tags"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let save = editor.buttons["Add"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)
        let title = app.textFields["album.name"]
        ready(title)
        XCTAssertEqual(title.label, "New album name")
        title.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        title.typeText("Garden\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        ready(save)
        // Check the committed field value after Done, and independently
        // verify the exact saved album name, count and contents below.
        let committed = title.value as? String
        if committed != "Garden" {
            print("QA_ALBUM field=\(title.exists) hasText=\(committed?.isEmpty == false) placeholder=\(committed == title.placeholderValue)")
        }
        XCTAssertEqual(committed, "Garden")
        try captureCalculator("walk-album-editor")
        let existing = app.buttons["Coast"]
        checkTarget(existing)
        existing.tap()
        XCTAssertTrue(existing.isSelected)
        let tags = app.buttons["album.tags"]
        let tagField = app.textFields["album.tags.field"]
        XCTAssertFalse(tagField.exists)
        checkTarget(tags)
        tags.tap()
        ready(tagField)
        tagField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        tagField.typeText("coastal\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(tagField.value as? String, "coastal")
        XCTAssertTrue(existing.isSelected)
        ready(save)
        try captureCalculator("walk-album-choices")
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        ready(library)
        XCTAssertTrue(library.isSelected)
        XCTAssertFalse(app.buttons["library.selection.delete"].exists)

        visit(albums, showing: newAlbum)
        let garden = app.buttons["Garden, 2 items"]
        let customize = app.buttons["Customize Garden"]
        let album = app.navigationBars["Garden"]
        let coast = app.buttons["Coast, 2 items"]
        let customizeCoast = app.buttons["Customize Coast"]
        ready(garden)
        ready(coast)
        try captureCalculator("walk-albums")
        checkTarget(garden)
        checkTarget(coast, beside: [garden])
        checkTarget(customize, beside: [garden, coast])
        checkTarget(customizeCoast, beside: [garden, coast, customize])

        // The sheet and the grid both have the album's name. Require the pin
        // switch and the synthetic cover choices before recording the sheet.
        customize.tap()
        let pinRow = app.switches["Pin Album"].firstMatch
        XCTAssertTrue(pinRow.waitForExistence(timeout: 5))
        let pin = pinRow.switches.firstMatch.exists ? pinRow.switches.firstMatch : pinRow
        ready(pin)
        XCTAssertEqual(pin.value as? String, "0")
        let covers = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH 'Use ' AND label ENDSWITH ' as album cover'"
        ))
        XCTAssertTrue(covers.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(covers.count, 2)
        pin.tap()
        let pinned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            pin.exists && pin.value as? String == "1"
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [pinned], timeout: 5), .completed)
        XCTAssertEqual(pin.value as? String, "1")
        ready(album.buttons["Save"])
        album.buttons["Save"].tap()
        XCTAssertTrue(album.waitForNonExistence(timeout: 10))
        ready(customize)
        customize.tap()
        ready(pin)
        XCTAssertEqual(pin.value as? String, "1")
        ready(album.buttons["Cancel"])
        // Capture the persisted preference on reentry, after the switch
        // animation and the save have both completed.
        XCTAssertEqual(covers.count, 2)
        try captureCalculator("walk-album-options")
        album.buttons["Cancel"].tap()
        XCTAssertTrue(album.waitForNonExistence(timeout: 5))
        XCTAssertTrue(pin.waitForNonExistence(timeout: 5))
        ready(garden)
        garden.tap()
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        checkGrid()
        try captureCalculator("walk-album-grid")

        // A miss followed by a match proves the debounced search actually
        // replaced its first result set before we save the matching frame.
        let field = app.textFields.matching(NSPredicate(
            format: "label BEGINSWITH 'Search names, albums' OR placeholderValue BEGINSWITH 'Search names, albums'"
        )).firstMatch
        visit(search, showing: field)
        field.tap()
        field.typeText("no-such-album\n")
        let clear = app.buttons.matching(NSPredicate(format: "label == %@", "Clear Search")).firstMatch
        ready(clear)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "no-such-album")
        XCTAssertTrue(app.staticTexts["No Matches"].waitForExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertEqual(photos.count, 0)
        try captureCalculator("walk-search-empty")
        clear.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Clear Search Query"].exists)
        ready(app.buttons["2 Snaps"])
        checkGrid()
        // Find the two items by a tag alone. "coastal" is longer than
        // the album name, so an album-only match cannot pass this check.
        field.typeText("coastalx\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No Matches"].waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        field.typeText(XCUIKeyboardKey.delete.rawValue + "\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "coastal")
        ready(app.buttons["2 Snaps"])
        checkGrid()
        let clearQuery = app.buttons["Clear Search Query"]
        ready(clearQuery)
        clearQuery.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        // The tag case exercises refocusing after submit. For the album
        // case keep editing at the known insertion point. A second tap on
        // an unfocused field can select the entire word, so Backspace then
        // clears the query and shows both photos for the wrong reason.
        XCTAssertTrue(clearQuery.waitForNonExistence(timeout: 5))
        field.typeText("gardenx")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertEqual(field.value as? String, "gardenx")
        XCTAssertTrue(app.staticTexts["No Matches"].waitForExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertEqual(photos.count, 0)
        XCTAssertTrue(clearQuery.exists)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertEqual(field.value as? String, "garden")
        field.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        ready(app.buttons["2 Snaps"])
        checkGrid()
        XCTAssertTrue(clearQuery.exists)
        XCTAssertEqual(field.value as? String, "garden")
        XCTAssertFalse(clear.exists)
        try captureCalculator("walk-search-results")

        // Pause only after the viewer is interactive. Alternate short looks
        // with a longer read, and verify which grid each dismissal restores.
        func view(_ item: XCUIElement, from tab: XCUIElement, dwell: TimeInterval,
                  details: Bool = false, line: UInt = #line) throws {
            XCTAssertTrue(tab.isSelected, line: line)
            ready(item, line: line)
            item.tap()
            checkTarget(close, line: line)
            checkTarget(options, beside: [close], line: line)
            Thread.sleep(forTimeInterval: dwell)
            XCTAssertTrue(options.isHittable)
            if details {
                try captureCalculator("walk-viewer")
                options.tap()
                tap("Details")
                let info = app.navigationBars["Details"]
                XCTAssertTrue(info.waitForExistence(timeout: 5))
                tap("Done")
                XCTAssertTrue(info.waitForNonExistence(timeout: 5))
                ready(close)
            }
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            ready(tab, line: line)
            XCTAssertTrue(tab.isSelected, line: line)
            checkGrid(line: line)
        }
        try view(first, from: search, dwell: 0.2)
        XCTAssertEqual(field.value as? String, "garden")
        visit(albums, showing: album.buttons["Settings"])
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        try view(second, from: albums, dwell: 3, details: true)
        XCTAssertTrue(album.exists)
        visit(library, showing: app.buttons["library.filterMenu"])
        try view(first, from: library, dwell: 0.3)
        visit(search, showing: field)
        XCTAssertEqual(field.value as? String, "garden")
        try view(second, from: search, dwell: 2)

        // The synthetic library contains photos only. Test an unambiguous
        // smart album, then pop back without touching the adjacent Lock button.
        visit(albums, showing: album.buttons["Settings"])
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        visit(albums, showing: newAlbum)
        XCTAssertTrue(album.waitForNonExistence(timeout: 5))
        ready(garden)
        func revealSmartAlbum(_ row: XCUIElement) {
            for _ in 0..<3 {
                if row.exists && row.isHittable && row.frame.maxY < tabs.frame.minY { break }
                if row.exists && row.frame.minY < app.frame.midY { app.swipeDown() }
                else { app.swipeUp() }
            }
            ready(row)
            XCTAssertLessThan(row.frame.maxY, tabs.frame.minY)
        }
        let videos = app.buttons["album.smart.videos"]
        revealSmartAlbum(videos)
        videos.tap()
        let videoGrid = app.navigationBars["Videos"]
        XCTAssertTrue(videoGrid.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No Videos"].waitForExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        visit(albums, showing: app.buttons["Add to Library"])
        XCTAssertTrue(videoGrid.waitForNonExistence(timeout: 5))
        revealSmartAlbum(anniversary)
        visit(library, showing: app.buttons["library.filterMenu"])
        ready(app.buttons["2 Snaps"])
        checkGrid()
    }
}
