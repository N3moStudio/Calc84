import XCTest

extension Calc84UITests {
    /// The unlocked photo fixture should have a date between the two top
    /// controls, and five separate actions within reach at the bottom.
    func checkViewerPhotoControls() throws {
        let close = app.buttons["media.viewer.close"]
        let menu = app.buttons["Snap Options"]
        let date = app.descendants(matching: .any).matching(identifier: "media.viewer.date").firstMatch
        waitForStableControl(close)
        waitForInteractive(menu)
        XCTAssertTrue(date.waitForExistence(timeout: 5))
        XCTAssertTrue(["Date taken unknown", "Date taken"].contains(date.label))
        XCTAssertFalse(date.label.contains("Imported"))
        XCTAssertFalse(try XCTUnwrap(date.value as? String).isEmpty)
        XCTAssertLessThanOrEqual(close.frame.maxX, date.frame.minX)
        XCTAssertLessThanOrEqual(date.frame.maxX, menu.frame.minX)
        XCTAssertLessThan(date.frame.maxY, app.frame.midY)
        let actions = [("share", "Share"), ("favorite", "Add to Favs"), ("details", "Show Details"),
                       ("adjust", "Edit Date & Location"), ("delete", "Delete")]
        var trailing = app.frame.minX
        var row: CGFloat?
        for (id, label) in actions {
            let action = app.buttons["media.viewer." + id]
            waitForInteractive(action)
            XCTAssertEqual(action.label, label)
            let frame = action.frame
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 43.9)
            XCTAssertGreaterThanOrEqual(frame.minX, trailing - 0.5)
            XCTAssertGreaterThan(frame.minY, app.frame.midY)
            XCTAssertLessThanOrEqual(frame.maxY, app.frame.maxY)
            if let row { XCTAssertEqual(frame.midY, row, accuracy: 1) }
            row = frame.midY
            trailing = frame.maxX
        }
        XCTAssertLessThanOrEqual(trailing, app.frame.maxX)
    }

    func checkMediumDetails() {
        let bar = app.navigationBars["Details"]
        waitForStableControl(bar.buttons["Done"])
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(bar.frame.minY, window.minY + window.height * 0.28)
        XCTAssertLessThan(bar.frame.minY, window.minY + window.height * 0.7)
        let tags = app.buttons["media.editTags"].firstMatch
        waitForInteractive(tags)
        XCTAssertEqual(tags.label, "Add or Edit Tags")
        XCTAssertGreaterThanOrEqual(tags.frame.minY, bar.frame.maxY - 1)
        XCTAssertLessThan(tags.frame.maxY, window.maxY - 34)
    }

    /// Start on the actual Details sheet, even on a taller phone. A fixed
    /// scroll can return to the medium detent without ever moving its list.
    func revealDetailsControl(_ control: XCUIElement) {
        let window = app.windows.firstMatch
        let bar = app.navigationBars["Details"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10))
        func ready() -> Bool {
            guard bar.exists, control.exists, control.isEnabled, control.isHittable else { return false }
            return control.frame.minY >= bar.frame.maxY && control.frame.maxY < window.frame.maxY - 34
        }
        func measure() {
            guard bar.exists else { return }
            let row = control.exists ? Int(control.frame.midY) : -1
            print("QA_DETAILS bar=\(Int(bar.frame.minY)) row=\(row) ready=\(ready())")
        }
        measure()
        if !ready(), bar.frame.minY > window.frame.height * 0.28 {
            let grip = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            let top = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            grip.press(forDuration: 0.05, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.2)
            let expanded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                bar.exists && bar.frame.minY < window.frame.height * 0.28
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expanded], timeout: 5), .completed)
            waitForStableControl(bar.buttons["Done"])
            measure()
        }
        for _ in 0..<3 where !ready() {
            XCTAssertTrue(bar.exists)
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.8))
            let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            measure()
        }
        XCTAssertTrue(ready(), "Control outside the Details sheet or disabled")
        let frame = control.frame
        XCTAssertEqual(control.frame, frame)
    }

    func verifyPreviewReturnsToPhoto(_ photo: XCUIElement) throws {
        let originalLabel = photo.label
        photo.tap()
        let options = app.buttons["Snap Options"]
        XCTAssertTrue(options.waitForExistence(timeout: 10))

        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.63))
        let details = app.navigationBars["Details"]
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -22)),
                    withVelocity: .slow, thenHoldForDuration: 0.35)
        XCTAssertFalse(details.exists)
        XCTAssertTrue(options.isHittable)

        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -110)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        capture("viewer-details")
        // Move the sheet a short distance, pause, and let the native detent settle.
        // This exercises a cancelled pull. A physical same-contact direction change
        // is a separate check from the one-segment drag exposed by XCUICoordinate.
        let handle = details.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        handle.press(forDuration: 0.05, thenDragTo: handle.withOffset(CGVector(dx: 0, dy: 24)),
                     withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.buttons["Done"].isHittable)
        tap("Done")
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertTrue(details.waitForNonExistence(timeout: 5))
        let close = app.buttons["media.viewer.close"]
        XCTAssertTrue(close.isHittable)
        XCTAssertGreaterThanOrEqual(close.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(close.frame.height, 43.9)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "The viewer stayed open after Close")
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertTrue(photo.isHittable)
        XCTAssertEqual(photo.label, originalLabel)
    }
}
