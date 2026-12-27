import XCTest
import SwiftUI
import UIKit
import CalcCore
@testable import Calc84

final class StudioAppearanceTests: XCTestCase {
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
        for text in ["Create Backup", "Import Backup", "Transfer to iPhone", "Space Details",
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
        for text in ["Library size", "Originals and resources", "Stored resources", "Support & source", "guide recovery",
                     "Privacy", "Third-party notices"] {
            XCTAssertTrue(StudioQuery(text).matchesAbout, text)
        }
        XCTAssertFalse(StudioQuery("recovery guide").matchesBackups)
        for text in ["forgot code", "Forgot Your Calculator Code?", "replace key", "photo lock", "hide preview",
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
        XCTAssertTrue(StudioQuery("Find Exact Copies").matchesStorageOptimizer)
        XCTAssertTrue(StudioQuery("Library size").matchesStorageOptimizer)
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
