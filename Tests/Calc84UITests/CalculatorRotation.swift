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
                let size = app.windows.firstMatch.frame.size
                guard let pixels = capture.image.cgImage, size.width > size.height else {
                    XCTFail("Unexpected landscape window geometry"); return
                }
                let scale = CGFloat(pixels.width) / size.width
                XCTAssertEqual(scale, scale.rounded(), accuracy: 0.01)
                XCTAssertEqual(CGFloat(pixels.height) / size.height, scale, accuracy: 0.01)
                print("QA_SCREEN scientific-wide \(Int(size.width)) \(Int(size.height)) \(Int(scale.rounded()))")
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
