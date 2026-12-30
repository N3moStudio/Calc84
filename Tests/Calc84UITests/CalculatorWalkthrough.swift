import XCTest
import UIKit

extension Calc84UITests {
    // Measure a 20-point square without attaching another screenshot.
    func calculatorPixels(at center: CGPoint) throws -> [UInt8] {
        let bounds = app.frame
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        return try calculatorPixels(at: center, image: image, bounds: bounds)
    }

    func calculatorPixels(at center: CGPoint, image: CGImage, bounds: CGRect) throws -> [UInt8] {
        let scale = CGFloat(image.width) / bounds.width
        let rect = CGRect(x: center.x - bounds.minX - 10, y: center.y - bounds.minY - 10,
                          width: 20, height: 20)
        let crop = try XCTUnwrap(image.cropping(to: rect.applying(.init(scaleX: scale, y: scale)).integral))
        var pixels = [UInt8](repeating: 0, count: 20 * 20)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: 20, height: 20,
                bitsPerComponent: 8, bytesPerRow: 20, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        return pixels
    }

    private func openCalculatorDropdown(scientific: Bool, degrees: Bool) throws {
        let modeButton = app.buttons["Calculator mode"].firstMatch
        XCTAssertTrue(modeButton.waitForExistence(timeout: 5))
        let gear = app.buttons["Settings"].firstMatch.frame
        let mode = modeButton.frame
        // The open menu hides the calculator from VoiceOver. Compare the glyph
        // at the original position without exposing controls behind the menu.
        let center = CGPoint(x: gear.midX, y: gear.midY)
        let before = try calculatorPixels(at: center)
        tap("Calculator mode")
        let first = app.buttons["Basic Calculator"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isHittable)
        XCTAssertGreaterThan(first.frame.minY, mode.maxY)
        XCTAssertLessThan(first.frame.minY - mode.maxY, 24)
        XCTAssertEqual(first.frame.maxX, mode.maxX, accuracy: 2)
        var bottom = mode.maxY
        for (name, selected) in [("Basic Calculator", !scientific), ("Scientific Calculator", scientific),
                                 ("Degrees", degrees), ("Radians", !degrees)] {
            let row = app.buttons[name].firstMatch
            XCTAssertTrue(row.isHittable, name)
            XCTAssertEqual(row.isSelected, selected, name)
            let frame = row.frame
            XCTAssertGreaterThanOrEqual(frame.height, 43.9, name)
            XCTAssertGreaterThanOrEqual(frame.minY, bottom - 0.5, name)
            bottom = frame.maxY
        }
        let after = try calculatorPixels(at: center)
        // Ignore subtle glass reflections while requiring the same line art.
        let changed = zip(before, after).filter { abs(Int($0.0) - Int($0.1)) > 64 }
        XCTAssertLessThan(changed.count, before.count / 8, "Settings moved while the menu was open")
    }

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
            XCTAssertTrue((0.58...0.80).contains(top), "Calculator Settings should open as a short sheet")
            XCTAssertFalse(app.switches.firstMatch.exists, "Mode and angle belong in the calculator menu")
            XCTAssertFalse(app.staticTexts["Calculator"].firstMatch.exists)
            XCTAssertTrue(app.descendants(matching: .any).matching(
                NSPredicate(format: "label BEGINSWITH %@", "Calc84")).firstMatch.exists)
            XCTAssertFalse(app.buttons["privacy.replaceKey"].exists)
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Backups")).firstMatch.exists)
        }
        func openAppearance() -> XCUIElement {
            card.tap()
            XCTAssertTrue(appearance.waitForExistence(timeout: 8))
            XCTAssertTrue(app.sliders["appearance.interfaceScale"].waitForExistence(timeout: 8))
            let tile = scrollToDisplayMode("Light")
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

        func checkBasicCanvas(dark: Bool) throws {
            let frame = app.frame
            let pixels = try calculatorPixels(at: CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.22))
            XCTAssertTrue(pixels.allSatisfy { dark ? $0 < 16 : $0 > 224 },
                          dark ? "Expected a black canvas on first launch" : "Expected a light canvas after choosing Light")
        }

        XCTAssertEqual(display.value as? String, "0")
        try checkBasicCanvas(dark: true)
        try captureCalculator("walk-calculator-camera-button")
        let camera = app.buttons["Camera"].firstMatch
        waitForInteractive(camera)
        camera.tap()
        let done = app.buttons["camera.done"].firstMatch
        let cameraUnavailable = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Camera Unavailable")).firstMatch
        guard cameraUnavailable.waitForExistence(timeout: 12), done.waitForExistence(timeout: 8) else {
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let state = [
                app.state == .runningForeground, camera.exists && camera.isHittable,
                cameraUnavailable.exists, done.exists, app.buttons["Done"].firstMatch.exists,
                system.alerts.firstMatch.exists, app.alerts.firstMatch.exists
            ].map { $0 ? "1" : "0" }.joined()
            print("QA_CAMERA state=\(state)")
            return XCTFail("Opening Camera must expose the unavailable message and its Done button")
        }
        waitForInteractive(done)
        XCTAssertEqual(done.label, "Done")
        XCTAssertGreaterThanOrEqual(done.frame.height, 43.9)
        XCTAssertGreaterThanOrEqual(done.frame.width, 43.9)
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        XCTAssertFalse(app.buttons["View Library"].exists)
        try captureCalculator("walk-calculator-camera")
        done.tap()
        waitForInteractive(app.buttons["Camera"].firstMatch)
        XCTAssertEqual(display.value as? String, "0")
        XCTAssertFalse(scientific.exists)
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
        let light = openAppearance()
        XCTAssertTrue(app.buttons["Dark"].firstMatch.isSelected)
        XCTAssertFalse(light.isSelected)
        light.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: light)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 6), .completed)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(appearance.exists && light.isSelected && light.isHittable)
        let slider = app.sliders["appearance.interfaceScale"].firstMatch
        XCTAssertTrue(slider.isHittable)
        // At minimum the entire track is unfilled. Sample its center, away
        // from the thumb, on the white Light-mode card.
        let track = try calculatorPixels(at: CGPoint(x: slider.frame.midX, y: slider.frame.midY))
        XCTAssertGreaterThan(track.filter { $0 < 180 }.count, 20, "Light slider track blends into the card")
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
        try checkBasicCanvas(dark: false)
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
        let basicAnswer = display.frame
        try openCalculatorDropdown(scientific: false, degrees: true)
        let basic = app.buttons["Basic Calculator"].firstMatch
        XCTAssertFalse(app.alerts.firstMatch.exists, "The mode menu must not present an alert")
        // The lower right corner used to leave just the last digit of the
        // previous expression visible. The complete answer stays below it.
        let lastRow = app.buttons["Radians"].firstMatch.frame
        let corner = try calculatorPixels(at: CGPoint(x: lastRow.maxX + 4, y: lastRow.maxY - 6))
        XCTAssertFalse(corner.contains { $0 < 150 }, "Partial expression beside the mode menu")
        let resultInk = try calculatorPixels(at: CGPoint(x: basicAnswer.maxX - 20, y: basicAnswer.midY))
        XCTAssertTrue(resultInk.contains { $0 < 100 }, "Basic answer disappeared under the mode menu")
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
        tap("Radians")
        try openCalculatorDropdown(scientific: false, degrees: false)
        tap("Scientific Calculator")
        XCTAssertTrue(scientific.waitForExistence(timeout: 8))
        XCTAssertTrue(scientific.isHittable && app.buttons["Equals"].isHittable)
        // The menu and scientific angle key share a single session value.
        let radiansKey = app.buttons["RAD"].firstMatch
        let degreesKey = app.buttons["DEG"].firstMatch
        XCTAssertTrue(radiansKey.waitForExistence(timeout: 5))
        XCTAssertEqual(display.value as? String, "164")
        let scientificAnswer = display.frame
        try openCalculatorDropdown(scientific: true, degrees: false)
        let radians = app.buttons["Radians"].firstMatch
        XCTAssertTrue(radians.waitForExistence(timeout: 5))
        XCTAssertTrue(radians.isSelected)
        // The same result sits higher in Scientific, beside the panel.
        let beside = CGPoint(x: radians.frame.minX - 26, y: scientificAnswer.midY)
        let scientificInk = try calculatorPixels(at: beside)
        XCTAssertTrue(scientificInk.contains { $0 < 100 }, "Scientific answer obscured by the mode menu")
        tap("Degrees")
        XCTAssertTrue(degreesKey.waitForExistence(timeout: 5))
        XCTAssertEqual(display.value as? String, "164")
        try captureCalculator("walk-calculator-scientific")

        // Leave an incomplete operation on screen. Neither it nor session history
        // should survive Home, while Scientific and Light should survive relaunch.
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

        degreesKey.tap()
        XCTAssertTrue(radiansKey.waitForExistence(timeout: 5))
        try openCalculatorDropdown(scientific: true, degrees: false)
        tap("Radians")
        XCTAssertTrue(radiansKey.waitForExistence(timeout: 5), "Reselecting Radians must not toggle the unit")
        app.terminate()
        app.launch()
        XCTAssertTrue(scientific.waitForExistence(timeout: 15))
        XCTAssertTrue(degreesKey.waitForExistence(timeout: 5), "The angle does not persist across launches")
        XCTAssertTrue(scientific.isHittable && app.buttons["Equals"].isHittable)
        XCTAssertEqual(display.value as? String, "0")
        try captureCalculator("walk-calculator-return")
        openSettings()
        XCTAssertTrue(openAppearance().isSelected)
        leaveAppearance()
        try openCalculatorDropdown(scientific: true, degrees: true)
        tap("Basic Calculator")
        XCTAssertTrue(scientific.waitForNonExistence(timeout: 8))
        XCTAssertEqual(display.value as? String, "0")
        XCTAssertEqual(basicFrames(), original)
        try checkBasicCanvas(dark: false)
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
