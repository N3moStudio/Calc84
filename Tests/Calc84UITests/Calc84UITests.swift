import XCTest
import UIKit

final class Calc84UITests: XCTestCase {
    let app = XCUIApplication()
    override func setUpWithError() throws {
        continueAfterFailure = false
        // A failed assertion can leave the simulator in landscape even if the
        // previous method used defer. Every journey starts in portrait.
        let device = XCUIDevice.shared
        if device.orientation != .portrait { device.orientation = .portrait }
    }
    override func tearDownWithError() throws {
        // These review journeys may fail while a setup credential is on screen.
        if !name.contains("testReviewScreenshots"), !name.contains("testLibraryFiltersAndViewer"),
           (testRun?.failureCount ?? 0) > 0 {
            capture("failure-screen")
            print("UI test failed. Keep the diagnostic screenshot local to this simulator.")
        }
    }

    func capture(_ name: String) {
        if name.hasPrefix("review-") {
            captureReviewScreen(String(name.dropFirst(7)))
            return
        }
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        print("QA_TARGET line=\(line) exists=\(element.exists) enabled=\(element.isEnabled) hit=\(element.isHittable)")
        XCTAssertTrue(element.isHittable, "Control unreachable", file: file, line: line)
    }
    func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let matches = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label))
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 10), "Missing button: \(label)")
        // Full-screen covers can leave the calculator in the AX tree. Interact
        // with the visible control, not a same-labelled button behind the cover.
        let candidates = matches.allElementsBoundByIndex
        let visible = candidates.first(where: { $0.isHittable })
        guard let button = visible ?? candidates.last else {
            XCTFail("Button disappeared: \(label)")
            return
        }
        if visible == nil { reveal(button, file: file, line: line) }
        XCTAssertTrue(button.isEnabled, "Disabled button: \(label)")
        button.tap()
    }
    func enter(_ digits: String) {
        tap("Clear all")
        // After Clear, the keypad is visible and every digit has an exact,
        // unique label. Avoid enumerating the whole screen for every tap.
        for digit in digits { app.buttons[String(digit)].tap() }
    }
    func holdEquals() { app.buttons["Equals"].press(forDuration: 0.65) }

    // This state is delivered by the test runner. Keep its run loop active
    // while waiting, including when SpringBoard suspends the app immediately.
    func goHomeAndReturn(file: StaticString = #filePath, line: UInt = #line) {
        XCUIDevice.shared.press(.home)
        let backgrounded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let state = self.app.state
            return state == .runningBackground || state == .runningBackgroundSuspended
        }, object: nil)
        guard XCTWaiter.wait(for: [backgrounded], timeout: 15) == .completed else {
            return XCTFail("Calc84 did not reach a background state", file: file, line: line)
        }
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), file: file, line: line)
    }

    private func checkPhotoSafeguards() {
        let trash = app.buttons["library.selection.delete"]
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch
        XCTAssertTrue(trash.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["library.selection.more"].exists)
        trash.tap()
        let alert = app.alerts["Delete Photo?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertTrue(alert.buttons["Move"].isHittable)
        XCTAssertLessThan(alert.buttons["Move"].frame.midX, alert.buttons["Cancel"].frame.midX)
        capture("review-delete")
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].exists)
        trash.tap()
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        alert.buttons["Move"].tap()
        XCTAssertTrue(libraryTabBar.buttons["Collections"].waitForExistence(timeout: 10))
        libraryTabBar.buttons["Collections"].tap()
        let deleted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Recently Deleted")).firstMatch
        reveal(deleted); deleted.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.press(forDuration: 0.85)
        XCTAssertTrue(trash.waitForExistence(timeout: 8))
        trash.tap()
        let permanent = app.alerts["Permanently Delete Photo?"]
        XCTAssertTrue(permanent.waitForExistence(timeout: 8))
        XCTAssertTrue(permanent.buttons["Delete"].isHittable)
        XCTAssertLessThan(permanent.buttons["Delete"].frame.midX, permanent.buttons["Cancel"].frame.midX)
        capture("review-permanent")
        permanent.buttons["Cancel"].tap()
        XCTAssertTrue(permanent.waitForNonExistence(timeout: 8))
        tap("Restore")
        XCTAssertTrue(app.staticTexts["Nothing Deleted"].waitForExistence(timeout: 10))
        libraryTabBar.buttons["Library"].tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        openLibrarySettings()
        let lockSettings = app.buttons["settings.photoLock"]
        reveal(lockSettings); lockSettings.tap()
        XCTAssertTrue(app.navigationBars["Photo Lock"].waitForExistence(timeout: 10))
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.tap()
        let apply = app.buttons["photoLock.apply"]
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
        XCTAssertTrue(apply.isEnabled)
        capture("review-lock")
        apply.tap()
        XCTAssertTrue(app.staticTexts["No Unlocked Items"].waitForExistence(timeout: 10))
        back(); closeLibrarySettings()
        let protected = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH 'Photo, ' AND label CONTAINS[c] 'protected from deletion'")).firstMatch
        XCTAssertTrue(protected.waitForExistence(timeout: 10))
        XCTAssertTrue(protected.label.contains("Photo Lock"))
        XCTAssertTrue(protected.label.contains("new cloud uploads"))
        XCTAssertFalse((protected.value as? String)?.contains("Cloud Lock") == true)
        protected.press(forDuration: 0.85)
        XCTAssertTrue(app.buttons["library.selection.reviewLocked"].waitForExistence(timeout: 8))
        XCTAssertFalse(trash.exists)
        XCTAssertFalse(app.buttons["library.selection.more"].exists)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].exists)
        capture("review-protected")
    }

    func selectSeededPhoto() throws {
        let picker = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow.photospicker")
        // Photos may not publish PXGGridLayout-Info on a cold simulator.
        // Always require the seeded pixels and a live Photos confirmation.
        let grid = picker.descendants(matching: .any).matching(identifier: "PXGGridLayout-Info")
        let photo = grid.firstMatch
        let confirmations = picker.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label == %@", "Add", "Done"))
        var add: XCUIElement { confirmations.firstMatch }
        guard add.waitForExistence(timeout: 30) else {
            if app.buttons["Equals"].firstMatch.isHittable { print("QA_PICKER_LOCKED") }
            else { print("QA_PICKER_NOT_PRESENTED") }
            throw NSError(domain: "Missing Photos confirmation", code: 1)
        }
        guard !add.isEnabled else { throw NSError(domain: "Photos already has a selection", code: 1) }
        let iconURL = try XCTUnwrap(Bundle(for: Calc84UITests.self).url(forResource: "AppIcon", withExtension: "png"))
        let iconImage = try XCTUnwrap(UIImage(contentsOfFile: iconURL.path)?.cgImage)
        let icon = try XCTUnwrap(PickerScreenshot(iconImage, width: 72))
        let window = app.windows.firstMatch
        func screenshot() throws -> PickerScreenshot {
            let image = try XCTUnwrap(app.screenshot().image.cgImage)
            return try XCTUnwrap(PickerScreenshot(image))
        }
        // The picker is a remote view. Its grid may settle before the host
        // window or the confirmation button finishes its presentation.
        // Match pixels and the whole coordinate transform across three samples.
        var before = try screenshot()
        func bounds(_ tile: CGRect?) -> [CGRect] {
            let outer = app.frame
            var cell = photo.exists ? photo.frame : .zero
            if cell.isEmpty, let tile {
                let sx = outer.width / CGFloat(before.width)
                let sy = outer.height / CGFloat(before.height)
                cell = CGRect(x: outer.minX + tile.minX * sx, y: outer.minY + tile.minY * sy,
                              width: tile.width * sx, height: tile.height * sy)
            }
            return [outer, window.frame, cell, add.exists ? add.frame : .zero]
        }
        var previous = before.thumbnail(matching: icon)
        var frames = bounds(previous)
        var settled = 0
        let loadDeadline = ProcessInfo.processInfo.systemUptime + 45
        repeat {
            Thread.sleep(forTimeInterval: 0.2)
            before = try screenshot()
            let current = before.thumbnail(matching: icon)
            let next = bounds(current)
            if current != nil, current == previous, next == frames, next.allSatisfy({ !$0.isEmpty }) {
                settled += 1
            } else {
                settled = 0
            }
            previous = current
            frames = next
        } while settled < 2 && ProcessInfo.processInfo.systemUptime < loadDeadline
        let tile = try XCTUnwrap(previous, "Missing seeded thumbnail")
        guard settled == 2, add.exists, !add.isEnabled, app.state == .runningForeground,
              !picker.alerts.firstMatch.exists, !app.alerts.firstMatch.exists else {
            throw NSError(domain: "Unstable Photos picker", code: 1)
        }
        if !photo.exists { print("QA_PICKER_MATCHED_SEED_PIXELS") }
        let appFrame = frames[0], windowFrame = frames[1], photoFrame = frames[2]
        func tapImagePoint(_ point: CGPoint) {
            let x = appFrame.minX + point.x * appFrame.width / CGFloat(before.width)
            let y = appFrame.minY + point.y * appFrame.height / CGFloat(before.height)
            let coordinate = window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x - windowFrame.minX, dy: y - windowFrame.minY))
            let actual = coordinate.screenPoint
            guard abs(actual.x - x) < 2, abs(actual.y - y) < 2 else {
                return XCTFail("Photos coordinate changed during presentation")
            }
            coordinate.tap()
        }
        // Photos can replace its confirmation button on selection. Resolve
        // the live control each time, including after the remote view settles.
        func waitForConfirmation() -> XCTWaiter.Result {
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let current = confirmations.firstMatch
                return current.exists && current.isEnabled
            }, object: nil)
            return XCTWaiter.wait(for: [enabled], timeout: 10)
        }
        let center = CGPoint(x: tile.midX, y: tile.midY)
        let emptyLabel = add.label
        let selected = grid.matching(NSPredicate(format: "selected == true")).firstMatch
        func unchangedTile() throws -> Bool {
            let now = try screenshot()
            return now.thumbnail(matching: icon) == tile && before.samePixels(in: tile, as: now)
        }
        func stillEmpty() throws -> Bool {
            guard app.state == .runningForeground, !app.buttons["Equals"].firstMatch.isHittable,
                  !app.alerts.firstMatch.exists, !picker.alerts.firstMatch.exists,
                  photo.exists, add.exists, bounds(tile) == frames, try unchangedTile() else { return false }
            let current = confirmations.firstMatch
            return !photo.isSelected && !selected.exists && current.exists &&
                current.label == emptyLabel && !current.isEnabled
        }
        tapImagePoint(center)
        var outcome = waitForConfirmation()
        // A second tap would deselect the photo. Require two independent
        // observations of the original empty picker after the full timeout.
        // One retry is confined to the same pixels, before any Add or import.
        if outcome == .timedOut, try stillEmpty() {
            Thread.sleep(forTimeInterval: 0.2)
            if try stillEmpty() {
                print("QA_PICKER_RETRY_UNCHANGED")
                tapImagePoint(center)
                outcome = waitForConfirmation()
            }
        }
        guard outcome == .completed, add.exists, add.isEnabled else {
            if app.buttons["Equals"].firstMatch.isHittable { print("QA_PICKER_LOCKED") }
            else if !photo.exists { print("QA_PICKER_GRID_UNAVAILABLE") }
            else if !add.exists { print("QA_PICKER_CONFIRMATION_GONE") }
            else if photo.isSelected || selected.exists { print("QA_PICKER_CONFIRMATION_DISABLED") }
            else if try !unchangedTile() { print("QA_PICKER_TILE_CHANGED") }
            else { print("QA_PICKER_NO_SELECTION") }
            return XCTFail("Selecting the seeded photo must enable Add")
        }
        let button = add.frame
        let scale = tile.width / photoFrame.width
        XCTAssertTrue(scale.isFinite && scale > 0)
        let radius = min(button.width, button.height) * scale / 2
        let screenPoint = add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).screenPoint
        let resolved = CGPoint(x: (screenPoint.x - appFrame.minX) / appFrame.width * CGFloat(before.width),
                               y: (screenPoint.y - appFrame.minY) / appFrame.height * CGFloat(before.height))
        let predicted = CGPoint(x: tile.midX + (button.midX - photoFrame.midX) * scale,
                                y: tile.midY + (button.midY - photoFrame.midY) * scale)
        var target: CGPoint?
        let tintDeadline = Date().addingTimeInterval(5)
        repeat {
            let after = try screenshot()
            target = [resolved, predicted].filter { $0.y < tile.minY }.compactMap {
                before.confirmation(after: after, near: $0, radius: radius)
            }.first ?? before.changedHeaderButton(after: after, above: tile, radius: radius)
            if target == nil { Thread.sleep(forTimeInterval: 0.2) }
        } while target == nil && Date() < tintDeadline
        if let target {
            tapImagePoint(target)
        } else {
            // Some iOS appearances keep the same fill and only tint the glyph.
            // Require an enabled, reachable system confirmation, never guess a coordinate.
            XCTAssertTrue(add.exists && add.isEnabled && add.isHittable,
                          "Selected photo has no reachable confirmation")
            add.tap()
        }
    }
    func back() { app.navigationBars.buttons.element(boundBy: 0).tap() }
    private var libraryTabBar: XCUIElement { app.tabBars.firstMatch }
    // A Search tab can be a separate button beside the main dock on iOS 26.
    // Match the exact title so a search field or filter cannot count as the tab.
    var librarySearchTab: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == 'Search'")).firstMatch
    }
    func assertLibraryTabSelected(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(libraryTabBar.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(app.tabBars.count, 1, file: file, line: line)
        for label in ["Library", "Collections", "Search"] {
            let button = label == "Search" ? librarySearchTab : libraryTabBar.buttons[label]
            XCTAssertTrue(button.exists && button.isHittable, "Unreachable tab: \(label)", file: file, line: line)
            XCTAssertEqual(button.isSelected, title == label, "Unexpected selection for \(label)", file: file, line: line)
        }
    }

    func openLibrarySettings(file: StaticString = #filePath, line: UInt = #line) {
        let collections = libraryTabBar.buttons["Collections"]
        XCTAssertTrue(collections.waitForExistence(timeout: 8), file: file, line: line)
        if !collections.isSelected { collections.tap() }
        let gear = app.buttons["collections.settings"].firstMatch
        // Returning to Collections may restore an album. Reselect to get
        // the root gear instead of opening that album’s customization sheet.
        if !observeUI(timeout: 2, { gear.exists && gear.isHittable }) { collections.tap() }
        waitForInteractive(gear, file: file, line: line)
        XCTAssertTrue(collections.isSelected, file: file, line: line)
        XCTAssertFalse(app.buttons["collections.add"].exists, file: file, line: line)
        XCTAssertEqual(gear.label, "Settings", file: file, line: line)
        gear.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 8), file: file, line: line)
    }

    func closeLibrarySettings(file: StaticString = #filePath, line: UInt = #line) {
        let settings = app.navigationBars["Settings"]
        let done = settings.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 8) && done.isHittable, file: file, line: line)
        done.tap()
        XCTAssertTrue(settings.waitForNonExistence(timeout: 8), file: file, line: line)
        let library = libraryTabBar.buttons["Library"]
        XCTAssertTrue(library.waitForExistence(timeout: 5), file: file, line: line)
        if !library.isSelected { library.tap() }
        XCTAssertTrue(app.buttons["library.filterMenu"].waitForExistence(timeout: 8), file: file, line: line)
        XCTAssertTrue(library.isSelected, file: file, line: line)
    }

    private func checkAlbumTagBoxes() {
        tap("Albums & Tags")
        let editor = app.navigationBars["Albums & Tags"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let field = app.textFields["album.tags.field"]
        waitForStableControl(field)
        XCTAssertTrue(app.staticTexts["Current Tags"].exists)
        XCTAssertTrue(app.staticTexts["Saved Tags"].exists)
        XCTAssertFalse(app.textFields["album.name"].exists)
        XCTAssertFalse(app.buttons["album.save"].isEnabled)
        app.buttons["album.choices"].tap()
        waitForStableControl(app.textFields["album.name"])
        XCTAssertEqual(app.textFields["album.name"].placeholderValue, "New album name")
        app.buttons["album.choices"].tap()
        XCTAssertTrue(app.textFields["album.name"].waitForNonExistence(timeout: 5))
        capture("albums-and-tags-segmented")
        editor.buttons["Cancel"].tap()
        assertLibraryTabSelected("Library")
    }

    private func checkFilesPickerAndCancel(_ title: String = "Choose Backup File") {
        tap(title)
        XCTAssertTrue(app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].waitForExistence(timeout: 15), "System Files picker must remain presented")
        capture("files-picker-presented")
        cancelFilesPicker()
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10))
    }

    private func cancelFilesPicker() {
        // The navigation bar is shared by Recents, Browse, and Save. The
        // Browse root is absent when an opening picker starts in Recents.
        let picker = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
        XCTAssertTrue(picker.exists)
        // The export sheet has no hittable Cancel button on iOS 26.2; an
        // unrelated hidden Other element retains that label over the More
        // button. Exercise the real interactive dismissal in that layout.
        if let cancel = app.buttons.matching(NSPredicate(format: "label == %@", "Cancel")).allElementsBoundByIndex.first(where: { $0.isHittable }) {
            cancel.tap()
        } else {
            let sheet = app.otherElements["Browse View (Picker)"]
            XCTAssertTrue(sheet.isHittable)
            let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
            let end = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: picker)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 10), .completed)
    }

    private func verifyPersonalCodeRequired() {
        openLibrarySettings(); tap("Code & Recovery")
        XCTAssertFalse(app.switches["access.backup-code"].exists)
        tap("Change Calculator Code")
        XCTAssertTrue(app.secureTextFields["Current calculator code"].waitForExistence(timeout: 5))
        back()
        let replace = app.buttons["privacy.replaceKey"]
        reveal(replace)
        replace.tap()
        XCTAssertTrue(app.navigationBars["Replace Recovery Key"].waitForExistence(timeout: 5))
        back(); back(); closeLibrarySettings()
        tap("Lock & Return to Calculator")
        app.terminate(); app.launch()
        enter("160160"); holdEquals()
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        XCTAssertFalse(app.navigationBars["Recovery"].exists)
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
    }

    func testCalculatorCorrectsTheMiddleOfAnEntryAndRecallsTheLongResultAtLargeText() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launchBasicPortrait()
        enter("123")
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        XCTAssertEqual(display.value as? String, "123")
        XCTAssertGreaterThan(display.frame.height, 75)

        let baseFont = UIFont.monospacedDigitSystemFont(ofSize: 52, weight: .regular)
        let font = UIFont(descriptor: baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor, size: 52)
        let digitWidth = ("3" as NSString).size(withAttributes: [.font: font]).width
        let digitAdvance = digitWidth * (display.frame.height - 2) / ceil(font.lineHeight)
        let rightEdge = display.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
        rightEdge.withOffset(CGVector(dx: -digitAdvance, dy: 0)).tap()
        tap("Delete at caret")
        XCTAssertEqual(display.value as? String, "13")
        tap("9")
        XCTAssertEqual(display.value as? String, "193")
        rightEdge.withOffset(CGVector(dx: -digitAdvance / 4, dy: 0)).tap()

        for digit in "456789012" { tap(String(digit)) }
        tap("Add"); tap("3"); tap("Equals")
        XCTAssertEqual(display.value as? String, "193456789015")
        if !app.buttons["History"].isHittable { app.swipeDown() }
        tap("History")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "193456789012+3")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("193456789015"))
        row.tap()
        XCTAssertEqual(display.value as? String, "193456789015")
        tap("Add"); tap("1"); tap("Equals")
        XCTAssertEqual(display.value as? String, "193456789016")
    }

    func testCalculatorAcceptsOffCenterAndRapidKeypadTaps() {
        launchBasicPortrait()
        let one = app.buttons["1"]
        XCTAssertTrue(one.waitForExistence(timeout: 15))
        for title in ["History", "Settings"] {
            let button = app.buttons[title]
            XCTAssertGreaterThanOrEqual(button.frame.width, 43.9)
            XCTAssertGreaterThanOrEqual(button.frame.height, 43.9)
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
            XCTAssertTrue(app.navigationBars[title == "History" ? "History" : "Calculator Settings"].waitForExistence(timeout: 5))
            tap("Done")
        }
        let six = app.buttons["6"]
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        // Use the regular key grid to target the AC half of the shared capsule,
        // even if its accessibility frame regresses to the size of the letters.
        let acCenter = app.buttons["Clear all"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let acEdge = acCenter.withOffset(CGVector(dx: one.frame.width * 0.33, dy: one.frame.height * 0.15))
        let digitEdge = CGVector(dx: 0.82, dy: 0.66)
        one.tap()
        XCTAssertEqual(display.value as? String, "1")
        acEdge.tap()
        XCTAssertEqual(display.value as? String, "0")
        one.coordinate(withNormalizedOffset: digitEdge).tap()
        six.coordinate(withNormalizedOffset: digitEdge).tap()
        XCTAssertEqual(display.value as? String, "16")
        six.coordinate(withNormalizedOffset: digitEdge).doubleTap()
        XCTAssertEqual(display.value as? String, "1666")
        app.buttons["Add"].tap()
        one.tap()
        app.buttons["Equals"].tap()
        XCTAssertEqual(display.value as? String, "1667")
        acEdge.tap()
        XCTAssertEqual(display.value as? String, "0")
    }

    func testSetupKeyboardAndValidation() { exerciseSetupKeyboardAndValidation() }

    func testSetupKeyboardAndValidationAtLargeText() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        exerciseSetupKeyboardAndValidation()
    }

    // SwiftUI forms expose partially visible rows as hittable. Keep the actual
    // control clear of the navigation bar and home indicator before tapping it.
    // Rechecking a validation hint can also scroll the next field off the top.
    func revealSetup(_ element: XCUIElement, earlier: Bool = false) {
        let top = app.navigationBars["Welcome"].frame.maxY + 12
        let bottom = app.frame.maxY - 52
        let upper = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.3))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.68))
        for _ in 0..<18 {
            var towardStart = earlier
            if element.exists {
                let frame = element.frame
                if !frame.isEmpty {
                    if frame.midY > top && frame.midY < bottom && element.isHittable { return }
                    towardStart = frame.midY <= top
                }
            }
            let start = towardStart ? upper : lower
            start.press(forDuration: 0.05, thenDragTo: towardStart ? lower : upper,
                        withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTFail("Setup control is not reachable: \(element.identifier)")
    }

    // A remote accessibility query can outlast the XCTest predicate poll
    // that started it. Finish each observation before checking the deadline.
    // Only read state here. Never repeat a user action on a timeout.
    func observeUI(timeout: TimeInterval = 15, minimumSamples: Int = 1, _ ready: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var samples = 0
        while true {
            if ready() { return true }
            samples += 1
            if samples >= minimumSamples && ProcessInfo.processInfo.systemUptime >= deadline { return false }
            Thread.sleep(forTimeInterval: 0.15)
        }
    }

    func waitForInteractive(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        if observeUI({ element.exists && element.isEnabled && element.isHittable }) { return }
        let exists = element.exists
        print("QA_TARGET line=\(line) exists=\(exists) enabled=\(exists && element.isEnabled) hit=\(exists && element.isHittable)")
        XCTFail("Control did not become interactive", file: file, line: line)
    }

    // A moving form can expose a control before its final tap location.
    // Even on a busy host, obtain both samples without tapping twice.
    func waitForStableControl(_ control: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        var previous: CGRect?
        let stable = observeUI(minimumSamples: 2) {
            guard control.exists, control.isEnabled, control.isHittable else {
                previous = nil
                return false
            }
            let frame = control.frame
            defer { previous = frame.isEmpty ? nil : frame }
            guard let before = previous, !frame.isEmpty else { return false }
            return abs(frame.midX - before.midX) <= 1 && abs(frame.midY - before.midY) <= 1 &&
                abs(frame.width - before.width) <= 1 && abs(frame.height - before.height) <= 1
        }
        guard !stable else { return }
        let exists = control.exists
        print("QA_TARGET line=\(line) exists=\(exists) enabled=\(exists && control.isEnabled) hit=\(exists && control.isHittable)")
        XCTFail("Control did not settle in a tappable position", file: file, line: line)
    }

    private func acknowledgeSavedKey() {
        let saved = app.switches["setup.savedRecoveryKey"]
        revealSetup(saved)
        let thumb = saved.switches.firstMatch
        let toggle = thumb.exists && thumb.isEnabled && thumb.isHittable ? thumb : saved
        revealSetup(toggle)
        waitForStableControl(toggle)
        XCTAssertEqual(saved.value as? String, "0")
        // SwiftUI sometimes exposes only the whole Form row, whose center
        // can land in the space between the key acknowledgement and its switch.
        // Tap the trailing native control once and finish each AX observation.
        let width = toggle.frame.width
        let x = width > 88 ? 1 - 32 / width : 0.5
        toggle.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
        let checked = observeUI(minimumSamples: 2) {
            saved.exists && saved.value as? String == "1"
        }
        if !checked {
            print("QA_TARGET line=\(#line) exists=\(saved.exists) enabled=\(saved.exists && saved.isEnabled) hit=\(saved.exists && saved.isHittable)")
        }
        XCTAssertTrue(checked, "The recovery-key acknowledgement must turn on after a single tap")
    }

    func dismissSetupKeyboard() {
        let done = app.buttons["setup.dismissKeyboard"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertTrue(done.isHittable)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5), "Focus did not clear")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
    }

    private func exerciseSetupKeyboardAndValidation() {
        // CI runs each setup case in a freshly installed disposable simulator app.
        print("QA_FORM stage=launch")
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        enter(""); holdEquals()
        XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 15))
        let key = app.staticTexts["setup.newRecoveryKey"]
        revealSetup(key)
        let originalKey = key.label
        let tail = String(originalKey.filter { $0.isHexDigit }.suffix(8))
        XCTAssertEqual(tail.count, 8)
        print("QA_FORM stage=acknowledge")
        acknowledgeSavedKey()
        let confirm = app.textFields["setup.confirmRecoveryKey"]
        let create = app.buttons["Create Library"]
        func requirement(_ text: String) {
            revealSetup(create)
            XCTAssertFalse(create.isEnabled)
            let hint = app.staticTexts["setup.remainingRequirement"]
            revealSetup(hint)
            XCTAssertTrue(hint.label.contains(text), hint.label)
        }
        func replace(_ field: XCUIElement, count: Int, with text: String) {
            revealSetup(field, earlier: true)
            // At accessibility sizes the center of a field can be in the
            // middle of its text. Delete from the trailing edge and retype.
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count) + text)
        }
        print("QA_FORM stage=confirm")
        revealSetup(confirm); confirm.tap(); confirm.typeText(String(tail.prefix(6)))
        dismissSetupKeyboard()
        requirement("exactly 8")
        replace(confirm, count: 6, with: "ZZZZZZZZ")
        dismissSetupKeyboard()
        requirement("does not match")
        replace(confirm, count: 8, with: tail)
        dismissSetupKeyboard()
        requirement("new calculator code")
        print("QA_FORM stage=code")
        let code = app.secureTextFields["New calculator code"]
        revealSetup(code, earlier: true); code.tap(); code.typeText("96385274")
        dismissSetupKeyboard()
        requirement("again")
        let repeatCode = app.secureTextFields["Confirm calculator code"]
        revealSetup(repeatCode, earlier: true); repeatCode.tap(); repeatCode.typeText("963852")
        dismissSetupKeyboard()
        requirement("do not match")
        replace(repeatCode, count: 6, with: "96385274")
        dismissSetupKeyboard()
        revealSetup(create); XCTAssertTrue(create.isEnabled)
        print("QA_FORM stage=keyboard")
        // Scroll away while the number pad is open, visit cloud recovery,
        // and return without re-focusing or losing the completed form.
        revealSetup(code, earlier: true); code.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let cloud = app.buttons["Restore from Cloud"]
        // Start above the keyboard and drag past it to exercise interactive
        // dismissal even when the link already peeks through at the top.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.30))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.94)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        revealSetup(cloud, earlier: true)
        XCTAssertTrue(cloud.isHittable); cloud.tap()
        print("QA_FORM stage=cloud")
        XCTAssertTrue(app.navigationBars["Cloud Recovery"].waitForExistence(timeout: 10))
        let heading = app.staticTexts["cloud.recoveryHeading"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["cloud.recoveryHeading"].exists)
        capture("cloud-recovery-heading-and-services")
        for provider in ["MEGA", "Koofr"] {
            let service = app.buttons["cloud.service." + provider]
            reveal(service)
            XCTAssertTrue(service.isEnabled && service.isHittable)
            service.tap()
            XCTAssertTrue(app.navigationBars[provider].waitForExistence(timeout: 10))
            XCTAssertTrue(app.textFields["Email"].exists)
            back()
        }
        back()
        XCTAssertTrue(app.navigationBars["Welcome"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        revealSetup(key); XCTAssertEqual(key.label, originalKey)
        revealSetup(create); XCTAssertTrue(create.isEnabled)
        capture("setup-complete-keyboard-dismissed")
        print("QA_FORM stage=create")
        create.tap()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 30))
        tap("Lock & Return to Calculator")
        enter("96385274"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 20))
    }

    func createDisposableLibrary(fromBackups: Bool = false) {
        // Create only this disposable simulator's vault through ordinary setup.
        let key = app.staticTexts["setup.newRecoveryKey"]
        revealSetup(key)
        let tail = String(key.label.filter { $0.isHexDigit }.suffix(8))
        XCTAssertEqual(tail.count, 8)
        acknowledgeSavedKey()
        let confirm = app.textFields["setup.confirmRecoveryKey"]
        revealSetup(confirm); confirm.tap(); confirm.typeText(tail)
        dismissSetupKeyboard()
        for label in ["New calculator code", "Confirm calculator code"] {
            let field = app.secureTextFields[label]
            revealSetup(field); field.tap(); field.typeText("963852")
            dismissSetupKeyboard()
        }
        let create = app.buttons[fromBackups ? "Create Library from Backups" : "Create Library"]
        revealSetup(create)
        waitForStableControl(create)
        XCTAssertTrue(create.isEnabled)
        create.tap()
        guard app.buttons["Add to Library"].waitForExistence(timeout: 30) else {
            // A form can contain a recovery key. Diagnose transitions only.
            let state = [
                fromBackups, create.exists && create.isEnabled,
                app.navigationBars["Welcome"].exists, app.alerts.firstMatch.exists,
                app.progressIndicators.firstMatch.exists, app.buttons["Equals"].exists && app.buttons["Equals"].isHittable,
                app.staticTexts["setup.remainingRequirement"].exists
            ].map { $0 ? "1" : "0" }.joined()
            print("QA_SETUP state=\(state)")
            return XCTFail("One confirmed Create Library tap did not open Library")
        }
    }

    private func verifyPreparedBackupSurvivesBackground(resumeFromLibrary: Bool = false) throws {
        // Exercise the real scene and both presentation-dismissal callbacks. A
        // model-only lock test cannot catch a view accidentally locking twice.
        tap("Create Backup")
        XCTAssertTrue(app.navigationBars["Create Backup"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.secureTextFields["backup.password"].exists)
        let export = app.buttons["backup.saveToFiles"]
        waitForStableControl(export)
        XCTAssertEqual(export.label, "Save to Files")
        export.tap()
        let save = app.buttons["Save"].firstMatch
        guard save.waitForExistence(timeout: 60) else {
            let ready = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Ready to save.")).firstMatch
            let state = [
                export.exists && export.isHittable, app.navigationBars["Backups"].exists,
                ready.exists, app.staticTexts["Backup not completed."].exists,
                app.navigationBars["FullDocumentManagerViewControllerNavigationBar"].exists,
                app.buttons["Cancel Backup"].exists, app.buttons["Equals"].exists && app.buttons["Equals"].isHittable
            ].map { $0 ? "1" : "0" }.joined()
            print("QA_SAVE state=\(state)")
            return XCTFail("Prepared archive must open the system Save picker")
        }
        XCTAssertTrue(save.isHittable)
        capture("backup-before-background")
        goHomeAndReturn()
        let calculatorReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: app.buttons["Equals"])
        XCTAssertEqual(XCTWaiter.wait(for: [calculatorReady], timeout: 15), .completed, "Backgrounding must hide the private library")
        let resume = app.buttons["backup.resume"].firstMatch
        XCTAssertFalse(resume.exists)
        XCTAssertFalse(save.exists)
        enter("963852"); holdEquals()
        let add = app.buttons["Add to Library"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertFalse(add.isEnabled, "The pending archive must still own the operation gate")
        XCTAssertEqual(resume.label, "Resume Backup")
        XCTAssertGreaterThanOrEqual(resume.frame.height, 43.9)
        XCTAssertTrue(resume.isEnabled && resume.isHittable)
        if resumeFromLibrary {
            XCTAssertTrue(app.staticTexts["Save or cancel the backup before adding more items."].exists)
            XCTAssertFalse(app.staticTexts["Tap + to add photos, videos, files or a backup."].exists)
            try captureCalculator("resume-backup")
            resume.tap()
        } else {
            // The full library journey also verifies the original Settings route.
            openLibrarySettings(); tap("Backups")
        }
        XCTAssertTrue(save.waitForExistence(timeout: 15), "The encrypted archive must survive dismissal and be offered after authentication")
        let canSave = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [canSave], timeout: 10), .completed)
        XCTAssertTrue(save.isHittable)
        capture("backup-after-background-reauthentication")
        cancelFilesPicker()
        let createBackup = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Create Backup")).firstMatch
        let retryReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: createBackup)
        XCTAssertEqual(XCTWaiter.wait(for: [retryReady], timeout: 10), .completed)
        if resumeFromLibrary {
            tap("Done")
            XCTAssertTrue(add.waitForExistence(timeout: 10))
            XCTAssertTrue(add.isEnabled)
            XCTAssertFalse(resume.exists)
            XCTAssertTrue(app.buttons["Add Photos or Files"].waitForExistence(timeout: 5))
            openLibrarySettings(); tap("Backups")
        }
    }

    func openDisposableLibrary() {
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        // A fresh focused run creates a disposable library; the full suite may
        // already have created this same test library through its setup journey.
        enter("963852"); holdEquals()
        if !app.buttons["Add to Library"].waitForExistence(timeout: 3) {
            enter(""); holdEquals()
            XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 15))
            createDisposableLibrary()
        }
    }

    func openPhotosFromLibrary() {
        tap("Add to Library")
        // Resolve the actual row, as tap() does. A system image can add a
        // second label and the sheet title need not be a navigation bar.
        let routes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Photos & Videos"))
        XCTAssertTrue(routes.firstMatch.waitForExistence(timeout: 10))
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var previous = CGRect.zero
        repeat {
            let controls = routes.allElementsBoundByIndex.filter { $0.isHittable && $0.isEnabled }
            if controls.count == 1, let route = controls.first {
                let frame = route.frame
                if !frame.isEmpty && frame == previous {
                    route.tap()
                    XCTAssertTrue(routes.firstMatch.waitForNonExistence(timeout: 5))
                    return
                }
                previous = frame
            } else {
                previous = .zero
            }
            Thread.sleep(forTimeInterval: 0.15)
        } while ProcessInfo.processInfo.systemUptime < deadline
        XCTFail("A single visible Photos route did not settle")
    }

    func importSeededPhoto() throws {
        openPhotosFromLibrary()
        try selectSeededPhoto()
        // Exercise the actual iOS read/write permission prompt. The restore
        // tests also check the resulting PhotoKit authorization independently.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let imported = app.staticTexts["1 Snap Imported"]
        let fullAccess = springboard.buttons["Allow Full Access"]
        let deadline = Date().addingTimeInterval(120)
        var granted = false
        let equals = app.buttons["Equals"]
        while !imported.exists && Date() < deadline {
            if fullAccess.exists && fullAccess.isHittable {
                fullAccess.tap()
                granted = true
            }
            if imported.waitForExistence(timeout: 2) { break }
            if granted && equals.exists && equals.isHittable {
                // Initial permission can deactivate the app before reading any
                // media. Resume the saved selection after authentication.
                granted = false
                print("QA_PICKER_REAUTH")
                // The system prompt can expose the keypad before the app
                // is active again. Verify one complete entry, never replay it.
                let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
                XCTAssertTrue(fullAccess.waitForNonExistence(timeout: 10))
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
                waitForInteractive(equals)
                XCTAssertTrue(display.waitForExistence(timeout: 10))
                XCTAssertTrue((display.value as? String) == "0", "The locked calculator must be clear")
                enter("963852")
                XCTAssertTrue(observeUI { (display.value as? String) == "Number entered" },
                              "The keypad did not reach a masked entry")
                holdEquals()
                waitForInteractive(app.buttons["Add to Library"])
                let resume = app.buttons["photos.resumeImport"].firstMatch
                waitForInteractive(resume)
                XCTAssertTrue(app.staticTexts["0 of 1 saved"].firstMatch.waitForExistence(timeout: 5))
                // Full access can resume an identified asset. An anonymous
                // selection still needs a fresh grant from the system picker.
                let action = resume.label
                XCTAssertTrue(action == "Continue" || action == "Select Photos")
                resume.tap()
                if action == "Select Photos" { try selectSeededPhoto() }
            }
        }
        XCTAssertTrue(imported.exists, "Photo import must commit: \(app.debugDescription)\nSystem: \(springboard.debugDescription)")
    }

    func testHiddenPreviewConsentEndsAtLock() throws {
        openDisposableLibrary()
        try importSeededPhoto()
        tap("Keep Originals")
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Photo, '")).firstMatch
        let covered = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Hidden photo'")).firstMatch
        func waitForThumbnail() {
            waitForStableControl(photo)
            XCTAssertTrue(observeUI { !(photo.value as? String ?? "").contains("Loading preview") })
            XCTAssertFalse((photo.value as? String ?? "").contains("Preview unavailable"))
            XCTAssertFalse(covered.exists)
        }
        func sampleCenter(_ tile: XCUIElement) throws -> [UInt8] {
            let frame = tile.frame
            return try calculatorPixels(at: CGPoint(x: frame.midX, y: frame.midY))
        }
        func checkCover(line: UInt = #line) throws {
            waitForStableControl(covered, line: line)
            XCTAssertFalse(photo.exists, line: line)
            // A blank tile can still be tappable and labelled correctly.
            let pixels = try sampleCenter(covered)
            XCTAssertGreaterThan(Int(pixels.max() ?? 0) - Int(pixels.min() ?? 0), 40, "Blank cover", line: line)
        }
        waitForThumbnail()
        let original = try sampleCenter(photo)
        photo.tap()
        tap("Snap Options"); tap("Details")
        let hide = app.switches["media.hidePreview"].firstMatch
        let photoLock = app.switches["media.protect"].firstMatch
        let cloudLock = app.switches["media.cloudLock"].firstMatch
        revealDetailsControl(cloudLock)
        revealDetailsControl(hide)
        for control in [hide, photoLock, cloudLock] {
            XCTAssertTrue(control.exists && control.isHittable && control.isEnabled)
            XCTAssertEqual(control.value as? String, "0")
        }
        XCTAssertLessThan(hide.frame.midY, photoLock.frame.midY)
        XCTAssertLessThan(photoLock.frame.midY, cloudLock.frame.midY)
        try captureCalculator("cover-controls")
        let toggle = hide.switches.firstMatch.exists ? hide.switches.firstMatch : hide
        XCTAssertTrue(toggle.isEnabled && toggle.isHittable)
        toggle.tap()
        let options = app.buttons["Snap Options"].firstMatch
        let question = app.staticTexts["View hidden photo?"]
        func resumeAfterLock() {
            waitForInteractive(app.buttons["Equals"])
            let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
            XCTAssertEqual(display.value as? String, "0")
            XCTAssertFalse(options.exists)
            XCTAssertFalse(question.exists)
            XCTAssertFalse(photo.exists)
            XCTAssertFalse(covered.exists)
            enter("963852"); holdEquals()
            waitForInteractive(covered)
            XCTAssertFalse(photo.exists)
        }
        try checkCover()
        capture("review-concealed")
        XCTAssertFalse(app.buttons["library.hidden"].exists)
        let add = app.buttons["Add to Library"].firstMatch
        waitForInteractive(add)
        XCTAssertGreaterThanOrEqual(add.frame.height, 43.9)
        XCTAssertGreaterThanOrEqual(add.frame.width, 43.9)

        // Hidden is a browsable album. Only the Settings manager can change
        // the stored preview flags through the Visible / Hidden picker.
        let hiddenShortcut = app.buttons["Hidden"].firstMatch
        let hiddenAlbum = app.navigationBars["Hidden"]
        let hiddenSort = app.buttons["hidden.sortMenu"].firstMatch
        let temporary = app.buttons["preview.temporary"].firstMatch
        let end = app.buttons["preview.end"].firstMatch
        func openHidden() {
            libraryTabBar.buttons["Collections"].tap()
            waitForInteractive(hiddenShortcut)
            hiddenShortcut.tap()
            XCTAssertTrue(hiddenAlbum.waitForExistence(timeout: 8))
            waitForInteractive(hiddenSort)
            XCTAssertFalse(app.segmentedControls.buttons["Visible"].exists)
            XCTAssertFalse(app.segmentedControls.buttons["Hidden"].exists)
            XCTAssertFalse(app.buttons["preview.apply"].exists)
            XCTAssertFalse(hiddenAlbum.buttons["Done"].exists)
        }
        func backFromHidden() {
            let previous = hiddenAlbum.buttons.element(boundBy: 0)
            waitForInteractive(previous)
            previous.tap()
            XCTAssertTrue(hiddenAlbum.waitForNonExistence(timeout: 8))
            waitForInteractive(hiddenShortcut)
        }
        openHidden()
        try checkCover()
        waitForInteractive(temporary)
        XCTAssertLessThan(temporary.frame.midX, hiddenSort.frame.midX)
        XCTAssertGreaterThanOrEqual(min(temporary.frame.height, temporary.frame.width), 43.9)
        hiddenSort.tap()
        waitForInteractive(app.buttons["Date Imported"].firstMatch)
        XCTAssertTrue(app.buttons["Custom Order"].exists)
        XCTAssertFalse(app.buttons["Custom Order"].isEnabled)
        try captureCalculator("hidden-sort")
        app.buttons["Date Imported"].tap()
        XCTAssertTrue(app.buttons["Date Imported"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(hiddenSort.value as? String, "Date Imported, newest first")
        backFromHidden()

        openLibrarySettings()
        let manager = app.buttons["settings.hidePreview"].firstMatch
        reveal(manager)
        waitForStableControl(manager)
        manager.tap()
        XCTAssertTrue(app.navigationBars["Hide Preview"].waitForExistence(timeout: 8))
        let noneVisible = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "No Visible Items")).firstMatch
        XCTAssertTrue(noneVisible.waitForExistence(timeout: 8))
        let visible = app.segmentedControls.buttons["Visible"].firstMatch
        waitForInteractive(visible)
        XCTAssertTrue(visible.isSelected)
        let hidden = app.segmentedControls.buttons["Hidden"].firstMatch
        waitForStableControl(hidden)
        hidden.tap()
        XCTAssertTrue(observeUI { hidden.exists && hidden.isSelected })
        XCTAssertTrue(noneVisible.waitForNonExistence(timeout: 8))
        let apply = app.buttons["preview.apply"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 6))
        XCTAssertFalse(apply.isEnabled)
        let savedSort = app.buttons["hidden.sortMenu"].firstMatch
        waitForInteractive(savedSort)
        XCTAssertEqual(savedSort.value as? String, "Date Imported, newest first")
        try captureCalculator("hidden-manager")
        waitForInteractive(covered)
        covered.tap()
        waitForInteractive(apply)
        apply.tap()
        XCTAssertTrue(app.staticTexts["Show Selected Previews?"].waitForExistence(timeout: 6))
        tap("Cancel")
        back()
        let lockManager = app.buttons["settings.photoLock"].firstMatch
        reveal(lockManager)
        waitForInteractive(lockManager)
        lockManager.tap()
        let unlocked = app.segmentedControls.buttons["Unlocked"].firstMatch
        waitForInteractive(unlocked)
        XCTAssertTrue(unlocked.isSelected)
        back()
        closeLibrarySettings()
        waitForInteractive(covered)
        let checkbox = app.buttons["Show all previews this session"]
        let close = app.buttons["media.viewer.close"].firstMatch
        let yes = app.buttons["Yes"].firstMatch
        let no = app.buttons["No"].firstMatch
        func ask() {
            waitForInteractive(covered)
            XCTAssertFalse(photo.exists)
            covered.tap()
            XCTAssertTrue(question.waitForExistence(timeout: 8))
            XCTAssertEqual(checkbox.value as? String, "Unchecked")
            XCTAssertFalse(options.exists && options.isHittable)
        }
        func grantSession() {
            ask()
            checkbox.tap()
            XCTAssertEqual(checkbox.value as? String, "Checked")
            yes.tap()
            waitForStableControl(options)
            XCTAssertFalse(question.exists)
        }
        ask()
        for control in [checkbox, yes, no] {
            waitForInteractive(control)
            XCTAssertGreaterThanOrEqual(control.frame.height, 43.9)
            XCTAssertGreaterThanOrEqual(control.frame.width, 43.9)
        }
        XCTAssertLessThan(yes.frame.maxX, no.frame.minX)
        XCTAssertLessThan(checkbox.frame.maxY, yes.frame.minY)
        capture("review-consent")
        checkbox.tap(); no.tap()
        XCTAssertTrue(question.waitForNonExistence(timeout: 8))
        ask(); yes.tap()
        waitForStableControl(options)
        XCTAssertFalse(question.exists)
        let visibleImage = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Imported image")).firstMatch
        XCTAssertTrue(visibleImage.waitForExistence(timeout: 8))
        let center = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 0, dy: 22)),
                     withVelocity: .slow, thenHoldForDuration: 0.35)
        guard observeUI({ options.exists && options.isHittable }) else {
            let details = app.buttons["media.viewer.details"]
            let state = [
                options.exists, close.exists && close.isHittable, question.exists, covered.exists,
                visibleImage.exists, details.exists && details.isHittable,
                app.buttons["Equals"].exists && app.buttons["Equals"].isHittable
            ].map { $0 ? "1" : "0" }.joined()
            print("QA_PULL state=\(state)")
            return XCTFail("A cancelled pull must leave the revealed viewer and its controls available")
        }
        waitForStableControl(options)
        XCTAssertFalse(question.exists)
        XCTAssertTrue(visibleImage.exists)
        XCTAssertTrue(close.isHittable)
        center.press(forDuration: 0.05, thenDragTo: center.withOffset(CGVector(dx: 0, dy: 130)),
                     withVelocity: .slow, thenHoldForDuration: 0.2)
        XCTAssertTrue(options.waitForNonExistence(timeout: 8))
        try checkCover()

        grantSession()
        close.tap()
        waitForThumbnail()
        let revealed = try sampleCenter(photo)
        let changed = zip(original, revealed).filter { abs(Int($0.0) - Int($0.1)) > 64 }
        XCTAssertLessThan(changed.count, original.count / 8, "The original thumbnail did not return")
        try captureCalculator("preview-session")
        photo.tap()
        waitForStableControl(options)
        XCTAssertFalse(question.exists)
        options.tap()
        tap("Lock & Return to Calculator")
        resumeAfterLock()
        ask(); checkbox.tap()
        goHomeAndReturn()
        resumeAfterLock()
        grantSession()
        goHomeAndReturn()
        resumeAfterLock()
        grantSession()
        close.tap()
        waitForThumbnail()
        app.terminate()
        app.launch()
        resumeAfterLock()
        XCTAssertEqual(app.buttons["library.filterMenu"].firstMatch.value as? String, "All, Date Captured, oldest first")

        func checkTemporaryStatus(_ title: String, ending: Bool) {
            backFromHidden()
            openLibrarySettings()
            reveal(manager)
            waitForInteractive(manager)
            manager.tap()
            XCTAssertTrue(app.navigationBars["Hide Preview"].waitForExistence(timeout: 8))
            waitForInteractive(end)
            XCTAssertEqual(end.label, "End Now")
            XCTAssertTrue(app.staticTexts[title].exists)
            let limit = NSPredicate(format: "label BEGINSWITH 'Until ' AND label ENDSWITH 'or session end'")
            XCTAssertTrue(app.staticTexts.matching(limit).firstMatch.exists)
            if ending {
                end.tap()
                waitForInteractive(temporary)
                XCTAssertFalse(app.staticTexts[title].exists)
            }
            back()
            closeLibrarySettings()
        }
        openHidden()
        XCTAssertEqual(hiddenSort.value as? String, "Date Imported, newest first")
        waitForInteractive(covered)
        XCTAssertFalse(photo.exists)
        try startTemporaryPreview(skipPromptsOnly: false)
        waitForThumbnail()
        checkTemporaryStatus("Previews visible", ending: true)
        try checkCover()

        openHidden()
        try startTemporaryPreview(skipPromptsOnly: true)
        checkTemporaryStatus("Prompts paused", ending: false)
        try checkCover()
        covered.tap()
        waitForStableControl(options)
        XCTAssertFalse(question.exists)
        close.tap()
        waitForInteractive(covered)
        XCTAssertFalse(photo.exists)
        openHidden()
        waitForStableControl(end)
        XCTAssertEqual(end.label, "End Temporary Access")
        end.tap()
        waitForInteractive(temporary)
        backFromHidden()
        libraryTabBar.buttons["Library"].tap()
        waitForInteractive(app.buttons["library.filterMenu"].firstMatch)
        ask(); no.tap()
        waitForInteractive(covered)
    }

    private func startTemporaryPreview(skipPromptsOnly: Bool) throws {
        let temporary = app.buttons["preview.temporary"].firstMatch
        waitForStableControl(temporary)
        XCTAssertEqual(temporary.label, "Show Temporarily")
        temporary.tap()
        let show = app.buttons["preview.show"].firstMatch
        let skip = app.buttons["preview.skip"].firstMatch
        let confirm = app.buttons["preview.confirm"].firstMatch
        waitForStableControl(show)
        if skipPromptsOnly {
            skip.tap()
            XCTAssertTrue(skip.isSelected)
            XCTAssertFalse(show.isSelected)
        } else {
            XCTAssertTrue(show.isSelected)
            XCTAssertFalse(skip.isSelected)
            XCTAssertEqual(show.label, "Show previews")
            XCTAssertEqual(skip.label, "Skip prompts only")
            for (id, label) in [("five", "5 minutes"), ("fifteen", "15 minutes"),
                                ("hour", "1 hour"), ("session", "This session"), ("until", "Until…")] {
                let row = app.buttons["preview." + id].firstMatch
                XCTAssertTrue(row.exists && row.isEnabled)
                XCTAssertEqual(row.label, label)
                XCTAssertEqual(row.isSelected, id == "fifteen")
            }
            try captureCalculator("preview-duration")
            let untilDate = app.descendants(matching: .any).matching(identifier: "preview.untilDate").firstMatch
            XCTAssertFalse(untilDate.exists)
            for id in ["hour", "session", "until", "five"] {
                let row = app.buttons["preview." + id].firstMatch
                waitForStableControl(row)
                row.tap()
                XCTAssertTrue(row.isSelected)
                if id == "until" { XCTAssertTrue(untilDate.waitForExistence(timeout: 5)) }
            }
            XCTAssertTrue(untilDate.waitForNonExistence(timeout: 5))
        }
        waitForStableControl(confirm)
        XCTAssertEqual(confirm.label, skipPromptsOnly ? "Skip Prompts" : "Show Previews")
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 8))
        let end = app.buttons["preview.end"].firstMatch
        waitForStableControl(end)
        XCTAssertEqual(end.label, "End Temporary Access")
    }

    func testOriginalDeletionDenial() throws {
        openDisposableLibrary()
        try importSeededPhoto()
        denyOriginalDeletion()
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Add to Library"].isHittable)
        // Find the exact seeded artwork again in the system picker.
        tap("Add to Library"); tap("Photos & Videos")
        try selectSeededPhoto()
        XCTAssertTrue(app.staticTexts["1 Snap Imported"].waitForExistence(timeout: 30))
        tap("Keep Originals")
    }

    private func denyOriginalDeletion() {
        tap("Delete 1 Original")
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let denyDeletion = springboard.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "Don't Allow", "Don’t Allow")).firstMatch
        XCTAssertTrue(denyDeletion.waitForExistence(timeout: 30), "Photos must confirm before deleting the disposable original")
        capture("photos-deletion-confirmation")
        denyDeletion.tap()
        XCTAssertTrue(denyDeletion.waitForNonExistence(timeout: 10))
        let keep = app.buttons["Keep Originals"]
        let equals = app.buttons["Equals"]
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            (keep.exists && keep.isHittable && keep.isEnabled) ||
                (!keep.exists && self.app.state == .runningForeground && equals.exists && equals.isHittable)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed)
        if !keep.exists && equals.exists && equals.isHittable {
            print("QA_RETURN_LOCKED")
            XCTAssertFalse(keep.exists)
            let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
            XCTAssertEqual(display.value as? String, "0")
            enter("963852"); holdEquals()
            XCTAssertTrue(app.staticTexts["Originals Kept"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["import.deleteOriginals"].exists)
        } else {
            print("QA_RETURN_REVIEW")
        }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            keep.exists && keep.isHittable && keep.isEnabled
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        keep.tap()
    }

    func testPhotoAccessForRestore() throws {
        openDisposableLibrary()
        try importSeededPhoto()
        tap("Keep Originals")
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        let photo = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, ")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15))
        photo.tap()
        XCTAssertTrue(app.buttons["Snap Options"].waitForExistence(timeout: 10))
        XCUIDevice.shared.press(.home)
        app.activate()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: app.buttons["Equals"])
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        XCTAssertFalse(app.buttons["Snap Options"].exists)
        XCTAssertFalse(app.buttons["Add to Library"].exists)
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 15))
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
    }

    func testManualBackupAcrossBackground() throws {
        openDisposableLibrary()
        openLibrarySettings(); tap("Backups")
        try verifyPreparedBackupSurvivesBackground(resumeFromLibrary: true)
        tap("Import Backup")
        XCTAssertTrue(app.buttons["Choose Backup Files"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Or share from Files"].exists)
        checkFilesPickerAndCancel("Choose Backup Files")
        let review = app.buttons["Review Backup"].firstMatch
        XCTAssertTrue(review.waitForExistence(timeout: 10))
        XCTAssertFalse(review.isEnabled)
        tap("Close")
        tap("Check a Backup")
        XCTAssertTrue(app.buttons["Choose Backup File"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Receive Backup from Files"].exists)
        XCTAssertFalse(app.staticTexts["Receive without the Picker"].exists)
        XCTAssertFalse(app.staticTexts["Sharing from Files is also available."].exists)
        let guidance = app.staticTexts["Choose one backup or all its parts. Your original stays in Files."]
        XCTAssertTrue(guidance.waitForExistence(timeout: 5))
        capture("backup-check-files-picker-only")
        checkFilesPickerAndCancel()
        let check = app.buttons["Check Backup"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 10))
        XCTAssertFalse(check.isEnabled)
        XCTAssertTrue(app.staticTexts["backup.pickerNotice"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["backup.pickerNotice"].label, "No file selected.")
        back()
        back(); closeLibrarySettings()
        tap("Add to Library"); tap("Import from Files")
        XCTAssertTrue(app.buttons["Choose Files"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Or share from Files"].exists)
        capture("files-import-picker-only")
        checkFilesPickerAndCancel("Choose Files")
        let apply = app.buttons["files.apply"].firstMatch
        XCTAssertTrue(apply.waitForExistence(timeout: 10))
        XCTAssertFalse(apply.isEnabled)
        tap("Close")
        tap("Lock & Return to Calculator")
        let locked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: app.buttons["Equals"])
        XCTAssertEqual(XCTWaiter.wait(for: [locked], timeout: 10), .completed)
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Add to Library"].isEnabled)
    }

    func testCalculatorSetupLibraryAndBackupJourneys() throws {
        saveSamples()
        app.launch()
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 15))
        tap("7"); tap("Add"); tap("6"); tap("Equals")
        let display = app.descendants(matching: .any).matching(identifier: "Calculator display").firstMatch
        XCTAssertEqual(display.value as? String, "13")
        capture("01-calculator")

        enter("1"); tap("Divide"); tap("0"); tap("Equals")
        XCTAssertEqual(display.value as? String, "Result is undefined.")
        tap("Delete last character"); tap("2"); tap("Equals")
        XCTAssertEqual(display.value as? String, "0.5")
        enter("1"); tap("Add"); tap("Equals")
        XCTAssertEqual(display.value as? String, "Check the expression.")
        tap("2"); tap("Equals")
        XCTAssertEqual(display.value as? String, "3")
        enter("5"); tap("Add"); tap("3"); tap("Change sign"); tap("Equals")
        XCTAssertEqual(display.value as? String, "2")
        tap("Change sign"); tap("Equals")
        XCTAssertEqual(display.value as? String, "-2")

        // Evaluating the starter entry must not turn a later hold into access.
        enter("160159"); tap("Add"); tap("1"); tap("Equals")
        tap("Change sign"); tap("Change sign"); holdEquals()
        XCTAssertFalse(app.staticTexts["A space of your own."].exists)
        XCTAssertFalse(app.staticTexts["Recover access."].exists)
        // History results retain computed provenance even when edited down to
        // the exact starter code; fresh digits after a result remain allowed.
        enter("1601599"); tap("Add"); tap("1"); tap("Equals"); tap("History"); tap("1601599+1")
        tap("Delete last character"); holdEquals()
        XCTAssertFalse(app.staticTexts["A space of your own."].exists)
        XCTAssertFalse(app.staticTexts["Recover access."].exists)
        enter("160160"); tap("Equals"); holdEquals()
        XCTAssertFalse(app.staticTexts["A space of your own."].exists)
        XCTAssertFalse(app.staticTexts["Recover access."].exists)
        enter("160160"); holdEquals()
        XCTAssertFalse(app.staticTexts["A space of your own."].exists)
        enter(""); holdEquals()
        XCTAssertTrue(app.staticTexts["A space of your own."].waitForExistence(timeout: 15))

        createDisposableLibrary()
        assertLibraryTabSelected("Library")
        let libraryTab = libraryTabBar.buttons["Library"]
        let collectionsTab = libraryTabBar.buttons["Collections"]
        let searchTab = librarySearchTab
        let initial = app.staticTexts["Your memories go here"]
        let filtered = app.staticTexts["No Photos"]
        let showAll = app.buttons["Show All Snaps"].firstMatch
        XCTAssertTrue(initial.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add Photos or Files"].isHittable)
        let menu = app.buttons["library.filterMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(min(menu.frame.height, menu.frame.width), 43.9)
        func pressPhotos(select: Bool, record: Bool = false) throws {
            XCTAssertTrue(menu.isHittable && menu.isEnabled)
            menu.tap()
            let choice = app.buttons[select ? "Photos" : "All"].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5))
            XCTAssertTrue(choice.isHittable)
            choice.tap()
            XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
            XCTAssertTrue((select ? filtered : initial).waitForExistence(timeout: 5))
            XCTAssertTrue((menu.value as? String)?.hasPrefix(select ? "Photos," : "All,") == true)
            XCTAssertEqual(showAll.exists, select)
            if record { try captureCalculator("filter-photos") }
        }
        try captureCalculator("filter-all")
        try pressPhotos(select: true, record: true)
        try pressPhotos(select: false)
        try pressPhotos(select: true)

        collectionsTab.tap()
        assertLibraryTabSelected("Collections")
        XCTAssertTrue(app.buttons["album.collapseUtilities"].waitForExistence(timeout: 10))
        let deleted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Recently Deleted")).firstMatch
        reveal(deleted); deleted.tap()
        let nothingDeleted = app.staticTexts["Nothing Deleted"]
        XCTAssertTrue(nothingDeleted.waitForExistence(timeout: 5))
        let trashSort = app.buttons["recentlyDeleted.sortMenu"].firstMatch
        XCTAssertTrue(trashSort.waitForExistence(timeout: 5))
        trashSort.tap()
        XCTAssertTrue(app.buttons["Oldest First"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Custom Order"].exists)
        XCTAssertFalse(app.buttons["Custom Order"].isEnabled)
        try captureCalculator("deleted-sort")
        app.buttons["Oldest First"].tap()
        XCTAssertTrue(app.buttons["Oldest First"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(trashSort.value as? String, "Date Captured, oldest first")
        libraryTab.tap()
        XCTAssertEqual(menu.value as? String, "Photos, Date Captured, oldest first")
        XCTAssertTrue(app.staticTexts["No Photos"].waitForExistence(timeout: 5))
        let allSnaps = app.buttons["Show All Snaps"].firstMatch
        XCTAssertTrue(allSnaps.isHittable)
        XCTAssertGreaterThanOrEqual(allSnaps.frame.height, 43.9)
        allSnaps.tap()
        XCTAssertTrue(app.buttons["Add Photos or Files"].waitForExistence(timeout: 5))
        menu.tap()
        XCTAssertTrue(app.buttons["Date Imported"].waitForExistence(timeout: 5))
        app.buttons["Date Imported"].tap()
        capture("02-library")

        let searchField = app.textFields.matching(NSPredicate(
            format: "label BEGINSWITH %@ OR placeholderValue BEGINSWITH %@", "Search names, albums", "Search names, albums"
        )).firstMatch
        searchTab.tap()
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        assertLibraryTabSelected("Search")
        for tab in [libraryTab, collectionsTab, libraryTab, searchTab, collectionsTab] { tab.tap() }
        XCTAssertTrue(nothingDeleted.waitForExistence(timeout: 5))
        assertLibraryTabSelected("Collections")
        XCTAssertEqual(trashSort.value as? String, "Date Captured, oldest first")
        capture("03-recently-deleted")
        libraryTab.tap()
        collectionsTab.doubleTap() // Return to the retained album, then immediately reselect to pop.
        XCTAssertTrue(deleted.waitForExistence(timeout: 5) && deleted.isHittable)
        XCTAssertFalse(nothingDeleted.exists && nothingDeleted.isHittable)
        assertLibraryTabSelected("Collections")
        openLibrarySettings()
        capture("04-settings")
        XCTAssertFalse(app.buttons["Storage"].exists)
        checkCameraSaves()
        let textSearch = app.buttons["settings.textSearch"].firstMatch
        if !textSearch.isHittable { app.swipeDown() }
        reveal(textSearch)
        textSearch.tap()
        let indexing = app.switches["Photo Indexing"]
        XCTAssertTrue(indexing.waitForExistence(timeout: 5))
        let indexingToggle = indexing.switches.firstMatch.exists ? indexing.switches.firstMatch : indexing
        if indexing.value as? String == "1" { indexingToggle.tap() }
        back()
        let backups = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Backups")).firstMatch
        if !backups.isHittable { app.swipeDown() }
        tap("Backups")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Create Backup")).firstMatch.exists)
        try verifyPreparedBackupSurvivesBackground()
        tap("Import Backup")
        XCTAssertTrue(app.buttons["Choose Backup Files"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Review Backup"].isEnabled)
        capture("05-backup-import")
        checkFilesPickerAndCancel("Choose Backup Files")
        XCTAssertFalse(app.buttons["Review Backup"].isEnabled)
        tap("Close")
        tap("Check a Backup")
        XCTAssertTrue(app.buttons["Choose Backup File"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Choose Backup Folder"].exists)
        capture("06-backup-check")
        checkFilesPickerAndCancel()
        back()
        tap("Send via AirDrop")
        XCTAssertTrue(app.buttons["transfer.prepare"].waitForExistence(timeout: 10))
        back()
        tap("Backup Status")
        let deletionGuard = app.switches["backup.requireBeforeDeletion"].firstMatch
        XCTAssertTrue(app.navigationBars["Backup Status"].waitForExistence(timeout: 10))
        reveal(deletionGuard)
        let toggle = deletionGuard.switches.firstMatch.exists ? deletionGuard.switches.firstMatch : deletionGuard
        XCTAssertEqual(toggle.value as? String, "0", "A new library must not require a cloud account")
        capture("backup-health")
        back(); back(); closeLibrarySettings()
        searchTab.tap()
        let namesOnly = app.textFields["Search names, albums or tags"]
        XCTAssertTrue(namesOnly.waitForExistence(timeout: 5))
        namesOnly.tap(); namesOnly.typeText("no-such-photo\n")
        let clear = app.buttons["Clear Search"].firstMatch
        XCTAssertTrue(clear.waitForExistence(timeout: 8))
        XCTAssertTrue(clear.isHittable)
        clear.tap()
        XCTAssertFalse(app.buttons["Clear Search Query"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        namesOnly.typeText("no-such-photo\n")
        tap("Photo Indexing")
        XCTAssertTrue(indexing.waitForExistence(timeout: 5))
        indexingToggle.tap()
        tap("Done")
        let fullSearch = app.textFields["Search names, albums, tags or text"]
        XCTAssertTrue(fullSearch.waitForExistence(timeout: 5))
        libraryTab.tap()
        searchTab.tap()
        XCTAssertEqual(fullSearch.value as? String, "no-such-photo")
        app.buttons["Clear Search Query"].tap()
        XCTAssertFalse(app.buttons["Clear Search Query"].exists)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        fullSearch.typeText("second query\n")
        XCTAssertEqual(fullSearch.value as? String, "second query")
        libraryTab.tap()
        tap("Add to Library"); tap("Import from Files")
        XCTAssertTrue(app.buttons["Choose Files"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["files.apply"].isEnabled)
        capture("07-files-import"); tap("Close")
        try importSeededPhoto()
        capture("photo-import-completed")
        denyOriginalDeletion()
        // The count is a button that clears the active filter, not static text.
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Add to Library"].isHittable,
                      "Dismissing a system alert must restore usable library controls")
        capture("populated-library")
        openLibrarySettings()
        checkCameraSaves()
        closeLibrarySettings()
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10))
        let importedPhoto = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Photo, ")).firstMatch
        XCTAssertTrue(importedPhoto.waitForExistence(timeout: 10))
        try verifyPreviewReturnsToPhoto(importedPhoto)
        importedPhoto.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 5))
        XCTAssertFalse(libraryTab.exists && libraryTab.isHittable)
        checkPhotoSafeguards()
        checkAlbumTagBoxes()
        importedPhoto.press(forDuration: 0.85)
        tap("Share")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "1 selected")).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        tap("Save to Photos")
        let confirmation = app.descendants(matching: .any).matching(identifier: "export.result").firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 30), "Missing save confirmation: \(app.alerts.firstMatch.exists ? "alert presented" : "no alert")")
        XCTAssertEqual(confirmation.label, "Saved 1 to Photos.")
        XCTAssertFalse(app.buttons["Save to Photos"].isEnabled)
        let privateCopy = app.buttons["Share Photo Copies without Metadata"]
        reveal(privateCopy)
        XCTAssertTrue(privateCopy.isEnabled)
        capture("save-original-to-photos")
        tap("Done")
        if app.buttons["Cancel"].exists { tap("Cancel") }
        tap("Lock & Return to Calculator")
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 10))
        // An empty hold reaches recovery. Cancelling reset
        // must dismiss its keyboard/dialog without touching imported content.
        enter(""); holdEquals()
        XCTAssertTrue(app.navigationBars["Recovery"].waitForExistence(timeout: 15), app.debugDescription)
        let eraseNavigation = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Erase and Start Over")).firstMatch
        reveal(eraseNavigation)
        eraseNavigation.tap()
        let eraseField = app.textFields["erase.confirmation"]
        XCTAssertTrue(eraseField.waitForExistence(timeout: 5))
        eraseField.tap(); eraseField.typeText("ERASE")
        tap("Erase and Start Over")
        let eraseAlert = app.alerts["Permanently erase this library?"]
        XCTAssertTrue(eraseAlert.waitForExistence(timeout: 5))
        XCTAssertTrue(eraseAlert.buttons["Cancel"].isHittable)
        XCTAssertTrue(eraseAlert.buttons["Erase Library Permanently"].isHittable)
        let keyboardDismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [keyboardDismissed], timeout: 5), .completed)
        capture("erase-cancel-confirmation")
        eraseAlert.buttons["Cancel"].tap()
        XCTAssertTrue(eraseField.waitForExistence(timeout: 5))
        back(); tap("Use My Calculator Code")
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["1 Snap"].waitForExistence(timeout: 10))
        verifyPersonalCodeRequired()
        app.terminate()

        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        enter("963852"); holdEquals()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 15))
        assertLibraryAddPlacement()
        capture("08-library-accessibility")
        openLibrarySettings()
        capture("09-settings-accessibility")
        let appearance = app.buttons["settings.appearance"].firstMatch
        reveal(appearance); appearance.tap()
        reveal(app.buttons["Dark"])
        app.buttons["Dark"].tap()
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        back()
        capture("10-settings-dark-accessibility")
        closeLibrarySettings()
        assertLibraryTabSelected("Library")
        for tab in [collectionsTab, libraryTab, searchTab] { tab.tap() }
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        assertLibraryTabSelected("Search")
        capture("search-dark-accessibility")
        libraryTab.tap()
        XCTAssertTrue(importedPhoto.waitForExistence(timeout: 5))
        importedPhoto.press(forDuration: 0.85)
        XCTAssertTrue(app.staticTexts["1 Snap Selected"].waitForExistence(timeout: 5))
        XCTAssertFalse(libraryTab.exists && libraryTab.isHittable)
        capture("selection-dark-accessibility")
        tap("Cancel")
        assertLibraryTabSelected("Library")
        tap("Lock & Return to Calculator")
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 10))
        capture("11-calculator-dark-accessibility")

        try verifyNativeFilesImport()
    }
}
