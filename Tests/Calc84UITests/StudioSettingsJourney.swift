import UIKit
import XCTest

extension Calc84UITests {
    private func openCalculatorAppearance() {
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 20))
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let card = app.buttons["settings.appearance"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["privacy.replaceKey"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Backups")).firstMatch.exists)
        XCTAssertGreaterThanOrEqual(card.frame.height, 44)
        card.tap()
        XCTAssertTrue(app.navigationBars["Appearance"].waitForExistence(timeout: 10))
    }

    private func checkSize(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        // Changing Dynamic Type can replace the original text element. Resolve
        // the expected label and its identifier together on each UI snapshot.
        let title = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "appearance.scaleTitle", name)).firstMatch
        if !title.waitForExistence(timeout: 12) {
            let sizes = ["Ultra compact", "Extra compact", "Compact", "Small", "Standard", "Large", "Largest"]
            let value = app.staticTexts["appearance.scaleTitle"].firstMatch
            let stop = value.exists ? sizes.firstIndex(of: value.label) : nil
            print("QA_SIZE expected=\(sizes.firstIndex(of: name) ?? -1) actual=\(stop ?? -1)")
            XCTFail(name, file: file, line: line)
        }
    }

    // Limit scroll distance so that the control stays in view with accessibility text.
    func scrollToDisplayMode(_ name: String) -> XCUIElement {
        let tile = app.buttons[name].firstMatch
        for _ in 0..<12 {
            if tile.exists && tile.isHittable { return tile }
            let row = app.navigationBars["Appearance"].firstMatch.frame.maxY
            let frame = app.windows.firstMatch.frame
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
            let distance = min(185, (frame.maxY - row) * 0.34)
            let earlier = tile.exists && !tile.frame.isEmpty && tile.frame.midY < row
            start.press(forDuration: 0.05,
                        thenDragTo: start.withOffset(CGVector(dx: 0, dy: earlier ? distance : -distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(tile.isHittable, name)
        return tile
    }

    func testStudioSizeThemesAndRelaunch() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"]
        app.launch()
        openCalculatorAppearance()
        let plus = app.buttons["appearance.increase"].firstMatch
        let minus = app.buttons["appearance.decrease"].firstMatch
        let slider = app.sliders["appearance.interfaceScale"].firstMatch
        let reset = app.buttons["appearance.resetScale"].firstMatch
        let modes = ["System", "Light", "Dark"]
        let resetMode = app.buttons.matching(NSPredicate(
            format: "label CONTAINS[c] 'reset' AND (label CONTAINS[c] 'theme' OR label CONTAINS[c] 'appearance' OR label CONTAINS[c] 'mode')"
        )).firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        checkSize("Ultra compact")
        let sample = app.descendants(matching: .any).matching(identifier: "appearance.sample").firstMatch
        let icon = app.buttons["appearance.appIcon"].firstMatch
        XCTAssertFalse(sample.exists)
        XCTAssertFalse(app.staticTexts["128 + 36"].exists)
        XCTAssertTrue(icon.waitForExistence(timeout: 5))
        XCTAssertEqual(icon.label, "App Icon")
        XCTAssertTrue(icon.isHittable)
        XCTAssertEqual(slider.label, "Interface size")
        XCTAssertTrue(slider.isEnabled && slider.isHittable)
        XCTAssertGreaterThanOrEqual(icon.frame.height, 43.9)
        XCTAssertLessThanOrEqual(icon.frame.maxY, slider.frame.minY)
        XCTAssertFalse(minus.isEnabled)
        for step in [minus, plus] {
            XCTAssertGreaterThanOrEqual(step.frame.width, 44)
            XCTAssertGreaterThanOrEqual(step.frame.height, 44)
        }
        XCTAssertLessThanOrEqual(minus.frame.maxX, slider.frame.minX)
        XCTAssertLessThanOrEqual(slider.frame.maxX, plus.frame.minX)
        XCTAssertFalse(resetMode.exists)
        XCTAssertTrue(reset.isHittable)
        XCTAssertEqual(reset.label, "Reset to Standard")
        XCTAssertGreaterThanOrEqual(reset.frame.height, 43.9)
        // A sheet can update the slider and its name but lose the inherited
        // Dynamic Type override. Compare the single-line value at both ends.
        let sizeValue = app.staticTexts["appearance.scaleTitle"].firstMatch
        XCTAssertEqual(sizeValue.frame.midY, reset.frame.midY, accuracy: 2)
        XCTAssertLessThanOrEqual(reset.frame.maxY, slider.frame.minY + 0.5)
        let compactHeight = sizeValue.frame.height
        XCTAssertGreaterThan(compactHeight, 0)
        XCTAssertTrue(scrollToDisplayMode("Dark").isSelected, "New installs start in Dark")
        // The three display modes fit on a single row at compact size.
        if app.frame.height >= 900 && app.frame.width >= 400 && app.frame.width <= 480 {
            XCTAssertTrue(app.staticTexts["Display mode"].firstMatch.exists)
            var previous: CGRect?
            for name in modes {
                let tile = app.buttons[name].firstMatch
                XCTAssertTrue(tile.isHittable, name)
                XCTAssertEqual(tile.isSelected, name == "Dark", name)
                let frame = tile.frame
                XCTAssertGreaterThanOrEqual(frame.minY, icon.frame.maxY, name)
                XCTAssertLessThanOrEqual(frame.maxY, sizeValue.frame.minY, name)
                XCTAssertGreaterThanOrEqual(frame.height, 144, "Show a preview, name and selection mark for " + name)
                XCTAssertGreaterThanOrEqual(frame.width, 43.9, name)
                if let left = previous {
                    XCTAssertEqual(frame.minY, left.minY, accuracy: 1, name)
                    XCTAssertEqual(frame.width, left.width, accuracy: 1, name)
                    XCTAssertEqual(frame.minX - left.maxX, 8, accuracy: 1, name)
                }
                previous = frame
            }
        }
        capture("review-size-ultra")
        for size in ["Extra compact", "Compact", "Small", "Standard", "Large", "Largest"] {
            XCTAssertTrue(plus.isHittable && plus.isEnabled)
            plus.tap()
            checkSize(size)
            XCTAssertEqual(reset.exists, size != "Standard", size)
            capture("review-size-" + size.lowercased().replacingOccurrences(of: " ", with: "-"))
        }
        XCTAssertFalse(plus.isEnabled)
        XCTAssertTrue(minus.isHittable && minus.isEnabled)
        let largestHeight = sizeValue.frame.height
        print("QA_STUDIO_TEXT Ultra=\(compactHeight) Largest=\(largestHeight)")
        XCTAssertGreaterThan(largestHeight, compactHeight + 1)
        minus.tap()
        checkSize("Large")
        // Changing the app size reflows the section, including the reset button.
        // Wait for the two endpoint buttons and a stable slider frame before
        // starting a new gesture. A label alone can arrive during the redraw.
        func dragSize(from fraction: CGFloat, to endpoint: CGFloat) {
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            var previous = CGRect.zero
            repeat {
                let frame = slider.frame
                if !frame.isEmpty, previous == frame, slider.isHittable,
                   minus.isEnabled == (fraction > 0), plus.isEnabled {
                    // Drag continuously from the thumb to the physical edge.
                    // Changing the stored size must only reflow on release.
                    let origin = app.coordinate(withNormalizedOffset: .zero)
                    let inset = min(19, frame.width / 2)
                    let x = frame.minX + inset + fraction * (frame.width - 2 * inset)
                    let end = endpoint == 0 ? frame.minX + 1 : frame.maxX - 1
                    let thumb = origin.withOffset(CGVector(dx: x, dy: frame.midY))
                    let edge = origin.withOffset(CGVector(dx: end, dy: frame.midY))
                    print("QA_SLIDE left=\(Int(frame.minX)) right=\(Int(frame.maxX)) from=\(Int(thumb.screenPoint.x)) to=\(Int(edge.screenPoint.x))")
                    XCTAssertEqual(thumb.screenPoint.x, x, accuracy: 1)
                    XCTAssertEqual(edge.screenPoint.x, end, accuracy: 1)
                    thumb.press(forDuration: 0.2, thenDragTo: edge, withVelocity: .slow,
                                thenHoldForDuration: 0.2)
                    return
                }
                previous = frame
                Thread.sleep(forTimeInterval: 0.15)
            } while ProcessInfo.processInfo.systemUptime < deadline
            XCTFail("The size control did not settle before the drag")
        }
        dragSize(from: 5.0 / 6.0, to: 0)
        checkSize("Ultra compact")
        XCTAssertFalse(minus.isEnabled)
        dragSize(from: 0, to: 1)
        checkSize("Largest")
        XCTAssertFalse(plus.isEnabled)
        reset.tap()
        checkSize("Standard")
        XCTAssertFalse(reset.exists)
        for name in modes {
            let tile = scrollToDisplayMode(name)
            XCTAssertGreaterThanOrEqual(tile.frame.height, 44)
            tile.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"),
                                                      object: tile)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 6), .completed, name)
            for other in modes where other != name {
                XCTAssertFalse(app.buttons[other].firstMatch.isSelected, other)
            }
            // Check the visible sheet as well as the selected tile. On the
            // 17 Pro Max the presenter is exposed above the sheet at y=26.
            // Sample the same frame for both regions. Two screenshots may
            // straddle a mode change or outlast a remote predicate poll.
            var measured: XCUIScreenshot?
            let settled = observeUI(timeout: 5, minimumSamples: 2) {
                let bounds = app.frame
                let frame = app.screenshot()
                measured = frame
                guard let image = frame.image.cgImage,
                      let top = try? calculatorPixels(at: CGPoint(x: 18, y: 26), image: image, bounds: bounds),
                      let sheet = try? calculatorPixels(at: CGPoint(x: 12, y: bounds.midY), image: image, bounds: bounds)
                else { return false }
                let presenterLight = top.filter { $0 >= 128 }.count > top.count / 2
                let sheetLight = sheet.filter { $0 >= 128 }.count > sheet.count / 2
                let expectedLight = name == "System" ? presenterLight : name == "Light"
                return sheetLight == expectedLight && presenterLight == expectedLight
            }
            captureReviewScreen("mode-" + name.lowercased(), measured: measured)
            XCTAssertTrue(settled, "Window and Appearance sheet disagree in " + name)
        }
        app.terminate()
        app.launch()
        openCalculatorAppearance()
        checkSize("Standard")
        XCTAssertTrue(scrollToDisplayMode("Dark").isSelected)
        XCTAssertFalse(resetMode.exists, "Only the interface size has a reset button")
        let system = scrollToDisplayMode("System")
        system.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: system)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 6), .completed)
        let camera = app.buttons["appearance.cameraIcon"].firstMatch
        reveal(camera)
        waitForStableControl(camera)
        XCTAssertEqual(camera.value as? String, "System")
        camera.tap()
        let retro = app.buttons["cameraIcon.Retro"].firstMatch
        waitForStableControl(retro)
        XCTAssertGreaterThanOrEqual(retro.frame.height, 44)
        XCTAssertGreaterThanOrEqual(retro.frame.width, 44)
        retro.tap()
        XCTAssertTrue(observeUI { retro.exists && retro.isSelected })
        XCTAssertFalse(app.buttons["cameraIcon.System"].firstMatch.isSelected)
        captureReviewScreen("camera-icons")
        app.terminate()
        app.launch()
        let cameraButton = app.buttons["Camera"].firstMatch
        waitForStableControl(cameraButton)
        XCTAssertGreaterThanOrEqual(cameraButton.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(cameraButton.frame.height, 43.9)
        captureReviewScreen("camera-retro")
        openCalculatorAppearance()
        checkSize("Standard")
        XCTAssertTrue(scrollToDisplayMode("System").isSelected)
        reveal(camera)
        XCTAssertEqual(camera.value as? String, "Retro")
        camera.tap()
        waitForStableControl(retro)
        XCTAssertTrue(retro.isSelected)
        let original = app.buttons["cameraIcon.System"].firstMatch
        original.tap()
        XCTAssertTrue(observeUI { original.isSelected })
    }

    func testStudioIconSelectionAndRelaunch() {
        func report(_ key: String) {
            let evidence = XCTAttachment(string: key)
            evidence.name = key
            evidence.lifetime = .keepAlways
            add(evidence)
            print(key)
        }
        func picker() {
            app.launch()
            openCalculatorAppearance()
            let link = app.buttons["appearance.appIcon"].firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 10))
            link.tap()
            XCTAssertTrue(app.navigationBars["App Icon"].waitForExistence(timeout: 10))
        }
        func selected(_ row: XCUIElement) {
            let deadline = Date().addingTimeInterval(8)
            while !row.isSelected && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
            XCTAssertTrue(row.isSelected)
        }
        func checkScope(_ row: XCUIElement) -> String {
            // Check the current UIKit capability on each launch. It can change
            // when SpringBoard restarts, including when Division is restored.
            selected(row)
            let scope = row.value as? String
            if scope == "Home Screen" { return "home" }
            XCTAssertEqual(scope, "In Calc84 only")
            if !app.buttons["icon.Division"].firstMatch.isHittable { app.swipeDown() }
            let labels = app.staticTexts
            if app.descendants(matching: .any)["icon.inAppOnly"].firstMatch.exists ||
                labels.matching(NSPredicate(format: "label CONTAINS[c] %@", "only changes the icon")).firstMatch.exists {
                return "local"
            }
            XCTAssertTrue(app.descendants(matching: .any)["icon.systemMismatch"].firstMatch.exists ||
                          labels.matching(NSPredicate(format: "label CONTAINS[c] %@", "The Home Screen uses")).firstMatch.exists)
            return "reset"
        }
        var scopes: [String] = []
        var checkedCancel = false
        var previous = "Division"
        func choose(_ name: String) {
            let row = app.buttons["icon." + name].firstMatch
            reveal(row)
            XCTAssertTrue(row.isEnabled)
            row.tap()
            let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            var appliedLocally = false
            for host in [app, board] {
                let alert = host.alerts.firstMatch
                if !alert.waitForExistence(timeout: 4) { continue }
                // iOS can title-case the same action differently across releases.
                // Wait for the alert's buttons before classifying it.
                let local = alert.buttons.matching(NSPredicate(
                    format: "label CONTAINS[c] 'Calc84' AND label CONTAINS[c] 'use'")).firstMatch
                let cancel = alert.buttons.matching(NSPredicate(format: "label ==[c] 'Cancel'")).firstMatch
                let ok = alert.buttons.matching(NSPredicate(format: "label ==[c] 'OK'")).firstMatch
                if local.waitForExistence(timeout: 2), !checkedCancel {
                    XCTAssertTrue(cancel.waitForExistence(timeout: 3))
                    cancel.tap()
                    XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
                    XCTAssertFalse(row.isSelected)
                    selected(app.buttons["icon." + previous].firstMatch)
                    checkedCancel = true
                    row.tap()
                    if !alert.waitForExistence(timeout: 6) { continue }
                }
                if local.waitForExistence(timeout: 2) {
                    local.tap()
                    appliedLocally = true
                    scopes.append("declined")
                } else if ok.exists {
                    ok.tap()
                } else if cancel.exists && alert.buttons.count == 1 {
                    // UIKit can report a change before its completion handler.
                    // The message for an already selected icon offers Cancel only.
                    cancel.tap()
                    selected(row)
                } else if alert.exists {
                    XCTFail("Unexpected icon alert")
                    return
                }
                XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
            }
            let scope = checkScope(row)
            if appliedLocally { XCTAssertNotEqual(scope, "home") }
            scopes.append(scope)
            previous = name
        }
        picker()
        let division = app.buttons["icon.Division"].firstMatch
        XCTAssertTrue(division.waitForExistence(timeout: 8))
        XCTAssertTrue(division.isSelected)
        capture("review-icons")
        XCTAssertTrue(division.isEnabled)
        let initialScope = checkScope(division)
        XCTAssertNotEqual(initialScope, "reset")
        scopes.append(initialScope)
        for name in ["Folded84", "FourKeys", "CEquals", "TwinBars", "Split84", "Classic"] {
            choose(name)
        }
        app.terminate()
        picker()
        let classic = app.buttons["icon.Classic"].firstMatch
        reveal(classic)
        let restoredScope = checkScope(classic)
        if !division.isHittable { app.swipeDown() }
        choose("Division")
        app.terminate()
        picker()
        let finalScope = checkScope(app.buttons["icon.Division"].firstMatch)
        scopes.append(contentsOf: [restoredScope, finalScope])
        if scopes.contains("declined") || checkedCancel { report("CALC84_ICON_DECLINED_LOCAL_VERIFIED") }
        else if scopes.contains("reset") { report("CALC84_ICON_SYSTEM_RESET_PREFERENCE_RETAINED") }
        else if scopes.contains("local") { report("CALC84_ICON_IN_APP_ONLY_RESTORED") }
        else { report("CALC84_ICONS_SWITCHED_AND_RESTORED") }
    }

    func testStudioAccessibilityLayout() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        openCalculatorAppearance()
        let slider = app.sliders["appearance.interfaceScale"].firstMatch
        let plus = app.buttons["appearance.increase"].firstMatch
        let minus = app.buttons["appearance.decrease"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 8))
        reveal(plus)
        XCTAssertTrue(plus.isHittable && slider.isHittable)
        XCTAssertGreaterThanOrEqual(plus.frame.width, 43.9)
        XCTAssertGreaterThanOrEqual(minus.frame.height, 43.9)
        XCTAssertGreaterThan(slider.frame.width, 40)
        XCTAssertLessThanOrEqual(plus.frame.maxX, app.frame.maxX + 1)
        let sizeValue = app.staticTexts["appearance.scaleTitle"].firstMatch
        checkSize("Ultra compact")
        XCTAssertGreaterThan(sizeValue.frame.height, 35, "Preserve accessibility text in a compact sheet")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "appearance.sample").firstMatch.exists)
        capture("review-studio-accessibility")
        plus.tap()
        checkSize("Extra compact")
        XCTAssertGreaterThan(sizeValue.frame.height, 35)
        XCTAssertTrue(minus.isEnabled)
        minus.tap()
        XCTAssertFalse(minus.isEnabled)
        checkSize("Ultra compact")
        for mode in ["System", "Light", "Dark"] {
            let row = scrollToDisplayMode(mode)
            XCTAssertGreaterThan(row.frame.width, app.navigationBars["Appearance"].firstMatch.frame.width * 0.75,
                                 "Accessibility text needs a full-width display mode row")
        }
    }

    func testStudioDirectoryFiltersAndLocks() {
        openDisposableLibrary()
        openLibrarySettings()
        let field = app.searchFields.firstMatch
        let card = app.buttons["settings.appearance"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("replace key")
        let privacy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Code & Recovery")).firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout: 6))
        XCTAssertTrue(card.waitForNonExistence(timeout: 6))
        field.typeText(" qzx\n")
        XCTAssertTrue(privacy.waitForNonExistence(timeout: 6))
        tap("Lock & Return to Calculator")
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 12))
        XCTAssertTrue(field.waitForNonExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
    }
}
