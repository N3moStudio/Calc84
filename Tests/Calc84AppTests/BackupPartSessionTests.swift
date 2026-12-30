#if DEBUG
import XCTest
import UIKit
import UniformTypeIdentifiers
@testable import CalcCore
@testable import Calc84

@MainActor
final class BackupPartSessionTests: XCTestCase {
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var home: URL { root.appendingPathComponent("App") }
    private var folder: URL { root.appendingPathComponent("Provider") }
    private let password = "a synthetic export password"
    private let sample = Data(repeating: 51, count: 17_001)

    private func library() async throws -> VaultModel {
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let keys = ["lastEncryptedExport", "libraryNeedsBackup", "lastBackupFilename", "lastBackupFolder",
                    "lastBackupDigest", "lastBackupLibraryID", "lastRecoveryTest",
                    "lastRecoveryTestIdentity", RecoveryEvidenceStore.key]
        let defaults = UserDefaults.standard
        let prior = keys.map { defaults.object(forKey: $0) }
        addTeardownBlock { [root] in
            for (key, value) in zip(keys, prior) { UserDefaults.standard.set(value, forKey: key) }
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set(true, forKey: "libraryNeedsBackup")
        defaults.set("previous", forKey: "lastBackupDigest")
        let engine = VaultEngine(root: home.appendingPathComponent("Library"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let vault = VaultModel(engine: engine, backupRuntime: { ForegroundBackupRuntime() })
        vault.items = try await engine.add(data: sample, name: "sample.bin", contentType: "public.data")
        vault.unlocked = true
        return vault
    }

    private func prepare(_ vault: VaultModel, password: String? = nil) async throws -> PreparedBackup {
        let result = await vault.prepareBackupForFiles(password: password)
        return try XCTUnwrap(result)
    }

    private func drain(_ vault: VaultModel, request: PreparedBackup) async throws {
        for _ in 0..<400 where vault.busy { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertFalse(vault.busy || vault.canCancelBackup)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertFalse(fm.fileExists(atPath: request.url.path))
    }

    private func writer(damageAfterWrite: Bool = false) -> BackupPartExport {
        BackupPartExport(testFolder: folder, privateRoot: home) { source, target, digest, progress in
            let bytes = try BackupArchiveSource.single(source).size()
            let set = try BackupPartSet.split(source, into: target, partBytes: (bytes + 2) / 3,
                                              expectedDigest: digest, progress: progress)
            if damageAfterWrite {
                // Simulate a provider changing a part between coordinated write and read.
                var data = try Data(contentsOf: set.urls[1])
                data[data.count - 1] ^= 1
                try data.write(to: set.urls[1], options: .atomic)
            }
            return set
        }
    }

    func testNumberedPasswordSaveReopensAsOneBackupAndRecordsTheLiveLibrary() async throws {
        let vault = try await library()
        let request = try await prepare(vault, password: password)
        let connected = UserDefaults.standard.data(forKey: "backupFolderBookmark")
        let export = writer()
        vault.finishBackupExport(request, outcome: .parts(export))
        XCTAssertTrue(vault.busy && vault.canCancelBackup)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "lastBackupDigest"), "previous")
        try await drain(vault, request: request)
        XCTAssertNil(vault.backupActivity?.error)
        let defaults = UserDefaults.standard
        XCTAssertFalse(defaults.bool(forKey: "libraryNeedsBackup"))
        XCTAssertEqual(defaults.string(forKey: "lastBackupLibraryID"), request.archive.libraryID.uuidString)
        XCTAssertEqual(defaults.string(forKey: "lastBackupDigest"), request.digest.map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(defaults.data(forKey: "backupFolderBookmark"), connected)
        XCTAssertEqual(defaults.string(forKey: "lastBackupFolder"), folder.lastPathComponent)
        XCTAssertFalse(vault.status.contains(password))
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 3)
        let groups = try BackupPartSet.group(files.reversed())
        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.urls.first?.lastPathComponent, defaults.string(forKey: "lastBackupFilename"))
        // Check a Backup accepts one logical backup. Reversed parts should
        // open with a single password and match the digest of the whole file.
        let digest = try XCTUnwrap(defaults.string(forKey: "lastBackupDigest"))
        func step() -> BackupUpdateStep {
            BackupUpdateStep(currentFilesCopy: true, digest: digest,
                             evidence: defaults.data(forKey: RecoveryEvidenceStore.key) ?? Data())
        }
        XCTAssertEqual(step(), .check)
        let input = BackupInputModel()
        defer { input.invalidate() }
        input.choose(.file)
        let picker = try XCTUnwrap(input.request)
        input.pickedCopies(files.reversed().map { BackupSelection($0) }, for: picker, multiple: false)
        input.fileSheetClosed()
        for _ in 0..<400 where input.working { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertNil(input.error)
        XCTAssertEqual(input.selections.count, 1)
        let selection = try XCTUnwrap(input.backup)
        XCTAssertEqual(selection.source.urls.count, 3)
        let verified = await vault.verifyBackup(selection: selection, recovery: password)
        XCTAssertTrue(verified)
        XCTAssertTrue(vault.status.hasPrefix("This file matches your latest Files export."))
        XCTAssertEqual(step(), .checked)
        let evidence = try XCTUnwrap(RecoveryEvidenceStore.load().last)
        XCTAssertTrue(evidence.matchesFiles(digest: digest))
        XCTAssertEqual(evidence.items, 1)
        XCTAssertEqual(defaults.string(forKey: "lastBackupDigest"), digest)
        XCTAssertTrue(files.allSatisfy { fm.fileExists(atPath: $0.path) })
        let restored = VaultRepository(root: home.appendingPathComponent("Restored"))
        try restored.restore(from: selection.source, password: password)
        let item = try XCTUnwrap(restored.items.first)
        XCTAssertEqual(try restored.contents(of: item.id), sample)
        XCTAssertNotEqual(try restored.identifier(), request.archive.libraryID)
    }

    func testProviderChangeBetweenWriteAndReadDoesNotRecordSuccessOrDeleteItsCopies() async throws {
        let vault = try await library()
        let request = try await prepare(vault)
        vault.finishBackupExport(request, outcome: .parts(writer(damageAfterWrite: true)))
        try await drain(vault, request: request)
        XCTAssertNotNil(vault.backupActivity?.error)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "lastBackupDigest"), "previous")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "libraryNeedsBackup"))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).count, 3)
    }

    func testCancelledOrLockedPartSaveRetainsPreviousEvidenceAndRejectsLateCallbacks() async throws {
        let vault = try await library()
        for lock in [false, true] {
            let request = try await prepare(vault)
            vault.finishBackupExport(request, outcome: .parts(writer()))
            if lock { vault.lock(forBackground: true) } else { vault.cancelBackup() }
            XCTAssertTrue(vault.busy)
            try await drain(vault, request: request)
            vault.finishBackupExport(request, outcome: .parts(writer()))
            XCTAssertTrue(try fm.contentsOfDirectory(atPath: folder.path).isEmpty)
            XCTAssertEqual(UserDefaults.standard.string(forKey: "lastBackupDigest"), "previous")
            XCTAssertTrue(UserDefaults.standard.bool(forKey: "libraryNeedsBackup"))
            if lock {
                XCTAssertFalse(vault.unlocked)
                XCTAssertNil(vault.backupActivity)
                XCTAssertTrue(vault.status.isEmpty)
            }
        }
    }

    func testSaveFormatBoundaryChoiceAndDismissalNeverConvertAFolderToAFile() async throws {
        let vault = try await library()
        let request = try await prepare(vault)
        let observer = BackupSaveVisibility.Observer()
        observer.loadViewIfNeeded()
        var appearances: [Bool] = []
        observer.changed = { appearances.append($0) }
        observer.beginAppearanceTransition(true, animated: false)
        XCTAssertTrue(appearances.isEmpty, "Files must wait until Backups finishes appearing")
        observer.endAppearanceTransition()
        XCTAssertEqual(appearances, [true])
        observer.beginAppearanceTransition(false, animated: false)
        XCTAssertEqual(appearances, [true, false])
        observer.endAppearanceTransition()
        observer.beginAppearanceTransition(true, animated: false)
        observer.endAppearanceTransition()
        XCTAssertEqual(appearances, [true, false, true])
        XCTAssertEqual(vault.pendingBackup?.id, request.id)
        let limit = try BackupPartSet.partCount(for: 4_000_000_000)
        let small = BackupSaveSession(request: request, vault: vault, partCount: limit)
        XCTAssertEqual(small.format, .file)
        small.choose(.parts)
        XCTAssertEqual(small.format, .file)
        let count = try BackupPartSet.partCount(for: 25_000_000_000)
        let offer = BackupSaveSession(request: request, vault: vault, partCount: count)
        XCTAssertNil(offer.format)
        XCTAssertEqual(offer.partCount, 13)
        offer.presentationEnded()
        try await drain(vault, request: request)
        XCTAssertEqual(vault.backupActivity?.title, "Save cancelled. No new backup was confirmed.")

        let retry = try await prepare(vault)
        let keep = BackupSaveSession(request: retry, vault: vault, partCount: count)
        keep.choose(.file)
        keep.choose(.parts)
        XCTAssertEqual(keep.format, .file)
        let folderPicker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        small.documentPicker(folderPicker, didPickDocumentsAt: [folder])
        XCTAssertEqual(vault.pendingBackup?.id, retry.id)
        keep.documentPickerWasCancelled(folderPicker)
        try await drain(vault, request: retry)

        let third = try await prepare(vault)
        let owner = BackupSaveSession(request: third, vault: vault, partCount: count)
        owner.choose(.parts)
        owner.choose(.file)
        XCTAssertEqual(owner.format, .parts)
        // This real app-sandbox destination must fail the production folder boundary.
        owner.documentPicker(folderPicker, didPickDocumentsAt: [folder])
        owner.presentationEnded()
        try await drain(vault, request: third)
        XCTAssertNotNil(vault.backupActivity?.error)
        XCTAssertTrue(vault.status.hasPrefix("Couldn’t confirm all backup parts"))
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: folder.path).isEmpty)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "lastBackupDigest"), "previous")
    }
}
#endif
