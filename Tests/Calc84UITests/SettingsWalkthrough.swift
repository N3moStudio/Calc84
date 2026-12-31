import XCTest
import UIKit

extension Calc84UITests {
    // A white thumb on a white track can pass the accessibility value checks.
    // Inspect a narrow strip of the synthetic screen, covering both the native
    // switch and a possible trailing inset when XCTest reports the whole row.
    func checkSwitchThumb(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) throws {
        let child = row.switches.firstMatch
        let frame = (child.exists ? child : row).frame
        let bounds = app.frame
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / bounds.width
        let sample = CGRect(x: frame.maxX - bounds.minX - 84, y: frame.midY - bounds.minY - 2,
                            width: 84, height: 4)
        let area = sample.applying(.init(scaleX: scale, y: scale)).integral
        let strip = try XCTUnwrap(image.cropping(to: area))
        var pixels = [UInt8](repeating: 0, count: 84)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 84, height: 1,
                bitsPerComponent: 8, bytesPerRow: 84, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(strip, in: CGRect(x: 0, y: 0, width: 84, height: 1))
        }
        // iOS 26 renders a ~37 pt thumb in a ~63 pt track. The medium
        // presentation scales both slightly. A solid white track is a failure.
        let span = pixels.split(whereSeparator: { $0 < 230 }).map(\.count).max() ?? 0
        XCTAssertTrue((18...44).contains(span), "Expected a distinct switch thumb, saw \(span) pt",
                      file: file, line: line)
    }

    func testSettingsSearchAndReturnWalkthrough() throws {
        openDisposableLibrary()
        let empty = app.staticTexts["Your memories go here"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        let card = app.buttons["settings.appearance"].firstMatch
        let field = app.searchFields.firstMatch
        let emergency = app.switches["privacy.doubleEquals"].firstMatch
        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        func visit(_ name: String, title: String? = nil) {
            tap(name)
            XCTAssertTrue(app.navigationBars[title ?? name].waitForExistence(timeout: 10))
        }
        func returnTo(_ title: String) {
            back()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
        }

        // Only the empty library's directory and three read-only overviews
        // are recorded. Do this before focusing search or opening any editor.
        openLibrarySettings()
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(card.isHittable)
        let originalAppearance = card.label
        for (name, purpose) in [("Backups", "Files"), ("Cloud Backups", "MEGA or Koofr"),
                                ("Code & Recovery", "emergency lock"), ("Hide Preview", "before viewing"),
                                ("Photo Lock", "Block deletion"), ("Cloud Lock", "Block new uploads")] {
            let destination = row(name)
            XCTAssertTrue(destination.waitForExistence(timeout: 5), name)
            XCTAssertTrue(destination.label.contains(purpose) || (destination.value as? String)?.contains(purpose) == true, name)
        }
        try captureCalculator("walkthrough-settings")

        visit("Code & Recovery")
        XCTAssertTrue(emergency.waitForExistence(timeout: 8))
        XCTAssertEqual(emergency.value as? String, "0")
        XCTAssertFalse(app.switches["privacy.publicMath"].firstMatch.exists)
        XCTAssertLessThan(row("Change Calculator Code").frame.midY, row("Replace Recovery Key").frame.midY)
        XCTAssertLessThan(row("Replace Recovery Key").frame.midY, emergency.frame.midY)
        XCTAssertFalse(row("Photo Indexing").exists)
        for name in ["Hide Preview", "Photo Lock", "Cloud Lock"] {
            XCTAssertFalse(row(name).exists, name)
        }
        try captureCalculator("walkthrough-privacy")
        let help = row("Recovery Help")
        reveal(help)
        XCTAssertLessThan(emergency.frame.midY, help.frame.midY)
        returnTo("Settings")

        visit("Backups")
        let guidance = app.descendants(matching: .any).matching(identifier: "backup.guidance").firstMatch
        XCTAssertTrue(guidance.waitForExistence(timeout: 8))
        XCTAssertTrue(guidance.label.contains("Files backup needed"))
        var previous = guidance
        for name in ["Create Backup", "Import Backup", "Check a Backup", "Send via AirDrop"] {
            let buttons = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name))
            XCTAssertTrue(buttons.firstMatch.waitForExistence(timeout: 8), name)
            XCTAssertEqual(buttons.count, 1, name)
            XCTAssertTrue(buttons.firstMatch.isEnabled && buttons.firstMatch.isHittable, name)
            XCTAssertLessThan(previous.frame.midY, buttons.firstMatch.frame.midY, name)
            previous = buttons.firstMatch
        }
        Thread.sleep(forTimeInterval: 0.25)
        try captureCalculator("walkthrough-backups")
        let create = row("Create Backup")
        let frame = create.frame
        XCTAssertGreaterThanOrEqual(frame.height, 48)
        XCTAssertGreaterThan(frame.width, app.frame.width * 0.6)
        let fill = try calculatorPixels(at: CGPoint(x: frame.minX + 36, y: frame.midY))
        let background = try calculatorPixels(at: CGPoint(x: app.frame.minX + 10, y: frame.midY))
        let contrast = abs(fill.map(Int.init).reduce(0, +) - background.map(Int.init).reduce(0, +))
        XCTAssertGreaterThan(contrast, fill.count * 120, "Create Backup must stand out from the canvas")
        let reminders = app.switches["backup.reminders"].firstMatch
        reveal(reminders)
        try checkSwitchThumb(reminders)
        visit("Create Backup")
        XCTAssertTrue(app.buttons["backup.saveToFiles"].waitForExistence(timeout: 8))
        returnTo("Backups")
        returnTo("Settings")
        for (identifier, emptyState) in [("settings.hidePreview", "No Visible Items"),
                                         ("settings.photoLock", "No Unlocked Items"),
                                         ("settings.cloudLock", "No Items With Cloud Lock Off")] {
            let link = app.buttons[identifier].firstMatch
            reveal(link)
            link.tap()
            XCTAssertTrue(app.staticTexts[emptyState].waitForExistence(timeout: 8))
            returnTo("Settings")
        }
        reveal(row("About"))
        visit("About")
        let size = app.descendants(matching: .any).matching(identifier: "settings.librarySize").firstMatch
        XCTAssertFalse(size.exists)
        XCTAssertFalse(app.staticTexts["Library size"].exists)
        XCTAssertTrue(row("Recovery guide").waitForExistence(timeout: 8))
        try captureCalculator("walkthrough-about")
        visit("Recovery guide", title: "Recovery Guide")
        Thread.sleep(forTimeInterval: 2.5)
        returnTo("About")
        returnTo("Settings")
        closeLibrarySettings()
        XCTAssertTrue(empty.waitForExistence(timeout: 10))

        // Narrow a shared term, replace the query in the same focused field,
        // and follow the filtered destination without changing its switches.
        openLibrarySettings()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("cloud lock")
        let cloudLock = app.buttons["settings.cloudLock"].firstMatch
        XCTAssertTrue(cloudLock.waitForExistence(timeout: 6))
        XCTAssertTrue(cloudLock.isHittable)
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertFalse(row("Cloud Backups").exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "cloud lock".count))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("ocr")
        let indexing = app.buttons["settings.textSearch"]
        XCTAssertTrue(indexing.waitForExistence(timeout: 6))
        XCTAssertTrue(indexing.isHittable)
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("camera saves")
        let cameraSaves = app.buttons["settings.cameraSaves"].firstMatch
        waitForInteractive(cameraSaves)
        XCTAssertTrue(cameraSaves.label.hasPrefix("Camera Saves"))
        XCTAssertTrue(indexing.waitForNonExistence(timeout: 5))
        XCTAssertFalse(card.exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "camera saves".count))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("library tools")
        let noResults = app.descendants(matching: .any).matching(identifier: "settings.noResults").firstMatch
        XCTAssertTrue(noResults.waitForExistence(timeout: 6))
        XCTAssertFalse(cameraSaves.exists || row("Library Tools").exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "library tools".count))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("backup")
        let backups = row("Backups")
        let cloud = row("Cloud Backups")
        let privacy = row("Code & Recovery")
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
        XCTAssertTrue(backups.exists && cloud.exists)
        XCTAssertFalse(privacy.exists)
        field.typeText(" reminders")
        XCTAssertTrue(cloud.waitForNonExistence(timeout: 5))
        XCTAssertTrue(backups.isHittable)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "backup reminders".count))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("choose backup files")
        XCTAssertTrue(cloud.waitForNonExistence(timeout: 5))
        XCTAssertTrue(backups.isHittable)
        XCTAssertFalse(privacy.exists)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "choose backup files".count))
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        field.typeText("hide preview\n")
        XCTAssertTrue(backups.waitForNonExistence(timeout: 5))
        XCTAssertFalse(privacy.exists)
        let preview = app.buttons["settings.hidePreview"].firstMatch
        XCTAssertTrue(preview.isHittable)
        preview.tap()
        XCTAssertTrue(app.staticTexts["No Visible Items"].waitForExistence(timeout: 8))
        back()
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        tap("Lock & Return to Calculator")
        XCTAssertTrue(app.buttons["Equals"].waitForExistence(timeout: 10))
        XCTAssertTrue(field.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Add to Library"].exists)

        enter("963852")
        holdEquals()
        XCTAssertTrue(empty.waitForExistence(timeout: 15))
        openLibrarySettings()
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        XCTAssertEqual(card.label, originalAppearance)
        XCTAssertTrue(backups.exists && cloud.exists && privacy.exists)
        closeLibrarySettings()
        XCTAssertTrue(app.buttons["Add to Library"].waitForExistence(timeout: 10))
        XCTAssertTrue(empty.exists)
    }
}
