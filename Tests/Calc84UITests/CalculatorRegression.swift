import XCTest

extension Calc84UITests {
    private var calculatorReadout: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
    }

    func testDoubleEqualsBlocksAcrossLaunchAndNeverAuthenticates() throws {
        openDisposableLibrary()
        let add = app.buttons["Add to Library"].firstMatch
        let sine = app.buttons["sin"].firstMatch
        func lockAndChoose(scientific: Bool) {
            tap("Lock & Return to Calculator")
            XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 10))
            tap("Calculator mode")
            tap(scientific ? "Scientific Calculator" : "Basic Calculator")
            XCTAssertTrue(scientific ? sine.waitForExistence(timeout: 5) : sine.waitForNonExistence(timeout: 5))
        }
        func checkFailedHold() {
            enter("42"); holdEquals()
            XCTAssertEqual(calculatorReadout.value as? String, "42")
            enter("123456"); holdEquals()
            assertMasked()
            XCTAssertFalse(add.exists)
        }
        lockAndChoose(scientific: false)
        checkFailedHold()
        enter("963852"); holdEquals()
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        lockAndChoose(scientific: true)
        checkFailedHold()
        // A computed result must never authorize access, even for a correct code.
        enter("963852"); tap("Equals"); holdEquals()
        XCTAssertEqual(calculatorReadout.value as? String, "Number entered")
        XCTAssertFalse(add.exists)
        // Memory add on an empty pad must not require an extra AC before typing.
        tap("Clear all")
        app.buttons["m+"].tap()
        for digit in "963852" { app.buttons[String(digit)].tap() }
        XCTAssertEqual(calculatorReadout.value as? String, "Number entered")
        holdEquals()
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        openLibrarySettings(); tap("Code & Recovery")
        let option = app.switches["privacy.doubleEquals"].firstMatch
        reveal(option)
        XCTAssertEqual(option.value as? String, "0")
        (option.switches.firstMatch.exists ? option.switches.firstMatch : option).tap()
        XCTAssertEqual(option.value as? String, "1")
        XCTAssertEqual(app.switches["privacy.publicMath"].firstMatch.value as? String, "0")
        back(); closeLibrarySettings(); tap("Lock & Return to Calculator")
        enter("128"); tap("Add"); tap("3"); tap("6")
        app.buttons["Equals"].doubleTap()
        XCTAssertEqual(calculatorReadout.value as? String, "0")
        XCTAssertTrue(app.buttons["Equals"].isHittable)
        try captureCalculator("emergency")
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 10))
        enter("963852")
        for _ in 0..<5 {
            holdEquals()
            XCTAssertEqual(calculatorReadout.value as? String, "Number entered")
            XCTAssertFalse(add.exists)
        }
        XCUIDevice.shared.press(.home)
        let backgrounded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            self.app.state == .runningBackground || self.app.state == .runningBackgroundSuspended
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [backgrounded], timeout: 10), .completed)
        app.activate()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 10))
        XCTAssertEqual(calculatorReadout.value as? String, "0")
        enter("963852"); holdEquals()
        XCTAssertEqual(calculatorReadout.value as? String, "Number entered")
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        enter(""); holdEquals()
        XCTAssertFalse(app.navigationBars["Recovery"].exists)
        enter("2"); tap("Add"); tap("3"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        tap("Clear all")
        app.buttons["Equals"].doubleTap()
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
    }

    func testCalculatorEmptySignGroupKeepsPreviousAnswerPrivate() {
        app.launch()
        tap("Calculator mode"); tap("Scientific Calculator")
        enter("123456")
        tap("Equals")
        assertMasked()
        // Start fresh, turn 3 into -(3), then remove the digit and toggle -() off.
        tap("3"); tap("Change sign")
        tap("Delete last character"); tap("Delete last character")
        app.buttons[")"].tap(); tap("Change sign")
        XCTAssertEqual(calculatorReadout.value as? String, "0")
        app.buttons["m+"].tap()
        enter(""); app.buttons["mr"].tap()
        XCTAssertEqual(calculatorReadout.value as? String, "0")
        tap("Add"); tap("1"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "1")
    }

    func testCalculatorRepeatedEqualsChainsFromTheResultAndDigitsStartFresh() {
        app.launch()
        enter("2"); tap("Add"); tap("3"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        tap("Multiply"); tap("4"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "20")
        // Do not use enter() here. It clears the display before typing.
        tap("7")
        XCTAssertEqual(calculatorReadout.value as? String, "7")
    }

    func testCalculatorShortTapEvaluatesWhileHoldPreservesAnOrdinaryExpression() {
        app.launch()
        enter("7"); tap("Add"); tap("4")
        // Exercise both sides of the half-second threshold without a private input.
        holdEquals()
        XCTAssertEqual(calculatorReadout.value as? String, "7+4")
        XCTAssertTrue(app.buttons["Equals"].isHittable)
        tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "11")
    }

    func testCalculatorHeldNumberStaysPrivateThroughMathAndMemory() {
        app.launch()
        tap("Calculator mode"); tap("Scientific Calculator")
        enter("123456789012"); holdEquals()
        assertMasked()
        tap("Equals"); tap("3"); tap("Change sign")
        tap("Delete last character"); tap("Delete last character")
        app.buttons[")"].tap(); tap("Change sign")
        XCTAssertEqual(calculatorReadout.value as? String, "0")
        enter("123456789012"); holdEquals()
        assertMasked()
        tap("Add"); tap("1"); tap("Equals")
        assertMasked()
        enter("123456"); holdEquals()
        tap("Delete last character")
        assertMasked()
        tap("Add"); tap("1"); tap("Equals")
        assertMasked()
        app.buttons["m+"].tap()
        enter(""); app.buttons["mr"].tap()
        assertMasked()
        tap("Add"); tap("1"); tap("Equals")
        assertMasked()
        tap("History")
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["history.copy"].firstMatch.exists)
        XCTAssertFalse(app.buttons["history.equation"].firstMatch.exists)
        tap("Done")
        app.buttons["mc"].tap()
        enter("2"); tap("Add"); tap("3"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        tap("History")
        XCTAssertTrue(app.buttons["history.copy"].firstMatch.waitForExistence(timeout: 5))
        tap("Done")
    }

    func testCalculatorChainsAcrossRotation() throws {
        launchBasicPortrait()
        enter("2"); tap("Add"); tap("3"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        try captureCalculator("basic-tall")
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        rotateCalculator(wide: true)
        // The basic keypad and toolbar must be usable at the same time, without a scroll.
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 8))
        for key in ["History", "Settings", "Calculator mode", "Clear all", "1", "0", "Multiply", "Equals"] {
            let button = app.buttons[key].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), key)
            XCTAssertTrue(button.isHittable, key)
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.9, key)
            XCTAssertGreaterThanOrEqual(button.frame.width, 43.9, key)
        }
        try captureCalculator("basic-wide")
        XCTAssertLessThan(app.buttons["Calculator mode"].frame.maxX, app.buttons["Delete last character"].frame.minX)
        XCTAssertLessThan(calculatorReadout.frame.maxX, app.buttons["1"].frame.minX)
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        tap("Multiply"); tap("4"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "20")
        rotateCalculator(wide: false)
        XCTAssertTrue(calculatorReadout.waitForExistence(timeout: 12))
        XCTAssertEqual(calculatorReadout.value as? String, "20")
        tap("7")
        XCTAssertEqual(calculatorReadout.value as? String, "7")
    }

    func testCalculatorScientificReciprocalAndClearingAnExponent() {
        launchBasicPortrait()
        tap("Calculator mode")
        tap("Scientific Calculator")
        XCTAssertTrue(app.buttons["reciprocal"].waitForExistence(timeout: 8))
        enter("12")
        app.buttons["Divide"].tap()
        app.buttons["3"].tap()
        app.buttons["reciprocal"].tap()
        app.buttons["Equals"].tap()
        XCTAssertEqual(calculatorReadout.value as? String, "36")
        enter("18")
        for key in ["Add", "1", "EE", "Subtract", "3"] {
            app.buttons[key].tap()
        }
        app.buttons["Clear all"].press(forDuration: 0.8)
        let clear = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Clear Current Entry'")
        ).firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        XCTAssertTrue(clear.isHittable)
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
        XCTAssertEqual(calculatorReadout.value as? String, "18+")
        app.buttons["2"].tap()
        app.buttons["Equals"].tap()
        XCTAssertEqual(calculatorReadout.value as? String, "20")
        tap("Calculator mode")
        tap("Basic Calculator")
        XCTAssertTrue(app.buttons["reciprocal"].waitForNonExistence(timeout: 8))
    }

    func testCalculatorScientificFunctionsAndLandscape() throws {
        launchBasicPortrait()
        tap("Calculator mode"); tap("Scientific Calculator")
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        let keys = ["(", ")", "mc", "m+", "m−", "mr", "2nd", "square", "cube", "^", "exp", "ten",
                    "reciprocal", "sqrt", "cbrt", "root", "ln", "log", "factorial", "sin", "cos", "tan",
                    "e", "EE", "Rand", "sinh", "cosh", "tanh", "π", "DEG"]
        func checkKeys() {
            for name in keys {
                let key = app.buttons[name].firstMatch
                XCTAssertTrue(key.isHittable, name)
                XCTAssertGreaterThanOrEqual(key.frame.width, 43.9, name)
                XCTAssertGreaterThanOrEqual(key.frame.height, 43.9, name)
            }
        }
        XCTAssertTrue(app.buttons["sin"].waitForExistence(timeout: 8))
        checkKeys()
        try captureCalculator("science-tall")
        enter("30"); app.buttons["sin"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "0.5")
        app.buttons["2nd"].tap(); app.buttons["asin"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "30")
        app.buttons["2nd"].tap(); app.buttons["m+"].tap()
        enter("2"); app.buttons["m−"].tap()
        rotateCalculator(wide: true)
        checkKeys()
        try captureCalculator("science-wide")
        XCTAssertEqual(app.buttons["("].frame.minY, app.buttons["Clear all"].frame.minY, accuracy: 1)
        XCTAssertEqual(app.buttons["DEG"].frame.maxY, app.buttons["Equals"].frame.maxY, accuracy: 1)
        XCTAssertLessThan(app.buttons["DEG"].frame.maxX, app.buttons["1"].frame.minX)
        enter(""); app.buttons["mr"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "28")
        app.buttons["mc"].tap()
        enter("5"); app.buttons["factorial"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "120")
        enter("27"); app.buttons["root"].tap(); tap("3"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "3")
        app.buttons["square"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "9")
        rotateCalculator(wide: false)
        XCTAssertTrue(app.buttons["sin"].waitForExistence(timeout: 8))
        XCTAssertEqual(calculatorReadout.value as? String, "9")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["sin"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.buttons["Calculator mode"].firstMatch.value as? String, "Scientific")
        XCTAssertEqual(calculatorReadout.value as? String, "0")
        tap("Calculator mode"); tap("Basic Calculator")
        XCTAssertTrue(app.buttons["sin"].waitForNonExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.buttons["Calculator mode"].firstMatch.value as? String, "Basic")
        XCTAssertFalse(app.buttons["sin"].exists)
    }

    func assertMasked(_ expectedValue: String = "Number entered", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(calculatorReadout.value as? String, expectedValue, file: file, line: line)
        let digits = "123456"
        let matches = NSPredicate(format: "label CONTAINS %@", digits)
        XCTAssertFalse(app.staticTexts.matching(matches).firstMatch.exists, file: file, line: line)
        XCTAssertFalse(app.descendants(matching: .any).matching(matches).firstMatch.exists, file: file, line: line)
        let rawValue = NSPredicate(format: "value CONTAINS %@", digits)
        XCTAssertFalse(app.staticTexts.matching(rawValue).firstMatch.exists, file: file, line: line)
        XCTAssertFalse(app.textViews.matching(rawValue).firstMatch.exists, file: file, line: line)
    }

    func testCalculatorEqualsDistinguishesEvaluationFromFreshSetup() {
        app.launch()
        let equals = app.buttons.matching(identifier: "Equals")
        XCTAssertTrue(equals.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(equals.count, 1)
        XCTAssertTrue(equals.firstMatch.isHittable)
        enter("123456")
        assertMasked()
        tap("Change sign")
        assertMasked()
        tap("Equals")
        assertMasked()
        tap("Equals")
        assertMasked()
        enter("123456")
        tap("Change sign")
        tap(".")
        assertMasked()
        tap("Equals")
        assertMasked("Check the expression.")
        tap("Delete last character")
        assertMasked()
        enter("123456")
        tap(".")
        assertMasked()
        tap("0")
        tap("Equals")
        assertMasked()
        tap("Calculator mode")
        tap("Scientific Calculator")
        enter("123456")
        app.buttons["EE"].tap()
        tap("0")
        tap("Equals")
        assertMasked()
        enter("123456")
        app.buttons[")"].tap()
        tap("Equals")
        assertMasked("Check the expression.")
        tap("Delete last character")
        assertMasked()
        tap("Calculator mode")
        tap("Basic Calculator")
        enter("160160")
        tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "Number entered")
        holdEquals()
        XCTAssertFalse(app.staticTexts["A space of your own."].exists)
        enter("160160")
        XCTAssertEqual(calculatorReadout.value as? String, "Number entered")
        holdEquals()
        XCTAssertEqual(calculatorReadout.value as? String, "Number entered")
        XCTAssertFalse(app.staticTexts["A space of your own."].exists)
        enter("")
        holdEquals()
        XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 15))
    }

    func testCalculatorDecimalPointAndRoundingInCommaDecimalRegion() {
        app.launchArguments += ["-AppleLocale", "fr_FR"]
        app.launch()
        enter("0"); tap("."); tap("1"); tap("Add"); tap("0"); tap("."); tap("2"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "0.3")
        tap("Multiply"); tap("1"); tap("0"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "3")
    }

    func testCalculatorNestedDivideByZeroShowsErrorAndAllowsCorrection() {
        app.launch()
        tap("Calculator mode"); tap("Scientific Calculator")
        enter("1"); tap("Divide"); app.buttons["("].tap(); tap("1"); tap("Divide"); tap("0"); app.buttons[")"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "Result is undefined.")
        tap("Delete last character"); tap("Delete last character"); tap("4"); app.buttons[")"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "4")
        tap("Calculator mode"); tap("Basic Calculator")
    }
}
