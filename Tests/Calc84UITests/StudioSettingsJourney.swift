import XCTest

extension Calc84UITests {
    private func openCalculatorAppearance() {
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 20))
        tap("Settings")
        let card = app.buttons["settings.appearance"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["privacy.replaceKey"].exists)
        XCTAssertFalse(app.buttons["Backups"].exists)
        XCTAssertGreaterThanOrEqual(card.frame.height, 44)
        card.tap()
        XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
    }

    private func checkSize(_ name: String) {
        let label = app.staticTexts["appearance.scaleTitle"].firstMatch
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", name),
                                               object: label)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 6), .completed, name)
    }

    // Limit scroll distance so that a two-column row never passes the viewport in one step.
    private func scrollToTheme(_ name: String) -> XCUIElement {
        let tile = app.buttons[name].firstMatch
        for _ in 0..<12 {
            if tile.exists && tile.isHittable { return tile }
            let row = app.navigationBars["Appearance"].firstMatch.frame.maxY
            let frame = app.windows.firstMatch.frame
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            let distance = min(185, (frame.maxY - row) * 0.34)
            let earlier = tile.exists && !tile.frame.isEmpty && tile.frame.midY < row
            start.press(forDuration: 0.05,
                        thenDragTo: start.withOffset(CGVector(dx: 0, dy: earlier ? distance : -distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(tile.isHittable, name)
        return tile
    }

    func testStudioSizeThemesAndRelaunch() {
        app.launch()
        openCalculatorAppearance()
        let plus = app.buttons["appearance.increase"].firstMatch
        let minus = app.buttons["appearance.decrease"].firstMatch
        let slider = app.sliders["appearance.interfaceScale"].firstMatch
        let reset = app.buttons["appearance.resetScale"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        checkSize("Ultra compact")
        XCTAssertFalse(minus.isEnabled)
        capture("review-size-ultra")
        for size in ["Extra compact", "Compact", "Small", "Standard", "Large", "Largest"] {
            XCTAssertTrue(plus.isHittable && plus.isEnabled)
            plus.tap()
            checkSize(size)
            if size == "Standard" {
                XCTAssertFalse(reset.exists)
                capture("review-size-standard")
            }
        }
        XCTAssertFalse(plus.isEnabled)
        capture("review-size-largest")
        minus.tap()
        checkSize("Large")
        slider.adjust(toNormalizedSliderPosition: 0)
        checkSize("Ultra compact")
        slider.adjust(toNormalizedSliderPosition: 1)
        checkSize("Largest")
        reset.tap()
        checkSize("Standard")
        for name in ["Glacier", "Afterhours", "Porcelain", "Ion", "Ember",
                     "Bloom", "Blueprint", "Sand", "Alpine", "Petal"] {
            let tile = scrollToTheme(name)
            XCTAssertGreaterThanOrEqual(tile.frame.height, 44)
            tile.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"),
                                                      object: tile)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 6), .completed, name)
            if ["Sand", "Alpine", "Petal"].contains(name) {
                capture("review-" + name.lowercased())
            }
        }
        app.terminate()
        app.launch()
        openCalculatorAppearance()
        checkSize("Standard")
        XCTAssertTrue(scrollToTheme("Petal").isSelected)
        tap("Reset Appearance")
        app.terminate()
        app.launch()
        openCalculatorAppearance()
        checkSize("Standard")
        XCTAssertTrue(scrollToTheme("Bloom").isSelected)
    }

    func testStudioIconSelectionAndRelaunch() {
        func report(_ key: String) {
            let evidence = XCTAttachment(string: key)
            evidence.name = key
            evidence.lifetime = .keepAlways
            add(evidence)
            print(key)
        }
        func picker() {
            app.launch()
            openCalculatorAppearance()
            let link = app.buttons["appearance.appIcon"].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 10))
            link.tap()
            XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 10))
        }
        func selected(_ row: XCUIElement) {
            let deadline = Date().addingTimeInterval(8)
            while !row.isSelected && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
            XCTAssertTrue(row.isSelected)
        }
        func choose(_ name: String) -> Bool {
            let row = app.buttons["icon." + name].firstMatch
            reveal(row)
            XCTAssertTrue(row.isEnabled)
            row.tap()
            let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for host in [app, board] {
                let alert = host.alerts.firstMatch
                if alert.waitForExistence(timeout: 3) {
                    if alert.label.contains("Icon Service Unavailable") || alert.staticTexts["Icon Service Unavailable"].exists {
                        // Only the specific POSIX EAGAIN response after two real requests.
                        // Never count this as a successful change or bypass a configuration error.
                        alert.buttons["OK"].firstMatch.tap()
                        XCTAssertFalse(row.isSelected)
                        return false
                    }
                    XCTAssertFalse(alert.label.contains("Couldn’t Change"))
                    let ok = alert.buttons["OK"].firstMatch
                    if ok.exists { ok.tap() }
                }
            }
            selected(row)
            return true
        }
        picker()
        let division = app.buttons["icon.Division"].firstMatch
        XCTAssertTrue(division.waitForExistence(timeout: 8))
        XCTAssertTrue(division.isSelected)
        capture("review-icons")
        XCTAssertTrue(division.isEnabled)
        let localOnly = division.value as? String == "In Calc84 only"
        if localOnly {
            XCTAssertTrue(app.descendants(matching: .any)["icon.inAppOnly"].firstMatch.exists ||
                          app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "only changes the icon")).firstMatch.exists)
        } else {
            XCTAssertEqual(division.value as? String, "Home Screen")
        }
        for name in ["Folded84", "FourKeys", "CEquals", "TwinBars", "Split84", "Classic"] {
            if !choose(name) {
                XCTAssertEqual(name, "Folded84")
                XCTAssertFalse(localOnly)
                XCTAssertTrue(division.isSelected)
                app.terminate()
                picker()
                XCTAssertTrue(division.isSelected)
                report("CALC84_ICON_EAGAIN_PRESERVED")
                return
            }
            XCTAssertEqual(app.buttons["icon." + name].firstMatch.value as? String,
                           localOnly ? "In Calc84 only" : "Home Screen")
        }
        app.terminate()
        picker()
        let classic = app.buttons["icon.Classic"].firstMatch
        reveal(classic)
        selected(classic)
        let resetBySystem = !localOnly && classic.value as? String == "In Calc84 only"
        if !division.isHittable || resetBySystem { app.swipeDown() }
        if resetBySystem {
            XCTAssertTrue(app.descendants(matching: .any)["icon.systemMismatch"].firstMatch.exists ||
                          app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "The Home Screen uses")).firstMatch.exists)
        }
        XCTAssertTrue(choose("Division"))
        app.terminate()
        picker()
        XCTAssertTrue(division.isSelected)
        XCTAssertEqual(division.value as? String, localOnly ? "In Calc84 only" : "Home Screen")
        if localOnly { report("CALC84_ICON_IN_APP_ONLY_RESTORED") }
        else if resetBySystem { report("CALC84_ICON_SYSTEM_RESET_PREFERENCE_RETAINED") }
        else { report("CALC84_ICONS_SWITCHED_AND_RESTORED") }
    }

    func testStudioAccessibilityLayout() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openCalculatorAppearance()
        let slider = app.sliders["appearance.interfaceScale"].firstMatch
        let plus = app.buttons["appearance.increase"].firstMatch
        let minus = app.buttons["appearance.decrease"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        reveal(plus)
        XCTAssertTrue(plus.isHittable && slider.isHittable)
        XCTAssertGreaterThanOrEqual(plus.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(minus.frame.height, 43.9)
        XCTAssertGreaterThan(slider.frame.width, 40)
        XCTAssertLessThanOrEqual(plus.frame.maxX, app.frame.maxX + 1)
        capture("review-studio-accessibility")
        plus.tap()
        XCTAssertTrue(minus.isEnabled)
        minus.tap()
        XCTAssertFalse(minus.isEnabled)
    }

    func testStudioDirectoryFiltersAndLocks() {
        openDisposableLibrary()
        tap("Settings")
        let field = app.searchFields.firstMatch
        let card = app.buttons["settings.appearance"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("replace key")
        let privacy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Privacy & Access")).firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout: 6))
        XCTAssertTrue(card.waitForNonExistence(timeout: 6))
        field.typeText(" qzx\n")
        XCTAssertTrue(privacy.waitForNonExistence(timeout: 6))
        tap("Lock & Return to Calculator")
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 12))
        XCTAssertTrue(field.waitForNonExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
    }
}
