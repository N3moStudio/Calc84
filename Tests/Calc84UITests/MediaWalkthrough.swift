import XCTest

extension Calc84UITests {
    /// A fresh disposable simulator contains just the synthetic picker seed.
    /// Import it twice so the two grid cells have identical names but distinct identities.
    func testMediaWalkthrough() throws {
        openDisposableLibrary()
        let tabs = app.tabBars.firstMatch
        let library = tabs.buttons["Library"]
        let collections = tabs.buttons["Collections"]
        let search = librarySearchTab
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
            // reselecting Collections to pop an open album back to its root.
            let arrived = destination.waitForExistence(timeout: 5)
            let selected = tab.exists && tab.isSelected
            if !arrived || !selected {
                print("QA_TAB line=\(line) arrived=\(arrived) library=\(library.isSelected) collections=\(collections.isSelected) search=\(search.isSelected)")
            }
            XCTAssertTrue(arrived, line: line)
            XCTAssertTrue(selected, line: line)
            ready(destination, line: line)
            XCTAssertEqual(app.tabBars.count, 1, line: line)
            XCTAssertEqual([library, collections, search].filter { $0.isSelected }.count, 1, line: line)
        }
        func checkGrid(columns: CGFloat = 3, line: UInt = #line) {
            ready(first, line: line)
            ready(second, line: line)
            XCTAssertEqual(photos.count, 2)
            let a = first.frame, b = second.frame
            XCTAssertFalse(a.intersects(b), line: line)
            XCTAssertEqual(a.midY, b.midY, accuracy: 1, line: line)
            // Account for side insets and inter-cell spacing. The three-column
            // album and search grids must not inherit the dense Library layout.
            XCTAssertEqual(abs(b.midX - a.midX), app.frame.width / columns, accuracy: 12, line: line)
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
        assertLibraryTabSelected("Library")
        let settings = app.buttons["collections.settings"].firstMatch
        let select = app.buttons["library.select"].firstMatch
        XCTAssertFalse(settings.exists)
        XCTAssertTrue(app.staticTexts["Your memories go here"].waitForExistence(timeout: 10))
        // The picker helper verifies the actual seed pixels on each import.
        // PhotoKit may give the same seed a different filename on each OS.
        for count in ["1 Snap", "2 Snaps"] {
            try importSeededPhoto()
            tap("Keep Originals")
            ready(app.buttons[count])
        }
        checkGrid(columns: 5)
        checkTarget(select, beside: [app.buttons["library.filterMenu"], app.buttons["Add to Library"]])
        XCTAssertEqual(select.label, "Select")
        try captureCalculator("walk-library")
        // The two-shot fixture fits without scrolling. The count menu must
        // still reach the very same floating timeline as a long library.
        app.buttons["2 Snaps"].firstMatch.press(forDuration: 0.8)
        let years = app.buttons["Years"].firstMatch
        ready(years)
        years.tap()
        let annual = app.buttons["library.yearCover"].firstMatch
        let months = app.buttons["library.timeline.months"].firstMatch
        let all = app.buttons["library.timeline.all"].firstMatch
        let expand = app.buttons["library.expandDock"].firstMatch
        let find = app.buttons["library.timelineSearch"].firstMatch
        ready(annual)
        checkTarget(months, beside: [expand, find, all])
        annual.tap()
        let day = app.buttons["library.dayCover"].firstMatch
        ready(day)
        XCTAssertTrue(months.isSelected)
        day.tap()
        ready(first)
        XCTAssertTrue(all.isSelected)
        checkTarget(expand, beside: [months, find])
        expand.tap()
        ready(library)
        checkGrid(columns: 5)
        select.tap()
        let cancelSelection = app.buttons["Cancel"].firstMatch
        ready(cancelSelection)
        let pendingDeletion = app.buttons["library.selection.delete"]
        XCTAssertTrue(pendingDeletion.waitForExistence(timeout: 5))
        XCTAssertFalse(pendingDeletion.isEnabled)
        first.tap()
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 5))
        XCTAssertTrue(first.isSelected)
        cancelSelection.tap()
        ready(select)
        XCTAssertFalse(first.isSelected)
        checkGrid(columns: 5)

        let createMenu = app.buttons["collections.add"].firstMatch
        let albumOptions = app.buttons["album.options"].firstMatch
        let directoryLink = app.descendants(matching: .any).matching(identifier: "album.seeAll").firstMatch
        visit(collections, showing: settings)
        checkTarget(settings)
        XCTAssertFalse(createMenu.exists)
        XCTAssertFalse(app.buttons["New Album"].exists || app.buttons["See All Albums"].exists)
        let utilities = app.descendants(matching: .any).matching(identifier: "album.utilities").firstMatch
        let collapse = app.buttons["album.collapseUtilities"].firstMatch
        let anniversary = app.buttons["album.smart.anniversary"]
        let deleted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Recently Deleted")).firstMatch
        func card(_ name: String, _ summary: String, line: UInt = #line) -> XCUIElement {
            let exact = NSPredicate(format: "label == %@", name + ", " + summary)
            let matches = app.buttons.matching(exact)
            let button = matches.firstMatch
            // Wait for the card after a creation sheet dismisses.
            if !button.waitForExistence(timeout: 5) {
                // Only aggregate counts and flags. Never print a library label.
                let all = app.descendants(matching: .any)
                let cards = NSPredicate(format: "identifier == 'album.card' OR identifier == 'folder.card'")
                let prefix = all.matching(NSPredicate(format: "label BEGINSWITH %@", name)).count
                let placeholder = app.staticTexts["No Albums"].exists
                let expanded = albumOptions.exists
                print("QA_CARD line=\(line) cards=\(all.matching(cards).count) buttons=\(app.buttons.matching(cards).count) exact=\(all.matching(exact).count) prefix=\(prefix) placeholder=\(placeholder) expanded=\(expanded)")
            }
            XCTAssertEqual(matches.count, 1, "Expected a unique album or folder button with its count", line: line)
            return button
        }
        func revealSmartAlbum(_ row: XCUIElement, line: UInt = #line) {
            for _ in 0..<3 {
                if row.exists && row.isHittable && row.frame.maxY < tabs.frame.minY { break }
                if row.exists && row.frame.minY < app.frame.midY { app.swipeDown() }
                else { app.swipeUp() }
            }
            ready(row, line: line)
            XCTAssertLessThan(row.frame.maxY, tabs.frame.minY, line: line)
        }
        func openUtilities() {
            revealSmartAlbum(utilities)
            utilities.tap()
            XCTAssertTrue(app.navigationBars["Utilities"].waitForExistence(timeout: 5))
            revealSmartAlbum(anniversary)
        }
        checkTarget(utilities)
        checkTarget(collapse, beside: [utilities])
        ready(deleted)
        let favoriteShortcut = app.buttons["Favorites"].firstMatch
        let hiddenShortcut = app.buttons["Hidden"].firstMatch
        ready(favoriteShortcut)
        ready(hiddenShortcut)
        XCTAssertEqual(favoriteShortcut.frame.midX, hiddenShortcut.frame.midX, accuracy: 1)
        XCTAssertEqual(favoriteShortcut.frame.midX, deleted.frame.midX, accuracy: 1)
        XCTAssertLessThan(favoriteShortcut.frame.maxY, hiddenShortcut.frame.minY)
        XCTAssertLessThan(hiddenShortcut.frame.maxY, deleted.frame.minY)
        XCTAssertLessThan(deleted.frame.width, app.frame.width * 0.8)
        XCTAssertFalse(app.buttons["album.moreUtilities"].exists)
        openUtilities()
        for title in ["Favorites", "Hidden", "Recently Deleted", "Captured by Me", "Unprotected", "Videos", "Screenshots", "On This Day"] {
            let row = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
            ready(row)
            let value = row.value as? String
            if title == "Hidden" || title == "Recently Deleted" {
                XCTAssertEqual(value, "Locked")
            } else {
                XCTAssertNotNil(value.flatMap { Int($0) })
            }
        }
        XCTAssertFalse(app.buttons["Duplicates"].exists || app.buttons["Large Files"].exists || app.buttons["All Items"].exists)
        XCTAssertFalse(app.buttons["Documents"].exists)
        try captureCalculator("walk-utilities")
        verifyUtilitiesOrder()
        ready(collapse)
        collapse.tap()
        XCTAssertTrue(deleted.waitForNonExistence(timeout: 5))
        XCTAssertEqual(collapse.value as? String, "Collapsed")
        checkTarget(utilities)
        checkTarget(directoryLink)
        try captureCalculator("walk-collapsed")
        visit(library, showing: app.buttons["library.filterMenu"])
        visit(collections, showing: settings)
        ready(utilities)
        XCTAssertFalse(deleted.exists)
        XCTAssertEqual(collapse.value as? String, "Collapsed")
        collapse.tap()
        ready(deleted)
        func openDirectory() {
            revealSmartAlbum(directoryLink)
            XCTAssertEqual(directoryLink.label, "Albums & Folders")
            directoryLink.tap()
            ready(createMenu)
            ready(albumOptions)
            XCTAssertTrue(app.navigationBars["Albums"].exists)
            XCTAssertFalse(createMenu.frame.intersects(albumOptions.frame))
            XCTAssertFalse(settings.exists)
        }
        func createAlbum(_ title: String, capture: Bool = false) throws {
            openDirectory()
            createMenu.tap()
            let newAlbum = app.buttons["New Album"].firstMatch
            ready(newAlbum)
            XCTAssertTrue(app.buttons["New Folder"].firstMatch.exists)
            newAlbum.tap()
            let creation = app.navigationBars["New Album"]
            let create = creation.buttons["Create"]
            let name = app.textFields["album.create.name"]
            ready(name)
            XCTAssertTrue(create.exists && !create.isEnabled)
            name.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            name.typeText(title + "\n")
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            ready(create)
            XCTAssertEqual(name.value as? String, title)
            if capture { try captureCalculator("walk-new-album") }
            create.tap()
            XCTAssertTrue(creation.waitForNonExistence(timeout: 10))
        }
        try createAlbum("Coast", capture: true)
        revealSmartAlbum(card("Coast", "0 items"))
        // Native navigation must allow an interactive edge swipe from Albums
        // back to Collections, including after presenting a creation sheet.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.52))
        edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.52)))
        ready(settings)
        XCTAssertTrue(createMenu.waitForNonExistence(timeout: 5))
        revealSmartAlbum(directoryLink)
        visit(library, showing: app.buttons["library.filterMenu"])
        checkGrid(columns: 5)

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

        visit(collections, showing: settings)
        revealSmartAlbum(directoryLink)
        try captureCalculator("walk-collections")
        openDirectory()
        createMenu.tap()
        let newFolder = app.buttons["New Folder"].firstMatch
        ready(newFolder)
        XCTAssertTrue(app.buttons["New Album"].firstMatch.exists)
        newFolder.tap()
        let folderSheet = app.navigationBars["New Folder"]
        let folderName = app.textFields["album.folderName"]
        let createFolder = folderSheet.buttons["Create"]
        ready(folderName)
        XCTAssertFalse(createFolder.isEnabled)
        folderName.tap()
        folderName.typeText("Trips")
        ready(createFolder)
        createFolder.tap()
        XCTAssertTrue(folderSheet.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        ready(albumOptions)
        let garden = card("Garden", "2 items")
        let customize = app.buttons["album.customize"].firstMatch
        let album = app.navigationBars["Garden"]
        let coast = card("Coast", "2 items")
        let trips = card("Trips", "0 albums")
        checkTarget(trips)
        checkTarget(garden)
        checkTarget(coast, beside: [garden])
        try captureCalculator("walk-albums")
        XCTAssertFalse(app.buttons["Customize Garden"].exists)
        XCTAssertFalse(app.buttons["Customize Coast"].exists)

        // Check both the list and cover layout with the same album names.
        albumOptions.tap()
        let list = app.buttons["List View"].firstMatch
        ready(list)
        for label in ["Sort by Date Created", "Sort by Date Modified", "Sort by Name", "Sort by Custom Order"] {
            XCTAssertTrue(app.buttons[label].firstMatch.exists, label)
        }
        list.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))
        ready(coast)
        ready(garden)
        XCTAssertEqual(coast.frame.minX, garden.frame.minX, accuracy: 1)
        XCTAssertFalse(coast.frame.intersects(garden.frame))
        try captureCalculator("walk-album-list")
        albumOptions.tap()
        let cover = app.buttons["Album Cover"].firstMatch
        ready(cover)
        cover.tap()
        XCTAssertTrue(cover.waitForNonExistence(timeout: 5))
        ready(trips)
        trips.tap()
        let addAlbums = app.buttons["album.addToFolder"]
        ready(addAlbums)
        XCTAssertTrue(app.staticTexts["Empty Folder"].exists)
        addAlbums.tap()
        let addSheet = app.navigationBars["Add Albums"]
        let addToFolder = addSheet.buttons["Add"]
        let coastChoice = app.buttons["Coast"].firstMatch
        ready(coastChoice)
        XCTAssertFalse(addToFolder.isEnabled)
        coastChoice.tap()
        XCTAssertTrue(coastChoice.isSelected)
        ready(addToFolder)
        try captureCalculator("walk-add-albums")
        addToFolder.tap()
        XCTAssertTrue(addSheet.waitForNonExistence(timeout: 10))
        ready(coast)
        XCTAssertFalse(garden.exists)
        let folderBack = app.navigationBars["Trips"].buttons.element(boundBy: 0)
        ready(folderBack)
        XCTAssertLessThan(folderBack.frame.midX, app.frame.midX)
        XCTAssertFalse(folderBack.frame.intersects(app.buttons["album.folderOptions"].frame))
        try captureCalculator("walk-folder")
        folderBack.tap()
        let filled = card("Trips", "1 album")
        ready(filled)
        XCTAssertFalse(coast.exists)
        filled.tap()
        ready(coast)
        XCTAssertFalse(garden.exists)
        folderBack.tap()
        ready(garden)
        garden.press(forDuration: 0.85)
        let contextAction = app.buttons["Customize Album"].firstMatch
        ready(contextAction)

        // The sheet and the grid both have the album's name. Require the pin
        // switch and the synthetic cover choices before recording the sheet.
        contextAction.tap()
        let pinRow = app.switches["Pin Album"].firstMatch
        XCTAssertTrue(pinRow.waitForExistence(timeout: 5))
        let pin = pinRow.switches.firstMatch.exists ? pinRow.switches.firstMatch : pinRow
        ready(pin)
        XCTAssertEqual(pin.value as? String, "0")
        let single = app.buttons["One Photo"].firstMatch
        ready(single)
        XCTAssertTrue(app.buttons["Automatic"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["Four Photos"].firstMatch.isEnabled)
        single.tap()
        XCTAssertTrue(single.isSelected)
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
        let firstCover = covers.element(boundBy: 0)
        ready(firstCover)
        firstCover.tap()
        XCTAssertTrue(firstCover.isSelected)
        ready(album.buttons["Save"])
        album.buttons["Save"].tap()
        XCTAssertTrue(album.waitForNonExistence(timeout: 10))
        ready(garden)
        XCTAssertEqual(garden.value as? String, "Pinned")
        try captureCalculator("walk-album-cover")
        garden.tap()
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        checkGrid()
        // Preserve the actual album layout even when a toolbar target regresses.
        try captureCalculator("walk-album-grid")
        checkTarget(customize)
        checkTarget(select, beside: [customize])
        XCTAssertEqual(customize.label, "Customize Garden")
        let addSnaps = app.buttons["album.addSnaps"].firstMatch
        let albumLock = app.buttons["album.lock"].firstMatch
        checkTarget(addSnaps, beside: [customize, select])
        checkTarget(albumLock, beside: [addSnaps, customize, select])
        checkTarget(app.buttons["albums.sortMenu"].firstMatch, beside: [albumLock, addSnaps, customize, select])
        customize.tap()
        ready(pin)
        XCTAssertEqual(pin.value as? String, "1")
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        ready(cancel)
        XCTAssertTrue(covers.element(boundBy: 0).isSelected)
        // Capture the persisted preference on reentry, after the switch
        // animation and the save have both completed.
        XCTAssertEqual(covers.count, 2)
        try captureCalculator("walk-album-options")
        cancel.tap()
        XCTAssertTrue(pinRow.waitForNonExistence(timeout: 5))
        ready(customize)
        checkGrid()

        // A miss followed by a match proves the debounced search actually
        // replaced its first result set before we save the matching frame.
        let field = app.textFields.matching(NSPredicate(
            format: "label BEGINSWITH 'Search names, albums' OR placeholderValue BEGINSWITH 'Search names, albums'"
        )).firstMatch
        visit(search, showing: field)
        XCTAssertFalse(settings.exists)
        let searchDone = app.buttons["search.done"].firstMatch
        checkTarget(searchDone)
        XCTAssertEqual(searchDone.label, "Done")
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
        ready(app.buttons["Open album Garden"])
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
                try checkViewerPhotoControls()
                let a = app.buttons["media.viewer.thumbnail.0"]
                let b = app.buttons["media.viewer.thumbnail.1"]
                waitForStableControl(b)
                checkTarget(a)
                checkTarget(b, beside: [app.buttons["media.viewer.details"]])
                XCTAssertEqual(a.label, "Snap 1 of 2")
                XCTAssertEqual(b.label, "Snap 2 of 2")
                // Adjacent filmstrip targets may share an edge.
                XCTAssertLessThanOrEqual(a.frame.maxX, b.frame.minX + 0.5)
                XCTAssertTrue(b.isSelected && !a.isSelected)
                XCTAssertLessThanOrEqual(b.frame.maxY, app.buttons["media.viewer.details"].frame.minY)
                try captureCalculator("walk-viewer")
                // Both images use the same seed. Verify which page is active
                // before editing the second one's tags.
                a.tap()
                XCTAssertTrue(observeUI { a.isSelected && !b.isSelected })
                waitForStableControl(b)
                b.tap()
                XCTAssertTrue(observeUI { b.isSelected && !a.isSelected })
                options.tap()
                let lock = app.buttons.matching(NSPredicate(format: "label == %@", "Lock & Return to Calculator"))
                XCTAssertTrue(observeUI { lock.allElementsBoundByIndex.contains(where: { $0.isHittable }) })
                let copy = app.buttons["Copy"].firstMatch
                let duplicate = app.buttons["Duplicate"].firstMatch
                waitForStableControl(duplicate)
                waitForInteractive(copy)
                XCTAssertTrue(app.buttons["Hide"].firstMatch.isHittable)
                XCTAssertTrue(app.buttons["Albums & Tags"].firstMatch.isHittable)
                try captureCalculator("walk-viewer-options")
                // Exercise both confirmations without putting anything on
                // the system clipboard or changing this two-item fixture.
                copy.tap()
                let copyPrompt = app.alerts["Copy Photo?"]
                XCTAssertTrue(copyPrompt.waitForExistence(timeout: 6))
                copyPrompt.buttons["Cancel"].tap()
                XCTAssertTrue(copyPrompt.waitForNonExistence(timeout: 6))
                waitForInteractive(options)
                options.tap()
                waitForInteractive(duplicate)
                duplicate.tap()
                let duplicatePrompt = app.alerts["Duplicate This Snap?"]
                XCTAssertTrue(duplicatePrompt.waitForExistence(timeout: 6))
                duplicatePrompt.buttons["Cancel"].tap()
                XCTAssertTrue(duplicatePrompt.waitForNonExistence(timeout: 6))
                waitForInteractive(options)
                options.tap()
                tap("Details")
                let info = app.navigationBars["Details"]
                XCTAssertTrue(info.waitForExistence(timeout: 5))
                try verifyViewerTagEdits(reopening: item)
                tap("Done")
                XCTAssertTrue(info.waitForNonExistence(timeout: 5))
                ready(close)
            }
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 5))
            ready(tab, line: line)
            XCTAssertTrue(tab.isSelected, line: line)
            checkGrid(columns: library.isSelected ? 5 : 3, line: line)
        }
        try view(first, from: search, dwell: 0.2)
        XCTAssertEqual(field.value as? String, "garden")
        visit(collections, showing: customize)
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        try view(second, from: collections, dwell: 3, details: true)
        XCTAssertTrue(album.exists)
        visit(library, showing: app.buttons["library.filterMenu"])
        try view(first, from: library, dwell: 0.3)
        visit(search, showing: field)
        XCTAssertEqual(field.value as? String, "garden")
        try view(second, from: search, dwell: 2)

        // The synthetic library contains photos only. Test an unambiguous
        // smart album, then pop back without touching the adjacent Lock button.
        visit(collections, showing: customize)
        XCTAssertTrue(album.waitForExistence(timeout: 5))
        visit(collections, showing: settings)
        XCTAssertTrue(album.waitForNonExistence(timeout: 5))
        ready(utilities)
        openUtilities()
        let videos = app.buttons["album.smart.videos"]
        revealSmartAlbum(videos)
        videos.tap()
        let videoGrid = app.navigationBars["Videos"]
        XCTAssertTrue(videoGrid.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No Videos"].waitForExistence(timeout: 5))
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        back()
        XCTAssertTrue(videoGrid.waitForNonExistence(timeout: 5))
        ready(app.buttons["utilities.edit"].firstMatch)
        back()
        ready(settings)

        // Add an existing snap from inside an empty album. Membership
        // changes must not duplicate the original in the main Library.
        try createAlbum("Beach")
        let beach = card("Beach", "0 items")
        ready(beach)
        beach.tap()
        checkTarget(addSnaps)
        addSnaps.tap()
        let picker = app.navigationBars["Add Snaps"]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let confirm = app.buttons["album.addSnaps.confirm"].firstMatch
        ready(first)
        ready(second)
        XCTAssertTrue(confirm.exists && !confirm.isEnabled)
        first.tap()
        ready(confirm)
        XCTAssertTrue(first.isSelected)
        try captureCalculator("walk-add-snaps")
        confirm.tap()
        XCTAssertTrue(picker.waitForNonExistence(timeout: 10))
        ready(first)
        XCTAssertEqual(photos.count, 1)
        back()
        ready(createMenu)
        ready(card("Beach", "1 item"))
        XCTAssertTrue(filled.exists)
        XCTAssertFalse(coast.exists)
        visit(library, showing: app.buttons["library.filterMenu"])
        ready(app.buttons["2 Snaps"])
        checkGrid(columns: 5)
    }

    /// Commit a drag, verify both the strip and a fresh Utilities page,
    /// then restore the standard order for the remaining walkthrough.
    private func verifyUtilitiesOrder() {
        let edit = app.buttons["utilities.edit"].firstMatch
        let save = app.buttons["utilities.save"].firstMatch
        let reset = app.buttons["utilities.reset"].firstMatch
        let heading = app.descendants(matching: .any).matching(identifier: "album.utilities").firstMatch
        let entries = app.descendants(matching: .any)
        let first = entries.matching(identifier: "utilities.row.favorites").firstMatch
        let second = entries.matching(identifier: "utilities.row.hidden").firstMatch
        let favorites = app.buttons["Favorites"].firstMatch
        let hidden = app.buttons["Hidden"].firstMatch
        waitForInteractive(edit)
        edit.tap()
        waitForInteractive(save)
        waitForInteractive(reset)
        XCTAssertTrue(first.waitForExistence(timeout: 5) && second.waitForExistence(timeout: 5))
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = app.frame.width - 50
        let grip = origin.withOffset(CGVector(dx: x, dy: second.frame.midY))
        let destination = origin.withOffset(CGVector(dx: x, dy: first.frame.midY - 5))
        grip.press(forDuration: 0.75, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0.35)
        XCTAssertTrue(observeUI(timeout: 5) { first.exists && second.exists && second.frame.midY < first.frame.midY })
        save.tap()
        waitForInteractive(edit)
        back()
        waitForInteractive(heading)
        waitForInteractive(hidden)
        waitForInteractive(favorites)
        XCTAssertLessThan(hidden.frame.midY, favorites.frame.midY)
        heading.tap()
        waitForInteractive(edit)
        XCTAssertLessThan(hidden.frame.midY, favorites.frame.midY)
        edit.tap()
        waitForInteractive(reset)
        reset.tap()
        XCTAssertTrue(observeUI(timeout: 5) { first.exists && second.exists && first.frame.midY < second.frame.midY })
        save.tap()
        waitForInteractive(edit)
        back()
        waitForInteractive(heading)
        waitForInteractive(favorites)
        XCTAssertLessThan(favorites.frame.midY, hidden.frame.midY)
    }

    /// Both snaps start with the shared tag "coastal". Reopen the viewer
    /// between writes so an unsaved editor draft cannot satisfy this check.
    private func verifyViewerTagEdits(reopening photo: XCUIElement) throws {
        let details = app.navigationBars["Details"]
        let row = app.buttons["media.editTags"].firstMatch
        let editor = app.navigationBars["Tags"]
        let field = app.textFields["media.tags.field"]
        let existing = app.textFields.matching(identifier: "media.tags.existing")
        let save = app.buttons["media.tags.save"]
        let keyboard = app.keyboards.firstMatch
        func checkTags(_ names: [String], line: UInt = #line) {
            waitForInteractive(row, line: line)
            XCTAssertTrue(observeUI {
                let tags = (row.value as? String ?? "").components(separatedBy: " · ")
                return tags.count == names.count && Set(tags) == Set(names)
            }, "Details didn't reflect the saved tags", line: line)
        }
        func openEditor() {
            waitForStableControl(row)
            row.tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            waitForStableControl(field)
            XCTAssertTrue(field.label == "Add tags" || field.placeholderValue == "Add tags")
            XCTAssertTrue(save.exists && !save.isEnabled)
            XCTAssertEqual(save.label, "Save")
        }
        func commit(_ expected: [String]) {
            waitForInteractive(save)
            save.tap()
            XCTAssertTrue(editor.waitForNonExistence(timeout: 10))
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            checkTags(expected)
        }
        func remove(_ name: String) {
            let button = app.buttons.matching(identifier: "media.tags.remove")
                .matching(NSPredicate(format: "label == %@", "Remove " + name)).firstMatch
            waitForStableControl(button)
            button.tap()
            XCTAssertTrue(button.waitForNonExistence(timeout: 5))
        }

        checkMediumDetails()
        checkTags(["coastal"])
        try captureCalculator("walk-info")
        openEditor()
        XCTAssertEqual(existing.count, 1)
        field.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        field.typeText("wave, sunset\n")
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(existing.count, 3)
        commit(["coastal", "wave", "sunset"])

        details.buttons["Done"].tap()
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        let close = app.buttons["media.viewer.close"]
        waitForInteractive(close)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        waitForStableControl(photo)
        photo.tap()
        let info = app.buttons["media.viewer.details"]
        waitForInteractive(info)
        info.tap()
        checkMediumDetails()
        checkTags(["coastal", "wave", "sunset"])
        openEditor()
        remove("coastal")
        let suggestion = app.buttons.matching(identifier: "media.tags.suggestion").firstMatch
        waitForStableControl(suggestion)
        XCTAssertTrue(suggestion.label.contains("coastal"))
        XCTAssertEqual(existing.count, 2)
        try captureCalculator("walk-tags-edit")
        suggestion.tap()
        XCTAssertTrue(suggestion.waitForNonExistence(timeout: 5))
        let wave = existing.element(boundBy: 0)
        waitForStableControl(wave)
        XCTAssertEqual(wave.value as? String, "wave")
        wave.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        wave.typeText("s")
        XCTAssertEqual(wave.value as? String, "waves")
        commit(["coastal", "waves", "sunset"])
        openEditor()
        remove("waves")
        remove("sunset")
        commit(["coastal"])
    }
}
