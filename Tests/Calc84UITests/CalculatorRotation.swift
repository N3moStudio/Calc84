import XCTest

extension Calc84UITests {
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

    /// Capture the entire display. Cropping to the application can use a stale
    /// portrait rectangle even after the keypad and the app frame have rotated.
    func recordWideCalculator() {
        let screen = XCUIScreen.main
        for _ in 0..<5 {
            guard app.state == .runningForeground,
                  !app.alerts.firstMatch.exists, !app.keyboards.firstMatch.exists,
                  !XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists,
                  app.buttons["sin"].exists, app.buttons["Equals"].isHittable else {
                XCTFail("Unexpected calculator state during rotation")
                return
            }
            let capture = screen.screenshot()
            if capture.image.size.width > capture.image.size.height {
                let evidence = XCTAttachment(screenshot: capture)
                evidence.name = "review-scientific-wide"
                evidence.lifetime = .keepAlways
                add(evidence)
                return
            }
            Thread.sleep(forTimeInterval: 0.6)
        }
        XCTFail("The simulator did not produce a full landscape screenshot")
    }

    /// A fresh CoreSimulator can ignore the first orientation message during a menu
    /// transition. Verify the app frame and key positions, then wait for rotation to finish.
    func rotateCalculator(wide: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let device = XCUIDevice.shared
        for attempt in 0..<3 {
            if attempt > 0 {
                device.orientation = wide ? .portrait : .landscapeRight
                Thread.sleep(forTimeInterval: 0.8)
            }
            if wide {
                device.orientation = attempt == 1 ? .landscapeRight : .landscapeLeft
            } else {
                device.orientation = .portrait
            }
            let deadline = Date().addingTimeInterval(12)
            while Date() < deadline {
                let frame = app.frame
                let window = app.windows.firstMatch.frame
                let horizontal = app.buttons["1"].firstMatch.frame.minX > app.buttons["History"].firstMatch.frame.maxX + 80
                if (wide ? max(frame.width - frame.height, window.width - window.height) > 0
                         : min(frame.width - frame.height, window.width - window.height) < 0),
                   horizontal == wide, app.buttons["Equals"].firstMatch.isHittable {
                    Thread.sleep(forTimeInterval: 0.8)
                    if app.frame == frame && app.windows.firstMatch.frame == window { return }
                }
                Thread.sleep(forTimeInterval: 0.25)
            }
        }
        XCTFail(wide ? "Landscape calculator did not settle" : "Portrait calculator did not settle", file: file, line: line)
    }
}
