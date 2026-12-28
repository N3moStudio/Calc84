import XCTest

extension Calc84UITests {
    /// Isolate independent methods from an earlier interrupted rotation.
    /// Only the initial launch is normalized. Relaunch assertions use the real
    /// saved mode without forcing a default or changing launch arguments.
    func launchBasicPortrait(expectScientificDefault: Bool = false) {
        app.launch()
        // Distinguish a stalled cold launch from a missing calculator control.
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 20))
        rotateCalculator(wide: false)
        let sine = app.buttons["sin"].firstMatch
        if expectScientificDefault {
            // Only the isolated first-launch journey may assume an unset preference.
            XCTAssertTrue(sine.waitForExistence(timeout: 5))
            XCTAssertTrue(sine.isHittable)
            XCTAssertEqual(app.buttons["Calculator mode"].firstMatch.value as? String, "Scientific")
        }
        if sine.exists {
            tap("Calculator mode"); tap("Basic Calculator")
            XCTAssertTrue(sine.waitForNonExistence(timeout: 8))
            XCTAssertTrue(app.buttons["Equals"].isHittable, "Equals after selecting Basic")
            XCTAssertTrue(app.buttons["Clear all"].isHittable, "Clear after selecting Basic")
        }
        XCTAssertLessThan(app.windows.firstMatch.frame.width, app.windows.firstMatch.frame.height)
    }

    /// The review always uses a fresh simulator. Go straight to first setup.
    func startReviewLibrary() {
        enter("")
        let screen = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        XCTAssertEqual(screen.value as? String, "0")
        XCTAssertTrue(app.buttons["Equals"].isHittable)
        holdEquals()
        XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 30))
        createDisposableLibrary()
    }

    /// Use the keypad itself as the layout witness. The toolbar and the
    /// accessibility frame of a toolbar button can move independently of it.
    func rotateCalculator(wide: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let device = XCUIDevice.shared
        let scientific = app.buttons["sin"].firstMatch.exists
        let first = app.buttons["1"].firstMatch
        let equals = app.buttons["Equals"].firstMatch
        let readout = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        let left = scientific ? app.buttons["("].firstMatch : readout
        let right = scientific ? app.buttons["Clear all"].firstMatch : first
        XCTAssertTrue(left.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(right.isHittable && equals.isHittable, file: file, line: line)
        device.orientation = wide ? .landscapeLeft : .portrait
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        var observed = ""
        repeat {
            let window = app.windows.firstMatch.frame
            let a = left.frame
            let b = right.frame
            let arranged = wide ? (a.maxX < b.minX && (!scientific || abs(a.minY - b.minY) <= 1))
                                : a.maxY < b.minY
            let bounds = wide ? window.width > window.height : window.width < window.height
            let ready = equals.isHittable
            let code = "QA_ROTATION \(Int(window.width))x\(Int(window.height)) layout=\(arranged) equals=\(ready)"
            if code != observed { print(code); observed = code }
            if bounds && arranged && ready {
                Thread.sleep(forTimeInterval: 0.4)
                if app.windows.firstMatch.frame == window && left.frame == a && right.frame == b &&
                    equals.isHittable { return }
            }
            Thread.sleep(forTimeInterval: 0.25)
        } while ProcessInfo.processInfo.systemUptime < deadline
        XCTFail(wide ? "Landscape calculator did not settle" : "Portrait calculator did not settle", file: file, line: line)
    }
}
