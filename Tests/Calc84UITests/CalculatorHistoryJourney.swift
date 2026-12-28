import XCTest

extension Calc84UITests {
    func testCalculatorHistoryCopyButtonLeavesTheEntryAndHistoryIntact() throws {
        // The medium detent is a portrait, standard text-size assertion.
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        launchBasicPortrait()
        let window = app.windows.firstMatch
        let portrait = window.frame
        XCTAssertLessThan(portrait.width, portrait.height)
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        enter("9"); tap("Multiply"); tap("4"); tap("Equals")
        XCTAssertEqual(display.value as? String, "36")
        enter("81")
        XCTAssertEqual(display.value as? String, "81")
        tap("History")
        let bar = app.navigationBars["History"].firstMatch
        let copy = app.buttons["history.copy"].firstMatch
        let equation = app.buttons["history.equation"].firstMatch
        let result = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "9×4")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(copy.waitForExistence(timeout: 8))
        XCTAssertTrue(equation.waitForExistence(timeout: 5))
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        // The floating sheet can still be scaling after its controls appear.
        // Wait for stationary frames independently of the expected detent.
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        var previous = [CGRect]()
        var settled = false
        repeat {
            let frames = [window.frame, bar.frame, result.frame, equation.frame, copy.frame]
            if frames == previous, window.frame == portrait, copy.isHittable, equation.isHittable {
                settled = true
                break
            }
            previous = frames
            Thread.sleep(forTimeInterval: 0.25)
        } while ProcessInfo.processInfo.systemUptime < deadline
        let top = bar.frame.minY - portrait.minY
        print("QA_HISTORY \(Int(portrait.width))x\(Int(portrait.height)) top=\(Int(top))")
        XCTAssertTrue(settled, "History did not settle in the portrait calculator window")
        XCTAssertEqual(window.frame, portrait)
        XCTAssertTrue(copy.isHittable)
        XCTAssertGreaterThanOrEqual(copy.frame.height, 43.9)
        XCTAssertGreaterThanOrEqual(copy.frame.width, 43.9)
        XCTAssertEqual(copy.value as? String, "36")
        XCTAssertTrue(equation.isHittable)
        XCTAssertGreaterThanOrEqual(equation.frame.height, 43.9)
        XCTAssertGreaterThanOrEqual(equation.frame.width, 43.9)
        XCTAssertTrue(result.isHittable)
        XCTAssertGreaterThanOrEqual(result.frame.height, 43.9)
        XCTAssertEqual(equation.value as? String, "9×4 = 36")
        XCTAssertEqual(app.buttons.matching(identifier: "history.equation").count, 1)
        try captureCalculator("history")
        XCTAssertGreaterThan(top, portrait.height * 0.32)
        XCTAssertLessThan(top, portrait.height * 0.65)
        equation.tap()
        XCTAssertTrue(copy.isHittable)
        XCTAssertEqual(copy.value as? String, "36")
        copy.tap()
        XCTAssertTrue(app.navigationBars["History"].isHittable)
        XCTAssertTrue(copy.exists)
        XCTAssertEqual(equation.value as? String, "9×4 = 36")
        tap("Done")
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertTrue(display.waitForExistence(timeout: 5))
        XCTAssertEqual(display.value as? String, "81")
    }

    func testCalculatorBasicAndScientificKeySizes() {
        launchBasicPortrait()
        let one = app.buttons["1"].firstMatch
        let two = app.buttons["2"].firstMatch
        let delete = app.buttons["Delete last character"].firstMatch
        let clear = app.buttons["Clear all"].firstMatch
        XCTAssertTrue(one.waitForExistence(timeout: 12))
        let basic = one.frame
        XCTAssertGreaterThanOrEqual(min(basic.width, basic.height), 43.9)
        XCTAssertLessThanOrEqual(basic.width / basic.height, 1.09)
        if abs(app.frame.width - 402) <= 1 || abs(app.frame.width - 440) <= 1 {
            let maxPhone = app.frame.width > 430
            XCTAssertEqual(basic.width, maxPhone ? 96 : 86.5, accuracy: 1)
            XCTAssertEqual(basic.height, maxPhone ? 90 : 81, accuracy: 1)
            XCTAssertEqual(basic.minX, 16, accuracy: 1)
            XCTAssertEqual(two.frame.minX - basic.maxX, 8, accuracy: 1)
            XCTAssertEqual(basic.minY - app.buttons["4"].frame.maxY, 8, accuracy: 1)
            let equals = app.buttons["Equals"].frame
            XCTAssertEqual(equals.maxX, app.frame.width - 16, accuracy: 1)
            XCTAssertEqual(equals.maxY - delete.frame.minY, maxPhone ? 482 : 437, accuracy: 1)
            if maxPhone {
                XCTAssertEqual(app.frame.maxY - equals.maxY, 62, accuracy: 3)
                XCTAssertEqual(delete.frame.minY, 412, accuracy: 3)
            }
        }
        XCTAssertGreaterThan(two.frame.minX - basic.maxX, 4)
        XCTAssertGreaterThan(clear.frame.minX - delete.frame.maxX, 4)
        XCTAssertEqual(delete.frame.width, basic.width, accuracy: 1)
        tap("Calculator mode"); tap("Scientific Calculator")
        let sine = app.buttons["sin"].firstMatch
        let degrees = app.buttons["DEG"].firstMatch
        XCTAssertTrue(sine.waitForExistence(timeout: 6))
        XCTAssertTrue(sine.isHittable && degrees.isHittable)
        XCTAssertGreaterThanOrEqual(sine.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(sine.frame.height, 43.9)
        XCTAssertEqual(sine.frame.height, one.frame.height, accuracy: 1)
        let left = app.buttons["("].firstMatch
        let right = app.buttons["mr"].firstMatch
        XCTAssertTrue(left.isHittable && right.isHittable)
        XCTAssertEqual(left.frame.minX, one.frame.minX, accuracy: 1)
        XCTAssertEqual(sine.frame.minX, app.buttons[")"].frame.minX, accuracy: 1)
        XCTAssertEqual(right.frame.maxX, degrees.frame.maxX, accuracy: 1)
        let gap = app.buttons[")"].frame.minX - left.frame.maxX
        XCTAssertEqual(degrees.frame.minY - left.frame.minY, 4 * (left.frame.height + gap), accuracy: 5)
        XCTAssertEqual(left.frame.height, one.frame.height, accuracy: 1)
        XCTAssertGreaterThanOrEqual(one.frame.height, 43.9)
        XCTAssertLessThanOrEqual(one.frame.height, 55)
        XCTAssertEqual(degrees.frame.maxX, app.buttons["Equals"].frame.maxX, accuracy: 1)
        XCTAssertLessThan(one.frame.height, basic.height)
        XCTAssertLessThan(sine.frame.width, one.frame.width)
        XCTAssertTrue(app.buttons["Equals"].isHittable)
        tap("Calculator mode"); tap("Basic Calculator")
        XCTAssertEqual(one.frame.height, basic.height, accuracy: 1)
    }

    func testCalculatorHistoryClearRequiresConfirmationAndPreservesCurrentEntry() {
        launchBasicPortrait()
        tap("7"); tap("Add"); tap("6"); tap("Equals")
        enter("42")
        tap("History")
        let record = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "7+6")).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        tap("Clear")
        let prompt = app.alerts.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.buttons["Cancel"].tap()
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        tap("Clear")
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        prompt.buttons["Clear History"].tap()
        XCTAssertTrue(record.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Clear"].isEnabled)
        tap("Done")
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        XCTAssertTrue(display.waitForExistence(timeout: 5))
        XCTAssertEqual(display.value as? String, "42")
    }

    func testCalculatorDoubleTapKeepsNativeSelectionForKeypadReplacement() {
        app.launch()
        enter("123456")
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        XCTAssertTrue(display.waitForExistence(timeout: 5))
        // Password-length direct entries are redacted, but selection and replacement still work.
        XCTAssertEqual(display.value as? String, "Number entered")
        XCTAssertFalse(display.label.contains("123456"))
        func requireValue(_ value: String, on element: XCUIElement, line: UInt = #line) {
            let state = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 5), .completed, file: #filePath, line: line)
        }
        let delete = app.buttons["Delete at caret"].firstMatch
        display.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).doubleTap()
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        requireValue("6 characters selected", on: delete)
        assertMasked()
        tap("9")
        requireValue("9", on: display)
        XCTAssertEqual(display.value as? String, "9", "A keypad digit should replace the natively selected number")
        tap("8"); tap("7")
        XCTAssertEqual(display.value as? String, "987")
        display.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).doubleTap()
        requireValue("3 characters selected", on: delete)
        tap("Delete at caret")
        requireValue("0", on: display)
        XCTAssertEqual(display.value as? String, "0")
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    func testCalculatorCopiesAHistoryResultWithoutInterruptingTheCurrentEntry() {
        app.launch()
        tap("7"); tap("Add"); tap("6"); tap("Equals")
        enter("42")

        tap("History")
        let history = app.navigationBars["History"]
        let record = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "7+6")).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        record.press(forDuration: 0.7)
        tap("Copy Result")
        XCTAssertTrue(history.isHittable)
        tap("Done")

        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        XCTAssertEqual(display.value as? String, "42")

        tap("History")
        record.tap()
        XCTAssertEqual(display.value as? String, "13")
        tap("Delete last character")
        tap("Delete last character")
        XCTAssertEqual(display.value as? String, "0")
    }

    func testCalculatorEditsHistoryInItsOriginalMode() {
        app.launch()
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        let originalExpression = "sin(30)+1"
        let sine = app.buttons["sin"].firstMatch
        let degrees = app.buttons["DEG"].firstMatch
        let history = app.navigationBars["History"].firstMatch
        let equation = app.buttons["history.equation"].firstMatch

        tap("Calculator mode"); tap("Scientific Calculator")
        // Changing pads replaces the keypad. Check the controls after the
        // menu releases focus, then distinguish input from a missing record.
        XCTAssertTrue(app.buttons["Close calculator menu"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(sine.waitForExistence(timeout: 6))
        XCTAssertTrue(sine.isHittable && degrees.isHittable)
        XCTAssertTrue(display.value as? String == "0")
        sine.tap()
        XCTAssertTrue(display.value as? String == "sin(")
        app.buttons["3"].tap(); app.buttons["0"].tap(); app.buttons[")"].tap()
        XCTAssertTrue(display.value as? String == "sin(30)")
        tap("Add"); app.buttons["1"].tap()
        XCTAssertTrue(display.value as? String == originalExpression)
        tap("Equals")
        XCTAssertTrue(display.value as? String == "1.5")
        degrees.tap()
        XCTAssertTrue(app.buttons["RAD"].waitForExistence(timeout: 5))
        tap("Calculator mode"); tap("Basic Calculator")
        XCTAssertTrue(sine.waitForNonExistence(timeout: 6))
        XCTAssertEqual(app.buttons["Calculator mode"].firstMatch.value as? String, "Basic")
        XCTAssertTrue(display.value as? String == "1.5")

        tap("History")
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        XCTAssertTrue(equation.waitForExistence(timeout: 5))
        XCTAssertTrue(equation.value as? String == originalExpression + " = 1.5")
        let record = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", originalExpression)).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertTrue(record.isHittable)
        record.press(forDuration: 0.7)
        tap("Edit Expression")

        XCTAssertTrue(history.waitForNonExistence(timeout: 5))
        XCTAssertEqual(display.value as? String, originalExpression)
        XCTAssertTrue(degrees.isHittable && sine.isHittable)
        tap("Delete at caret"); app.buttons["2"].tap()
        XCTAssertTrue(display.value as? String == "sin(30)+2")
        tap("Equals")
        XCTAssertEqual(display.value as? String, "2.5")

        tap("History")
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "history.equation").count, 2)
        XCTAssertTrue(equation.value as? String == "sin(30)+2 = 2.5")
        tap("Done")
        tap("Calculator mode"); tap("Basic Calculator")
    }
}
