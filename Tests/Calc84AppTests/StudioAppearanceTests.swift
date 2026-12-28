import XCTest
import SwiftUI
import UIKit
import CalcCore
@testable import Calc84

final class StudioAppearanceTests: XCTestCase {
    @MainActor
    func testBlackDefaultAndManualDisplayOverrides() {
        XCTAssertEqual(EnvironmentValues().calc84Theme, .dark)
        XCTAssertEqual(Calc84Theme(storedValue: nil).preferredScheme, .dark)
        XCTAssertEqual(Calc84Theme.light.preferredScheme, .light)
        XCTAssertNil(Calc84Theme.system.preferredScheme)
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection(userInterfaceStyle: style)
            func check(_ ink: Calc84Theme.Ink, _ theme: Calc84Theme, expected: CGFloat) {
                let color = Calc84Palette.ui(ink, theme: theme).resolvedColor(with: traits)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
                XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &alpha))
                for channel in [r, g, b] { XCTAssertEqual(channel, expected, accuracy: 0.001) }
                XCTAssertEqual(alpha, 1)
            }
            check(.canvas, .defaultStyle, expected: 0)
            check(.text, .defaultStyle, expected: 1)
            check(.canvas, .light, expected: 242 / 255)
            check(.canvas, .system, expected: style == .dark ? 0 : 242 / 255)
        }
    }

    func testStudioTextSpacingAndAccessibilityMatrix() {
        let ordinary: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        let accessible: [DynamicTypeSize] = [.accessibility1, .accessibility2, .accessibility3,
                                             .accessibility4, .accessibility5]
        let choices = StudioSize.allCases
        XCTAssertEqual(choices.map(\.rawValue), Array(-2...4))
        XCTAssertEqual(choices.map(\.title), ["Ultra compact", "Extra compact", "Compact", "Small",
                                             "Standard", "Large", "Largest"])
        let spacing: [CGFloat] = [0, 2, 4, 2, 0, 0, 0]
        let padding: [CGFloat] = [12, 13, 14, 16, 16, 16, 16]
        for (i, scale) in choices.enumerated() {
            XCTAssertEqual(StudioSize.read(scale.rawValue), scale)
            XCTAssertEqual(scale.adjusted(by: 1), i == 6 ? nil : choices[i + 1])
            XCTAssertEqual(scale.adjusted(by: -1), i == 0 ? nil : choices[i - 1])
            XCTAssertNil(scale.adjusted(by: 0))
            XCTAssertNil(scale.adjusted(by: 2))
            for (index, size) in ordinary.enumerated() {
                let expected = max(0, min(6, index + i - 5))
                XCTAssertEqual(scale.relative(to: size), ordinary[expected])
            }
            for size in accessible { XCTAssertEqual(scale.relative(to: size), size) }
            XCTAssertEqual(scale.extraTextSpacing, spacing[i])
            XCTAssertEqual(scale.metric(regular: 16, compact: 14, accessibility: false), padding[i])
            XCTAssertEqual(scale.metric(regular: 16, compact: 14, accessibility: true), 16)
        }
        XCTAssertEqual(StudioSize.read(99), .ultraCompact)
        XCTAssertEqual(StudioSize.read(-99), .ultraCompact)
    }

    func testSizeSliderReleaseUsesBothEndsAndSevenStops() {
        for (index, size) in StudioSize.allCases.enumerated() {
            XCTAssertEqual(size.stop, index)
            XCTAssertEqual(StudioSize.nearestStop(Float(index)), size)
            let offset = CGFloat(index * 39)
            XCTAssertEqual(StudioSize.position(at: 19 + offset, minimum: 19, maximum: 253), Float(index))
            XCTAssertEqual(StudioSize.position(at: 253 - offset, minimum: 253, maximum: 19), Float(index))
            if index < 6 {
                XCTAssertEqual(StudioSize.nearestStop(Float(index) + 0.49), size)
                XCTAssertEqual(StudioSize.nearestStop(Float(index) + 0.51), size.adjusted(by: 1))
            }
        }
        for x: CGFloat in [-10, 1, 19] {
            XCTAssertEqual(StudioSize.position(at: x, minimum: 19, maximum: 253), 0)
            XCTAssertEqual(StudioSize.position(at: x, minimum: 253, maximum: 19), 6)
        }
        for x: CGFloat in [253, 271, 290] {
            XCTAssertEqual(StudioSize.position(at: x, minimum: 19, maximum: 253), 6)
            XCTAssertEqual(StudioSize.position(at: x, minimum: 253, maximum: 19), 0)
        }
        XCTAssertNil(StudioSize.position(at: 10, minimum: 19, maximum: 19))
        XCTAssertNil(StudioSize.position(at: .nan, minimum: 19, maximum: 253))
        XCTAssertEqual(StudioSize.nearestStop(-1), .ultraCompact)
        XCTAssertEqual(StudioSize.nearestStop(7), .largest)
        XCTAssertEqual(StudioSize.nearestStop(.nan), .ultraCompact)
    }

    @MainActor
    func testSliderCommitsOnlyTheReleaseAndDiscardsCancelledTracking() {
        let slider = StudioSizeControl(frame: CGRect(x: 0, y: 0, width: 272, height: 44))
        var changes: [StudioSize] = []
        slider.commit = { changes.append($0) }
        slider.display(.large)
        slider.previewPosition(1)
        slider.display(.large)
        XCTAssertEqual(slider.value, 1)
        XCTAssertTrue(changes.isEmpty)
        slider.finishDrag(at: StudioSize.position(at: 1, minimum: 19, maximum: 253))
        slider.sendActions(for: .valueChanged)
        XCTAssertEqual(changes, [.ultraCompact])
        XCTAssertEqual(slider.value, 0)
        slider.previewPosition(5)
        slider.finishDrag(at: nil)
        XCTAssertEqual(slider.value, 0)
        XCTAssertEqual(changes, [.ultraCompact])
        slider.previewPosition(5)
        slider.finishDrag(at: StudioSize.position(at: 271, minimum: 19, maximum: 253))
        XCTAssertEqual(changes, [.ultraCompact, .largest])
        XCTAssertEqual(slider.value, 6)
    }

    @MainActor
    func testNativeSizeSliderAdjustsOneStepAndAnnouncesItsPosition() {
        let slider = StudioSizeControl(frame: CGRect(x: 0, y: 0, width: 272, height: 44))
        XCTAssertEqual(slider.accessibilityIdentifier, "appearance.interfaceScale")
        XCTAssertEqual(slider.minimumValue, 0)
        XCTAssertEqual(slider.maximumValue, 6)
        var changes: [StudioSize] = []
        slider.commit = { changes.append($0) }
        slider.accessibilityDecrement()
        XCTAssertTrue(changes.isEmpty)
        for (index, size) in StudioSize.allCases.enumerated() {
            XCTAssertEqual(slider.value, Float(index))
            XCTAssertEqual(slider.accessibilityValue, "\(size.title), \(index + 1) of 7")
            slider.accessibilityIncrement()
        }
        XCTAssertEqual(changes, Array(StudioSize.allCases.dropFirst()))
        slider.accessibilityDecrement()
        XCTAssertEqual(changes.last, .large)
        slider.display(.small)
        XCTAssertEqual(slider.value, 3)
        XCTAssertEqual(changes.last, .large, "Updating the control from preferences must be silent")
        slider.isEnabled = false
        slider.accessibilityIncrement()
        XCTAssertEqual(slider.value, 3)
        XCTAssertEqual(changes.count, 7)
    }

    func testInstalledIconCatalogAndPreviews() throws {
        XCTAssertEqual(HomeIcon.installed(nil), .division)
        XCTAssertEqual(HomeIcon.installed("unrecognized"), .division)
        XCTAssertNil(HomeIcon.division.alternateName)
        let names = Set(HomeIcon.allCases.compactMap(\.alternateName))
        XCTAssertEqual(names, ["Classic", "Folded84", "CEquals", "FourKeys", "TwinBars", "Split84"])
        let icons = try XCTUnwrap(Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any])
        XCTAssertNotNil(icons["CFBundlePrimaryIcon"])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        XCTAssertEqual(Set(alternates.keys), names)
        var artwork = Set<Data>()
        for icon in HomeIcon.allCases {
            XCTAssertEqual(HomeIcon.installed(icon.alternateName), icon)
            let data = try Data(contentsOf: XCTUnwrap(icon.previewURL))
            XCTAssertTrue(artwork.insert(data).inserted)
            let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
            XCTAssertEqual(image.width, 256)
            XCTAssertEqual(image.height, 256)
        }
    }

    func testRememberedArtworkIsIndependentOfAHomeScreenReset() throws {
        let suite = "Calc84IconTests." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        XCTAssertEqual(HomeIcon.preference(in: prefs, systemName: nil), .division)
        XCTAssertEqual(HomeIcon.preference(in: prefs, systemName: "FourKeys"), .keys)
        for icon in HomeIcon.allCases {
            icon.remember(in: prefs)
            let relaunched = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertEqual(HomeIcon.preference(in: relaunched, systemName: nil), icon)
            XCTAssertEqual(HomeIcon.preference(in: relaunched, systemName: "Classic"), icon)
        }
    }

    func testStudioSearchRequiresAllTerms() {
        XCTAssertTrue(StudioQuery(" \n ").isEmpty)
        XCTAssertTrue(StudioQuery("").matches("All settings"))
        XCTAssertTrue(StudioQuery("  TeXt  size ").matches("Interface size and text"))
        XCTAssertTrue(StudioQuery("key replace").matches("Replace recovery key"))
        XCTAssertFalse(StudioQuery("text animals").matches("Interface size and text"))
    }

    func testSettingsSearchFindsNestedDestinations() {
        for text in ["Create Backup", "Import Backup", "Transfer to iPhone", "Send via AirDrop", "Space Details",
                     "Backup Settings", "Status & help",
                     "Connected Folder", "Back Up to Connected Folder", "Automatic Daily Backup", "Backup Status",
                     "Backup Health", "Require Cloud Backup Before Deletion", "Backup Reminders", "Private Backup Reminders",
                     "reminder", "backup HELP", "AirDrop", "How to Import from Files", "Restore after reinstalling"] {
            XCTAssertTrue(StudioQuery(text).matchesBackups, text)
        }
        for text in ["Choose Backup File", "Choose Backup Files", "  FILES backup CHOOSE ", "Add from Backup",
                     "Review Backup", "Review Import", "Check a Backup", "Check Backup"] {
            let query = StudioQuery(text)
            XCTAssertTrue(query.matchesBackups, text)
            XCTAssertFalse(query.matchesCloudCopies, text)
        }
        for text in ["Support & source", "guide recovery",
                     "Privacy", "Third-party notices"] {
            XCTAssertTrue(StudioQuery(text).matchesAbout, text)
        }
        XCTAssertFalse(StudioQuery("recovery guide").matchesBackups)
        for text in ["Code & Recovery", "forgot code", "Forgot Your Calculator Code?", "replace key", "Recovery Help", "Emergency lock",
                     "Emergency access block", "Double Equals", "Show completed math publicly", "public math",
                     "Live Activity", "Lock Screen", "Dynamic Island", "Private storage"] {
            XCTAssertTrue(StudioQuery(text).matchesPrivacy, text)
        }
        for text in ["Never Upload", "Koofr never upload", "MEGA", "Back Up Now", "iCloud Drive & Files",
                     "Allow cellular data", "How Cloud Copies Work", "Upload mode", "Manual selection",
                     "Choose Items to Restore", "Restore Items or Test Recovery", "cloud recovery", "Test Connection",
                     "Allow Backups", "Recheck All Remote Files", "MEGA choose items to restore",
                     "Koofr recheck all remote files", "MEGA backup recheck", "Koofr restore backups"] {
            XCTAssertTrue(StudioQuery(text).matchesCloudCopies, text)
        }
        XCTAssertTrue(StudioQuery("Lock & Return to Calculator").matchesCalculatorLock)
        for direct in ["Hide Preview", "Photo Lock", "Cloud Lock", "Photo Indexing"] {
            XCTAssertFalse(StudioQuery(direct).matchesPrivacy, direct)
        }
        XCTAssertFalse(StudioQuery("Send via AirDrop").matchesCloudCopies)
        XCTAssertFalse(StudioQuery("Send via AirDrop").matchesPrivacy)
        XCTAssertTrue(StudioQuery("File Password").matchesBackups)
        XCTAssertTrue(StudioQuery("Cloud Lock").matchesCloudLock)
        XCTAssertTrue(StudioQuery("Never Upload").matchesCloudLock)
        XCTAssertFalse(StudioQuery("Cloud Lock").matchesCloudCopies)
        XCTAssertFalse(StudioQuery("Photo Lock").matchesCloudLock)
        XCTAssertFalse(StudioQuery("cloud backups").matchesCloudLock)
        XCTAssertTrue(BackupGuide.cloud.matches(StudioQuery("Cloud Lock")))
        XCTAssertTrue(BackupGuide.save.matches(StudioQuery("file password")))
        XCTAssertTrue(StudioQuery("Cloud Backups").matchesCloudCopies)
        XCTAssertTrue(StudioQuery("How Cloud Backups Work").matchesCloudCopies)
        XCTAssertTrue(StudioQuery("Code & Recovery").matchesPrivacy)
        XCTAssertTrue(StudioQuery("Largest Items").matchesStorageOptimizer)
        XCTAssertTrue(StudioQuery("Library Tools").matchesStorageOptimizer)
        XCTAssertTrue(StudioQuery("Find Exact Copies").matchesStorageOptimizer)
        for text in ["Library size", "Originals and resources", "Stored resources"] {
            XCTAssertFalse(StudioQuery(text).matchesAbout)
            XCTAssertFalse(StudioQuery(text).matchesStorageOptimizer)
        }
        for guide in BackupGuide.allCases {
            XCTAssertTrue(guide.matches(StudioQuery("help")))
            XCTAssertTrue(guide.matches(StudioQuery(guide.rawValue)))
            XCTAssertFalse(guide.matches(StudioQuery("backup reminders")))
            XCTAssertFalse(guide.matches(StudioQuery("choose backup files")))
        }
        XCTAssertTrue(BackupGuide.key.matches(StudioQuery("forgot calculator code")))
        XCTAssertTrue(BackupGuide.cloud.matches(StudioQuery("Koofr guide")))
        XCTAssertFalse(BackupGuide.files.matches(StudioQuery("Koofr guide")))
        XCTAssertFalse(StudioQuery("Find Exact Copies").matchesCloudCopies)
        XCTAssertFalse(StudioQuery("Require Cloud Backup Before Deletion").matchesCloudCopies)
        XCTAssertFalse(StudioQuery("Require Cloud Backup Before Deletion").matchesPrivacy)
        XCTAssertFalse(StudioQuery("Restore Items or Test Recovery").matchesBackups)
        XCTAssertFalse(StudioQuery("Choose Items to Restore").matchesBackups)
        XCTAssertFalse(StudioQuery("choose backup files qzx").matchesBackups)
        XCTAssertFalse(StudioQuery("Lock Screen").matchesCalculatorLock)
        XCTAssertFalse(StudioQuery("Privacy & Access").matchesAbout)
        XCTAssertFalse(StudioQuery("Create Backup").matchesCloudCopies)
        XCTAssertFalse(StudioQuery("Never Upload").matchesPrivacy)
        XCTAssertFalse(StudioQuery("backup reminders").matchesCloudCopies)
        XCTAssertFalse(StudioQuery("forgot code qzx").matchesPrivacy)
    }

    func testLibrarySizeCountsOnlyCurrentResourcesOnce() {
        let photo = UUID(), preview = UUID(), motion = UUID(), stale = UUID()
        let report = LibraryStorageReport(encryptedBytes: 9000, searchBytes: 2000,
            resourceBytes: [photo: 3000, preview: 250, motion: 1500, stale: 700])
        XCTAssertEqual(report.librarySize(for: []), 0)
        XCTAssertEqual(report.librarySize(for: [photo, preview, motion, preview]), 4750)
        XCTAssertNil(report.librarySize(for: [photo, UUID()]))
    }
}
