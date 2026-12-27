import XCTest

extension Calc84UITests {
    /// A single uninterrupted public calculator session on a fresh simulator.
    /// The pauses represent reading or leaving the app. UI readiness is checked separately.
    func testWalkthroughCalculatorThemeEditingAndReturn() throws {
        launchBasicPortrait(expectScientificDefault: true)
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        let settings = app.navigationBars["Calculator Settings"].firstMatch
        let appearance = app.navigationBars["Appearance"].firstMatch
        let history = app.navigationBars["History"].firstMatch
        let scientific = app.buttons["sin"].firstMatch
        let card = app.buttons["settings.appearance"].firstMatch

        func openSettings() {
            tap("Settings")
            XCTAssertTrue(settings.waitForExistence(timeout: 8))
            XCTAssertTrue(card.waitForExistence(timeout: 8))
            XCTAssertTrue(card.isHittable)
            let top = settings.frame.minY / app.frame.height
            XCTAssertTrue((0.42...0.58).contains(top), "Calculator Settings should open at half height")
            XCTAssertTrue(app.switches["Scientific buttons"].firstMatch.isHittable)
            XCTAssertTrue(app.switches["Use degrees"].firstMatch.isHittable)
            XCTAssertFalse(app.buttons["privacy.replaceKey"].exists)
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Backups")).firstMatch.exists)
        }
        func openAppearance() -> XCUIElement {
            card.tap()
            XCTAssertTrue(appearance.waitForExistence(timeout: 8))
            XCTAssertTrue(app.sliders["appearance.interfaceScale"].waitForExistence(timeout: 8))
            let tile = scrollToTheme("Afterhours")
            XCTAssertLessThan(appearance.frame.minY, app.frame.height * 0.25)
            return tile
        }
        func leaveAppearance() {
            back()
            XCTAssertTrue(settings.waitForExistence(timeout: 8))
            tap("Done")
            XCTAssertTrue(settings.waitForNonExistence(timeout: 8))
            XCTAssertTrue(app.buttons["Equals"].isHittable)
        }
        func basicFrames() -> [CGRect] {
            ["Delete last character", "Divide", "5", "Change sign", "Equals"].map { label in
                let key = app.buttons[label].firstMatch
                XCTAssertTrue(key.isHittable, label)
                XCTAssertGreaterThanOrEqual(key.frame.width, 43.9, label)
                XCTAssertGreaterThanOrEqual(key.frame.height, 43.9, label)
                return key.frame
            }
        }

        XCTAssertEqual(display.value as? String, "0")
        enter("128")
        tap("Add")
        app.buttons["3"].doubleTap()
        XCTAssertEqual(display.value as? String, "128+33")
        holdEquals()
        XCTAssertEqual(display.value as? String, "128+33")
        tap("Divide")
        app.buttons["0"].tap()
        tap("Equals")
        XCTAssertEqual(display.value as? String, "Result is undefined.")
        Thread.sleep(forTimeInterval: 1.5)
        for _ in 0..<3 { app.buttons["Delete last character"].tap() }
        XCTAssertEqual(display.value as? String, "128+3")
        app.buttons["6"].tap()
        tap("Equals")
        XCTAssertEqual(display.value as? String, "164")
        let original = basicFrames()

        openSettings()
        try captureCalculator("walk-calculator-settings")
        let theme = openAppearance()
        XCTAssertFalse(theme.isSelected)
        theme.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: theme)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 6), .completed)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(appearance.exists && theme.isSelected && theme.isHittable)
        let slider = app.sliders["appearance.interfaceScale"].firstMatch
        XCTAssertTrue(slider.isHittable)
        try captureCalculator("walk-calculator-theme")
        let increase = app.buttons["appearance.increase"].firstMatch
        let decrease = app.buttons["appearance.decrease"].firstMatch
        func sizeLabel(_ title: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                 "appearance.scaleTitle", title)).firstMatch
        }
        XCTAssertFalse(decrease.isEnabled)
        increase.tap()
        XCTAssertTrue(sizeLabel("Extra compact").waitForExistence(timeout: 5))
        XCTAssertTrue(decrease.isEnabled)
        decrease.tap()
        XCTAssertTrue(sizeLabel("Ultra compact").waitForExistence(timeout: 5))
        XCTAssertFalse(decrease.isEnabled)
        leaveAppearance()
        XCTAssertEqual(display.value as? String, "164")
        XCTAssertEqual(basicFrames(), original)
        try captureCalculator("walk-calculator-result")

        // A sustained press and an invalid equation must leave no extra records.
        tap("History")
        let equations = app.buttons.matching(identifier: "history.equation")
        let answer = app.buttons["history.copy"].firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        XCTAssertTrue(equations.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(equations.count, 1)
        XCTAssertEqual(equations.firstMatch.value as? String, "128+36 = 164")
        XCTAssertEqual(answer.value as? String, "164")
        XCTAssertTrue(equations.firstMatch.isHittable && answer.isHittable)
        try captureCalculator("walk-calculator-history")
        tap("Done")
        XCTAssertTrue(history.waitForNonExistence(timeout: 6))
        let eight = app.buttons["8"].firstMatch
        XCTAssertTrue(eight.isHittable)
        let keyCenter = eight.frame
        tap("Calculator mode")
        let basic = app.buttons["Basic Calculator"].firstMatch
        XCTAssertTrue(basic.waitForExistence(timeout: 5))
        XCTAssertTrue(basic.isSelected)
        XCTAssertTrue(app.buttons["Scientific Calculator"].isHittable)
        XCTAssertTrue(app.buttons["Use Radians"].isHittable)
        XCTAssertFalse(app.alerts.firstMatch.exists, "The mode menu must not present an alert")
        try captureCalculator("walk-calculator-menu")
        XCTAssertTrue(app.buttons["Close calculator menu"].exists)
        XCTAssertTrue(app.buttons["Equals"].waitForNonExistence(timeout: 5), "Focus must stay inside the menu")
        XCTAssertFalse(eight.exists)
        // An outside tap on a known digit must dismiss the panel without typing.
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: keyCenter.midX - app.frame.minX, dy: keyCenter.midY - app.frame.minY)).tap()
        XCTAssertTrue(basic.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Equals"].isHittable)
        XCTAssertEqual(display.value as? String, "164")
        tap("Calculator mode")
        tap("Use Radians")
        tap("Calculator mode")
        tap("Use Degrees")
        tap("Calculator mode")
        tap("Scientific Calculator")
        XCTAssertTrue(scientific.waitForExistence(timeout: 8))
        XCTAssertTrue(scientific.isHittable && app.buttons["Equals"].isHittable)
        XCTAssertEqual(display.value as? String, "164")
        try captureCalculator("walk-calculator-scientific")

        // Leave an incomplete operation on screen. Neither it nor session history
        // should survive Home, while Scientific and Afterhours should survive relaunch.
        tap("Add")
        app.buttons["8"].tap()
        app.buttons["1"].tap()
        tap("Divide")
        XCTAssertEqual(display.value as? String, "164+81÷")
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        XCTAssertTrue(scientific.waitForExistence(timeout: 12))
        XCTAssertEqual(display.value as? String, "0")
        tap("History")
        XCTAssertTrue(history.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Clear"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Clear"].isEnabled)
        XCTAssertEqual(equations.count, 0)
        XCTAssertFalse(answer.exists)
        tap("Done")
        XCTAssertTrue(history.waitForNonExistence(timeout: 6))

        app.terminate()
        app.launch()
        XCTAssertTrue(scientific.waitForExistence(timeout: 15))
        XCTAssertTrue(scientific.isHittable && app.buttons["Equals"].isHittable)
        XCTAssertEqual(display.value as? String, "0")
        try captureCalculator("walk-calculator-return")
        openSettings()
        XCTAssertTrue(openAppearance().isSelected)
        leaveAppearance()
        tap("Calculator mode")
        tap("Basic Calculator")
        XCTAssertTrue(scientific.waitForNonExistence(timeout: 8))
        XCTAssertEqual(display.value as? String, "0")
        XCTAssertEqual(basicFrames(), original)
        enter("100")
        tap("Divide")
        XCTAssertEqual(display.value as? String, "100÷")
        try captureCalculator("walk-calculator-input")
        openSettings()
        try captureCalculator("walk-calculator-sheet")
        tap("Done")
        XCTAssertTrue(settings.waitForNonExistence(timeout: 8))
        XCTAssertEqual(display.value as? String, "100÷")
        tap("4")
        tap("Equals")
        XCTAssertEqual(display.value as? String, "25")
    }
}
