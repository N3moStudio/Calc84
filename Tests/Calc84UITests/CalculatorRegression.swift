import XCTest

extension Calc84UITests {
    private var calculatorReadout: XCUIElement {
        app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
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

    func testCalculatorChainsAcrossRotation() {
        app.launch()
        enter("2"); tap("Add"); tap("3"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        device.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(15)
        while app.frame.width <= app.frame.height && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        // The basic keypad and toolbar must be usable at the same time, without a scroll.
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 8))
        for key in ["History", "Settings", "Calculator mode", "Clear all", "1", "0", "Multiply", "Equals"] {
            let button = app.buttons[key].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), key)
            XCTAssertTrue(button.isHittable, key)
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.9, key)
            XCTAssertGreaterThanOrEqual(button.frame.width, 43.9, key)
        }
        XCTAssertLessThan(calculatorReadout.frame.midX, app.buttons["1"].frame.minX)
        XCTAssertEqual(calculatorReadout.value as? String, "5")
        tap("Multiply"); tap("4"); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "20")
        device.orientation = .portrait
        XCTAssertTrue(calculatorReadout.waitForExistence(timeout: 12))
        XCTAssertEqual(calculatorReadout.value as? String, "20")
        tap("7")
        XCTAssertEqual(calculatorReadout.value as? String, "7")
    }

    func testCalculatorScientificFunctionsAndLandscape() {
        app.launch()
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
        enter("30"); app.buttons["sin"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "0.5")
        app.buttons["2nd"].tap(); app.buttons["asin"].tap(); tap("Equals")
        XCTAssertEqual(calculatorReadout.value as? String, "30")
        app.buttons["2nd"].tap(); app.buttons["m+"].tap()
        enter("2"); app.buttons["m−"].tap()
        device.orientation = .landscapeLeft
        let deadline = Date().addingTimeInterval(15)
        while app.frame.width <= app.frame.height && Date() < deadline { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        checkKeys()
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
        device.orientation = .portrait
        XCTAssertTrue(app.buttons["sin"].waitForExistence(timeout: 8))
        XCTAssertEqual(calculatorReadout.value as? String, "9")
    }

    func testCalculatorEqualsDistinguishesEvaluationFromFreshSetup() {
        app.launch()
        let equals = app.buttons.matching(identifier: "Equals")
        XCTAssertTrue(equals.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(equals.count, 1)
        XCTAssertTrue(equals.firstMatch.isHittable)
        enter("160160")
        tap("Equals")
        holdEquals()
        XCTAssertFalse(app.staticTexts["A space of your own."].exists)
        enter("160160")
        holdEquals()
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
    }
}
