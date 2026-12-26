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

        func ready(_ control: XCUIElement) {
            let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                control.exists && control.isEnabled && control.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [available], timeout: 10), .completed)
        }
        func visit(_ tab: XCUIElement) {
            ready(tab)
            tab.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                tab.exists && tab.isSelected
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
            XCTAssertTrue(tab.isSelected)
            XCTAssertEqual(app.tabBars.count, 1)
            XCTAssertEqual([library, albums, search].filter { $0.isSelected }.count, 1)
        }
        func checkGrid() {
            ready(first)
            ready(second)
            XCTAssertEqual(photos.count, 2)
            XCTAssertFalse(first.frame.intersects(second.frame))
        }
        func checkTargets(_ buttons: [XCUIElement]) {
            for (index, button) in buttons.enumerated() {
                ready(button)
                XCTAssertGreaterThanOrEqual(button.frame.width, 43.9)
                XCTAssertGreaterThanOrEqual(button.frame.height, 43.9)
                for other in buttons.prefix(index) { XCTAssertFalse(button.frame.intersects(other.frame)) }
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

        first.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 5))
        second.tap()
        XCTAssertTrue(app.staticTexts["2 Snaps Selected"].waitForExistence(timeout: 5))
        let add = app.buttons["Add to Album"]
        let share = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Share'")).firstMatch
        checkTargets([share, add, app.buttons["library.selection.delete"]])
        XCTAssertFalse(app.buttons["library.selection.more"].exists)
        XCTAssertFalse(library.exists && library.isHittable)
        XCTAssertTrue(first.isSelected && second.isSelected)
        try captureCalculator("walk-selection")

        add.tap()
        let editor = app.navigationBars["Albums & Tags"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let save = editor.buttons["Add"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)
        let title = app.textFields["New album name"]
        ready(title)
        title.tap()
        title.typeText("Garden")
        XCTAssertEqual(title.value as? String, "Garden")
        ready(save)
        save.tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        ready(library)
        XCTAssertTrue(library.isSelected)
        XCTAssertFalse(app.buttons["library.selection.delete"].exists)

        visit(albums)
        let garden = app.buttons["Garden, 2 items"]
        let customize = app.buttons["Customize Garden"]
        let album = app.navigationBars["Garden"]
        checkTargets([garden, customize])
        try captureCalculator("walk-albums")

        // The sheet and the grid both have the album's name. Require the pin
        // switch and the synthetic cover choices before recording the sheet.
        customize.tap()
        let pin = app.switches["Pin Album"].firstMatch
        ready(pin)
        XCTAssertEqual(pin.value as? String, "0")
        let covers = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH 'Use ' AND label ENDSWITH ' as album cover'"
        ))
        XCTAssertTrue(covers.element(boundBy: 1).waitForExistence(timeout: 5))
        XCTAssertEqual(covers.count, 2)
        (pin.switches.firstMatch.exists ? pin.switches.firstMatch : pin).tap()
        XCTAssertEqual(pin.value as? String, "1")
        ready(album.buttons["Save"])
        try captureCalculator("walk-album-options")
        album.buttons["Save"].tap()
        XCTAssertTrue(album.waitForNonExistence(timeout: 10))
        ready(customize)
        customize.tap()
        ready(pin)
        XCTAssertEqual(pin.value as? String, "1")
        ready(album.buttons["Cancel"])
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
        visit(search)
        let field = app.textFields.matching(NSPredicate(
            format: "label BEGINSWITH 'Search names, albums' OR placeholderValue BEGINSWITH 'Search names, albums'"
        )).firstMatch
        ready(field)
        field.tap()
        field.typeText("no-such-album\n")
        let clear = app.buttons["Clear Search"].firstMatch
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
        field.typeText("garden\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        ready(app.buttons["2 Snaps"])
        checkGrid()
        XCTAssertEqual(field.value as? String, "garden")
        XCTAssertFalse(clear.exists)
        try captureCalculator("walk-search-results")

        // Pause only after the viewer is interactive. Alternate short looks
        // with a longer read, and verify which grid each dismissal restores.
        func view(_ item: XCUIElement, from tab: XCUIElement, dwell: TimeInterval, details: Bool = false) throws {
            XCTAssertTrue(tab.isSelected)
            ready(item)
            item.tap()
            checkTargets([close, options])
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
            ready(tab)
            XCTAssertTrue(tab.isSelected)
            checkGrid()
        }
        try view(first, from: search, dwell: 0.2)
        XCTAssertEqual(field.value as? String, "garden")
        visit(albums)
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        try view(second, from: albums, dwell: 3, details: true)
        XCTAssertTrue(album.exists)
        visit(library)
        try view(first, from: library, dwell: 0.3)
        visit(search)
        ready(field)
        XCTAssertEqual(field.value as? String, "garden")
        try view(second, from: search, dwell: 2)

        // The synthetic library contains photos only. Test an unambiguous
        // smart album, then pop back without touching the adjacent Lock button.
        visit(albums)
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        visit(albums)
        XCTAssertTrue(album.waitForNonExistence(timeout: 5))
        ready(garden)
        let videos = app.buttons["album.smart.videos"]
        for _ in 0..<3 {
            if videos.exists && videos.isHittable && videos.frame.maxY < tabs.frame.minY { break }
            app.swipeUp()
        }
        ready(videos)
        XCTAssertLessThan(videos.frame.maxY, tabs.frame.minY)
        videos.tap()
        let videoGrid = app.navigationBars["Videos"]
        XCTAssertTrue(videoGrid.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No Videos"].waitForExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        visit(albums)
        XCTAssertTrue(videoGrid.waitForNonExistence(timeout: 5))
        ready(app.buttons["album.smart.anniversary"])
        visit(library)
        ready(app.buttons["2 Snaps"])
        checkGrid()
    }
}
