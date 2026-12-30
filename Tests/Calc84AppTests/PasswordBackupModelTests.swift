import XCTest
import UIKit
import CalcCore
@testable import Calc84

@MainActor
final class PasswordBackupModelTests: XCTestCase {
    private func workingDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func drain(_ vault: VaultModel) async throws {
        for _ in 0..<400 {
            if !vault.busy { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("Backup did not release its operation gate")
    }

    func testCrashAfterCommitInvalidatesOlderFilesReceiptEvenWithFutureTimestamp() async throws {
        let root = try workingDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "Calc84.receipt." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let recovery = VaultCode.generateRecovery()
        let library = root.appendingPathComponent("library")
        let engine = VaultEngine(root: library)
        _ = try await engine.create(password: recovery)
        let first = try await engine.add(data: Data([1]), name: "first", contentType: "public.data")
        let vault = VaultModel(engine: engine)
        let id = try await engine.identifier()
        let copy = try await engine.backupExport(password: "our test file password")
        let digest = try copy.writeWithDigest(to: root.appendingPathComponent("original.c84backup")) { _ in }
        defaults.set(id.uuidString, forKey: "lastBackupLibraryID")
        defaults.set(false, forKey: "libraryNeedsBackup")
        defaults.set(Date.distantFuture.timeIntervalSince1970, forKey: "lastEncryptedExport")
        defaults.set(digest.map { String(format: "%02x", $0) }.joined(), forKey: "lastBackupDigest")
        defaults.set(copy.sourceRevision, forKey: "lastBackupRevision")
        defaults.set(try copy.filesReceipt().encryptedMembers, forKey: "lastBackupMembers")
        let current = await vault.savedCopyIsStale(libraryID: id, items: first, defaults: defaults)
        XCTAssertFalse(current)
        // The engine wrote the new document. No view-model callback ran.
        _ = try await engine.add(data: Data([2]), name: "second", contentType: "public.data")
        await engine.lock()
        let clean = VaultEngine(root: library)
        let restored = try await clean.unlock(password: recovery)
        let reopened = VaultModel(engine: clean)
        let stale = await reopened.savedCopyIsStale(libraryID: id, items: restored, defaults: defaults)
        XCTAssertTrue(stale)
        let covered = await reopened.savedFilesMembers(libraryID: id, defaults: defaults)
        XCTAssertEqual(covered, Set(first.map(\.id)))
        defaults.set(Data([0]), forKey: "lastBackupRevision")
        let damaged = await reopened.savedCopyIsStale(libraryID: id, items: restored, defaults: defaults)
        XCTAssertTrue(damaged)
        defaults.removeObject(forKey: "lastBackupRevision")
        // A timestamp by itself cannot prove a change or a current save.
        // Leave cloud state alone and require a new verified Files snapshot.
        let legacyChanged = await reopened.savedCopyIsStale(libraryID: id, items: restored, defaults: defaults)
        XCTAssertFalse(legacyChanged)
        reopened.cloud.setLibrary(id)
        let legacyHealth = reopened.cloud.backupHealth(for: reopened, preferences: defaults, items: restored)
        XCTAssertFalse(legacyHealth.currentFilesCopy)
        XCTAssertTrue(legacyHealth.protectedIDs.isEmpty)
        XCTAssertEqual(legacyHealth.unprotectedIDs, Set(restored.map(\.id)))
        XCTAssertFalse(defaults.bool(forKey: "libraryNeedsBackup"))
        XCTAssertEqual(defaults.double(forKey: "lastEncryptedExport"), Date.distantFuture.timeIntervalSince1970)
        defaults.set(1.0, forKey: "lastEncryptedExport")
        let legacyStale = await reopened.savedCopyIsStale(libraryID: id, items: restored, defaults: defaults)
        XCTAssertTrue(legacyStale)
        defaults.set(try await clean.backupRevision(), forKey: "lastBackupRevision")
        defaults.set(String(repeating: "z", count: 64), forKey: "lastBackupDigest")
        XCTAssertFalse(reopened.cloud.backupHealth(for: reopened, preferences: defaults, items: restored).currentFilesCopy)
        reopened.cloud.lock()
    }

    func testPasswordFileChecksOnlyWithItsPasswordAndRecordsItsExactDigest() async throws {
        let root = try workingDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults.standard
        let keys = ["lastRecoveryTest", "lastRecoveryTestIdentity", RecoveryEvidenceStore.key, "libraryNeedsBackup"]
        let prior = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, prior) { defaults.set(value, forKey: key) } }

        let recovery = VaultCode.generateRecovery()
        let password = "sample file " + UUID().uuidString
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: recovery)
        let libraryID = try await engine.identifier()
        let bytes = Data("Synthetic document".utf8)
        let vault = VaultModel(engine: engine, backupRuntime: { ForegroundBackupRuntime() })
        vault.items = try await engine.add(data: bytes, name: "document.txt", contentType: "public.plain-text")
        vault.unlocked = true
        let original = try XCTUnwrap(vault.items.first)
        let prepared = await vault.prepareBackupForFiles(password: password)
        let request = try XCTUnwrap(prepared)
        XCTAssertTrue(request.archive.usesFilePassword)
        XCTAssertEqual(request.archive.libraryID, libraryID)
        XCTAssertTrue(vault.busy)
        XCTAssertFalse(request.url.path.contains(password))
        XCTAssertFalse(try XCTUnwrap(vault.backupActivity).title.contains(password))
        let copy = root.appendingPathComponent("copy.calc84backup")
        try BackupCopy.copy(request.url, to: copy, expected: request.digest)
        let digest = try CloudBackup.hash(copy)
        // The external-provider boundary is real. This local test copy must
        // never be accepted as a completed save in Files.
        let lastSave = defaults.string(forKey: "lastBackupDigest")
        // Files can deliver success after the presentation binding clears.
        // Exercise the delegate independently of the sheet's lifetime.
        let owner = BackupSaveSession(request: request, vault: vault)
        let picker = UIDocumentPickerViewController(forExporting: [request.url], asCopy: true)
        picker.delegate = owner
        owner.documentPicker(picker, didPickDocumentsAt: [copy])
        owner.presentationEnded()
        owner.documentPickerWasCancelled(picker)
        try await drain(vault)
        XCTAssertNotNil(vault.backupActivity?.error)
        XCTAssertEqual(defaults.string(forKey: "lastBackupDigest"), lastSave)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.url.path))

        let originalChecks = RecoveryEvidenceStore.load()
        for wrong in ["", recovery, password + "-different"] {
            let accepted = await vault.verifyBackup(url: copy, recovery: wrong)
            XCTAssertFalse(accepted)
            XCTAssertFalse(vault.busy)
            XCTAssertFalse(try XCTUnwrap(vault.message).contains(password))
            XCTAssertEqual(RecoveryEvidenceStore.load(), originalChecks)
        }
        let verified = await vault.verifyBackup(url: copy, recovery: password)
        XCTAssertTrue(verified)
        XCTAssertNil(vault.message)
        let evidence = try XCTUnwrap(RecoveryEvidenceStore.load().last)
        XCTAssertTrue(evidence.matchesFiles(digest: digest))
        XCTAssertEqual(evidence.items, 1)
        XCTAssertEqual(try CloudBackup.hash(copy), digest)
        XCTAssertFalse(vault.status.contains(password))
        XCTAssertTrue(vault.status.hasPrefix("This file matches your latest Files export."))
        // Comparing an authenticated copy to the export is not proof the
        // destination is external. It must not silently record a Files save.
        XCTAssertEqual(defaults.string(forKey: "lastBackupDigest"), lastSave)
        vault.changed()
        let checkedAgain = await vault.verifyBackup(url: copy, recovery: password)
        XCTAssertTrue(checkedAgain)
        XCTAssertFalse(vault.status.contains("matches your latest Files export"))
        XCTAssertEqual(defaults.string(forKey: "lastBackupDigest"), lastSave)
        let current = try await engine.identifier()
        let originalBytes = try await engine.contents(id: original.id)
        XCTAssertEqual(current, libraryID)
        XCTAssertEqual(originalBytes, bytes)
    }

    func testFailedFileExportIsNotCancellationOrSuccessAndReleasesTheOperation() async throws {
        let root = try workingDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let vault = VaultModel(engine: engine, backupRuntime: { ForegroundBackupRuntime() })
        vault.unlocked = true
        let before = UserDefaults.standard.string(forKey: "lastBackupDigest")
        let prepared = await vault.prepareBackupForFiles()
        let request = try XCTUnwrap(prepared)
        let owner = BackupSaveSession(request: request, vault: vault)
        let picker = UIDocumentPickerViewController(forExporting: [request.url], asCopy: true)
        owner.documentPicker(picker, didPickDocumentsAt: [])
        try await drain(vault)
        XCTAssertEqual(vault.backupActivity?.title, "Files couldn’t save the backup.")
        XCTAssertNotNil(vault.backupActivity?.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.url.path))
        XCTAssertNil(vault.pendingBackup)
        let retry = await vault.prepareBackupForFiles()
        let second = try XCTUnwrap(retry)
        owner.documentPickerWasCancelled(picker)
        XCTAssertEqual(vault.pendingBackup?.id, second.id)
        let retryOwner = BackupSaveSession(request: second, vault: vault)
        retryOwner.documentPickerWasCancelled(picker)
        try await drain(vault)
        XCTAssertEqual(vault.backupActivity?.title, "Save cancelled. No new backup was confirmed.")
        XCTAssertNil(vault.backupActivity?.error)
        let third = await vault.prepareBackupForFiles()
        let dismissed = try XCTUnwrap(third)
        let sheet = BackupSaveSession(request: dismissed, vault: vault)
        sheet.presentationEnded()
        sheet.documentPicker(picker, didPickDocumentsAt: [request.url])
        try await drain(vault)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertEqual(vault.backupActivity?.title, "Save not confirmed. If you saved a file, use Check a Backup.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dismissed.url.path))
        XCTAssertEqual(UserDefaults.standard.string(forKey: "lastBackupDigest"), before)
    }

    func testInvalidPasswordNeverFallsBackAndNextDefaultUsesLibraryKey() async throws {
        let root = try workingDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let recovery = VaultCode.generateRecovery()
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: recovery)
        let vault = VaultModel(engine: engine, backupRuntime: { ForegroundBackupRuntime() })
        vault.unlocked = true
        for invalid in ["", "short", recovery, " leading spaces are invalid"] {
            let prepared = await vault.prepareBackupForFiles(password: invalid)
            XCTAssertNil(prepared)
            XCTAssertNil(vault.pendingBackup)
            XCTAssertFalse(vault.busy)
            XCTAssertNotNil(vault.backupActivity?.error)
        }
        let password = "cancelled file " + UUID().uuidString
        let first = await vault.prepareBackupForFiles(password: password)
        let old = try XCTUnwrap(first)
        vault.cancelBackup()
        try await drain(vault)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.url.path))
        let second = await vault.prepareBackupForFiles()
        let ready = try XCTUnwrap(second)
        XCTAssertFalse(ready.archive.usesFilePassword)
        vault.finishBackupExport(old, destination: nil)
        XCTAssertEqual(vault.pendingBackup?.id, ready.id)
        let restored = VaultRepository(root: root.appendingPathComponent("ordinary"))
        XCTAssertThrowsError(try restored.restore(from: ready.url, password: password))
        try restored.restore(from: ready.url, password: recovery)
        XCTAssertEqual(try restored.identifier(), ready.archive.libraryID)
        vault.cancelBackup()
        try await drain(vault)
    }

    func testPasswordFileResumesOnlyAfterReauthenticationOfItsLiveLibrary() async throws {
        let root = try workingDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        let access = DeviceAccess(service: "test.password-backup." + UUID().uuidString)
        let vault = VaultModel(engine: engine, deviceAccess: access, backupRuntime: { ForegroundBackupRuntime() })
        vault.unlocked = true
        let password = "resumed file " + UUID().uuidString
        vault.startBackupForFiles(password: password)
        for _ in 0..<400 where vault.pendingBackup == nil { try await Task.sleep(for: .milliseconds(25)) }
        let old = try XCTUnwrap(vault.pendingBackup)
        try await access.enroll(code: "876543", credential: credential)
        vault.lock(forBackground: true)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertFalse(vault.unlocked)
        let entered = await vault.enter(code: "876543")
        try await access.forget(for: credential.id)
        XCTAssertTrue(entered)
        let fresh = try XCTUnwrap(vault.pendingBackup)
        XCTAssertNotEqual(old.id, fresh.id)
        XCTAssertNotEqual(old.generation, fresh.generation)
        XCTAssertEqual(fresh.digest, old.digest)
        XCTAssertTrue(fresh.archive.usesFilePassword)
        XCTAssertEqual(fresh.archive.libraryID, credential.id)
        vault.finishBackupExport(old, destination: nil)
        XCTAssertEqual(vault.pendingBackup?.id, fresh.id)
        let restored = VaultRepository(root: root.appendingPathComponent("restored"))
        try restored.restore(from: fresh.url, password: password)
        XCTAssertNotEqual(try restored.identifier(), credential.id)
        vault.cancelBackup()
        try await drain(vault)
        vault.lock()
    }
}
