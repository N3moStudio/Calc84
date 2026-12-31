import XCTest
import UIKit

extension Calc84UITests {
    // Each order journey starts with its own disposable library. A failure in
    // the multi-switch confirmation flow must not mask a grid regression.
    func testHiddenOrderWalkthrough() throws {
        try selectTwoSeededPhotos()
        app.buttons["library.protect"].firstMatch.tap()
        let sheet = app.navigationBars["Protect"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 6))
        try hideSelectedPreviews()
        sheet.buttons["Done"].tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 6))
        let hidden = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hidden photo'"))
        XCTAssertTrue(hidden.element(boundBy: 1).waitForExistence(timeout: 6))
        tap("Cancel")
        let menu = app.buttons["hidden.sortMenu"].firstMatch
        openOrderMenu("Hidden", menu: menu)
        try captureCalculator("walk-hidden-menu")
        let editor = openOrderEditor()
        try moveSecondHiddenRowAboveFirst()
        XCTAssertFalse(app.staticTexts["Classic.png"].exists)
        try captureCalculator("walk-hidden-order")
        saveOrderAndRelaunch(editor, menu: menu)
        openOrderMenu("Hidden", menu: menu, restored: true)
        try captureCalculator("walk-hidden-restored")
    }


    private func moveSecondHiddenRowAboveFirst() throws {
        func hiddenRow(_ position: Int) -> XCUIElement {
            let label = "Hidden photo " + String(position)
            return app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        }
        let first = hiddenRow(1), second = hiddenRow(2)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        // The native grip is centered 50 pt from the trailing
        // edge on this reference phone. Derive the row centers from AX.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let x = app.frame.width - 50
        let grip = try calculatorPixels(at: CGPoint(x: app.frame.maxX - 50, y: second.frame.midY))
        let brightest = try XCTUnwrap(grip.max())
        let darkest = try XCTUnwrap(grip.min())
        // On the black reference appearance the old gray-on-gray grip had
        // a range of only 60 levels. Leave room for antialiasing at 3x.
        XCTAssertGreaterThan(Int(brightest) - Int(darkest), 90)
        let start = origin.withOffset(CGVector(dx: x, dy: second.frame.midY))
        let end = origin.withOffset(CGVector(dx: x, dy: first.frame.midY - 5))
        // Begin above the system long-press threshold, then actually drag
        // across the preceding row. Never substitute the VoiceOver action.
        start.press(forDuration: 0.75, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.35)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            first.exists && second.exists && second.frame.midY < first.frame.midY
        }, object: nil)
        let result = XCTWaiter.wait(for: [moved], timeout: 5)
        if result != .completed {
            // Coordinates only, never a private identifier or source label.
            let top = first.exists ? Int(first.frame.midY) : -1
            let bottom = second.exists ? Int(second.frame.midY) : -1
            print("QA_ORDER firstY=\(top) secondY=\(bottom)")
        }
        XCTAssertEqual(result, .completed)
    }

    private func orderControl(_ button: XCUIElement, value: String? = nil,
                              file: StaticString = #filePath, line: UInt = #line) {
        let available = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            button.exists && button.isHittable && button.isEnabled &&
            (value == nil || button.value as? String == value)
        }, object: nil)
        let result = XCTWaiter.wait(for: [available], timeout: 10)
        if result != .completed {
            let exists = button.exists
            print("QA_TARGET line=\(line) exists=\(exists) enabled=\(exists && button.isEnabled) hit=\(exists && button.isHittable)")
        }
        XCTAssertEqual(result, .completed, file: file, line: line)
    }

    func openOrderMenu(_ name: String, menu: XCUIElement, restored: Bool = false) {
        let library = app.buttons["library.filterMenu"].firstMatch
        orderControl(library, value: "All, Date Captured, oldest first")
        let collections = app.tabBars.firstMatch.buttons["Collections"]
        orderControl(collections)
        collections.tap()
        let shortcut = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
        orderControl(shortcut)
        shortcut.tap()
        orderControl(menu, value: restored ? "Custom Order" : "Date Captured, newest first")
        XCTAssertGreaterThanOrEqual(min(menu.frame.width, menu.frame.height), 43.9)
        menu.tap()
        for label in ["Date Imported", "Date Captured", "Newest First", "Oldest First", "Custom Order"] {
            orderControl(app.buttons[label].firstMatch)
        }
        if restored { orderControl(app.buttons["Reorder Snaps"].firstMatch) }
    }

    func openOrderEditor() -> XCUIElement {
        app.buttons["Custom Order"].firstMatch.tap()
        let editor = app.navigationBars["Custom Order"]
        orderControl(editor.buttons["Save"])
        orderControl(editor.buttons["Cancel"])
        return editor
    }

    func saveOrderAndRelaunch(_ editor: XCUIElement, menu: XCUIElement) {
        editor.buttons["Save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        orderControl(menu, value: "Custom Order")
        app.terminate()
        app.launch()
        orderControl(app.buttons["Equals"])
        enter("963852"); holdEquals()
    }
}
