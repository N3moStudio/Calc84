import XCTest
import UIKit
import CalcCore
@testable import Calc84

@MainActor
private final class ControlledBackupRuntime: ManualBackupRuntime {
    private let granted: Bool
    private var expiration: (@MainActor () -> Void)?
    private(set) var canContinue = false
    private(set) var completions: [Bool] = []
    var onBegin: (() -> Void)?
    var onProgress: ((BackupProgress) -> Void)?
    init(granted: Bool) { self.granted = granted }
    func begin(expiration: @escaping @MainActor () -> Void) {
        self.expiration = expiration; canContinue = granted
        onBegin?(); onBegin = nil
    }
    func report(_ progress: BackupProgress) { onProgress?(progress) }
    func finish(success: Bool) {
        canContinue = false; expiration = nil; onProgress = nil; completions.append(success)
    }
    func expire() { canContinue = false; expiration?() }
}

/// Real iOS coordination, staging, and encryption; only disposable test files.
@MainActor
final class BackupPresentationTests: XCTestCase {
    private var root: URL!
    private let secret = "disposable simulator recovery password"
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func archive() throws -> URL {
        let source = VaultRepository(root: root.appendingPathComponent("source-" + UUID().uuidString))
        try source.create(password: secret)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).pngData { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        _ = try source.add(data: image, name: "sample.png", contentType: "public.png")
        _ = try source.add(data: Data("Original document bytes".utf8), name: "sample.txt", contentType: "public.plain-text")
        let url = root.appendingPathComponent(UUID().uuidString + ".c84backup")
        try source.exportBackup(to: url)
        return url
    }
    private func settle(_ input: BackupInputModel) async throws {
        for _ in 0..<400 {
            if !input.working { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("Backup staging did not finish")
    }
    func testPickerSelectionStagesAndRestoresExactContents() async throws {
        let original = try archive(), bytes = try Data(contentsOf: original)
        let input = BackupInputModel()
        input.choose(.file)
        let request = try XCTUnwrap(input.request)
        input.picked(.success([original]), for: request)
        try await settle(input)
        let selected = try XCTUnwrap(input.backup)
        XCTAssertNotEqual(selected.url, original)
        XCTAssertEqual(try Data(contentsOf: selected.url), bytes)
        let restored = VaultRepository(root: root.appendingPathComponent("restored"))
        XCTAssertThrowsError(try restored.restore(from: selected.url, password: "wrong recovery password"))
        try restored.restore(from: selected.url, password: secret)
        XCTAssertEqual(restored.items.count, 2)
        let text = try XCTUnwrap(restored.items.first { $0.name == "sample.txt" })
        XCTAssertEqual(try restored.contents(of: text.id), Data("Original document bytes".utf8))
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }
    func testInvalidReplacementCannotImportPreviousSelection() async throws {
        let input = BackupInputModel()
        let original = try archive()
        input.prepare(original); try await settle(input)
        let first = try XCTUnwrap(input.backup)
        var field = BackupFileKey(first.id)
        field.text = secret
        XCTAssertNil(field.key(for: BackupSelection(first.url)), "File path reuse must not carry the typed key")
        let queued = QueuedSetupBackup(backup: first, recovery: try XCTUnwrap(field.key(for: first)))
        input.clearSelection()

        // A second selection must not inherit the queued file's key.
        input.prepare(try archive()); try await settle(input)
        let second = try XCTUnwrap(input.backup)
        XCTAssertNotEqual(first.url, second.url)
        XCTAssertTrue(field.key(for: second) == nil)
        field = BackupFileKey(second.id)
        XCTAssertTrue(field.key(for: second) == nil)
        field.text = "different entry"
        input.clearSelection()
        XCTAssertTrue(field.key(for: input.backup) == nil)
        XCTAssertNil(input.backup)
        XCTAssertEqual(try Data(contentsOf: queued.backup.url), try Data(contentsOf: original))
        XCTAssertTrue(queued.recovery == secret)

        input.prepare(original); try await settle(input)
        field = BackupFileKey(input.backup?.id)
        field.text = secret
        let invalid = root.appendingPathComponent("broken.c84backup")
        try Data("not a backup".utf8).write(to: invalid)
        input.prepare(invalid); try await settle(input)
        XCTAssertNil(input.backup)
        XCTAssertTrue(field.key(for: input.backup) == nil)
        XCTAssertNotNil(input.error)
        XCTAssertEqual(try Data(contentsOf: invalid), Data("not a backup".utf8))
    }
    func testPickerCancellationAndStaleCallbackDoNotSelectAnything() throws {
        let input = BackupInputModel()
        input.choose(.file); let old = try XCTUnwrap(input.request)
        input.selectionCancelled()
        XCTAssertNil(input.backup); XCTAssertFalse(input.working)
        input.choose(.file); let current = try XCTUnwrap(input.request)
        input.picked(.success([root.appendingPathComponent("old.c84backup")]), for: old)
        XCTAssertEqual(input.request?.id, current.id)
        input.picked(.success([]), for: current)
        XCTAssertNil(input.backup)
    }
    func testFolderBrowseAndCancelledPreparationAreRetryable() async throws {
        let original = try archive()
        let input = BackupInputModel()
        input.choose(.folder); let request = try XCTUnwrap(input.request)
        input.picked(.success([root]), for: request); try await settle(input)
        XCTAssertTrue(input.entries.contains(original))
        input.prepare(original); input.cancelPreparation(); try await settle(input)
        XCTAssertNil(input.backup)
        input.prepare(original); try await settle(input)
        XCTAssertNotNil(input.backup)
    }
    func testDelegateCompletesOnlyOnceAndIgnoresTeardown() {
        var callbacks = 0
        let coordinator = BackupDocumentPicker.Coordinator({ _ in callbacks += 1 }, failure: nil)
        coordinator.finish(nil); coordinator.finish(root)
        XCTAssertEqual(callbacks, 1)
        let obsolete = BackupDocumentPicker.Coordinator({ _ in callbacks += 1 }, failure: nil)
        obsolete.invalidate(); obsolete.finish(root)
        XCTAssertEqual(callbacks, 1)
    }
    func testDisconnectFolderRetiresOnlyConnectionActivityAndPreservesRecoveryEvidence() async throws {
        let defaults = UserDefaults.standard
        let keys = ["backupFolderBookmark", "backupFolderName", "automaticFolderBackup",
                    "lastRecoveryTest", "lastRecoveryTestIdentity", RecoveryEvidenceStore.key]
        let prior = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, prior) { defaults.set(value, forKey: key) } }
        let vault = VaultModel(engine: VaultEngine(root: root.appendingPathComponent("folder-disconnect")))
        let bookmark = Data("synthetic grant".utf8)
        defaults.set(bookmark, forKey: "backupFolderBookmark")
        defaults.set("Test Folder", forKey: "backupFolderName")
        defaults.set(true, forKey: "automaticFolderBackup")
        XCTAssertFalse(vault.disconnectBackupFolder())
        XCTAssertEqual(defaults.data(forKey: "backupFolderBookmark"), bookmark)

        vault.unlocked = true
        // Reconnection to an app-local URL is refused before a provider write.
        // Its result shares the same activity as a successful connection.
        vault.connectBackupFolder(root.appendingPathComponent("unavailable"))
        XCTAssertTrue(vault.busy)
        XCTAssertFalse(vault.disconnectBackupFolder())
        for _ in 0..<200 where vault.busy { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertFalse(vault.busy)
        let connection = try XCTUnwrap(vault.backupActivity)
        XCTAssertNotNil(connection.error)
        XCTAssertEqual(vault.status, connection.title)
        XCTAssertEqual(defaults.data(forKey: "backupFolderBookmark"), bookmark)
        XCTAssertTrue(defaults.bool(forKey: "automaticFolderBackup"))
        XCTAssertTrue(vault.disconnectBackupFolder())
        XCTAssertNil(vault.backupActivity)
        XCTAssertTrue(vault.status.isEmpty)
        XCTAssertFalse(BackupFolder.configured)
        XCTAssertEqual(BackupFolder.name, "Not connected")
        XCTAssertFalse(defaults.bool(forKey: "automaticFolderBackup"))

        let source = try archive()
        let original = try Data(contentsOf: source)
        let verified = await vault.verifyBackup(url: source, recovery: secret)
        XCTAssertTrue(verified)
        let receipt = try XCTUnwrap(defaults.data(forKey: RecoveryEvidenceStore.key))
        let check = try XCTUnwrap(vault.backupActivity)
        defaults.set(bookmark, forKey: "backupFolderBookmark")
        XCTAssertTrue(vault.disconnectBackupFolder())
        XCTAssertEqual(vault.backupActivity?.id, check.id)
        XCTAssertEqual(vault.status, check.title)
        XCTAssertEqual(defaults.data(forKey: RecoveryEvidenceStore.key), receipt)
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testLockKeepsOperationOwnedUntilDrainThenAllowsNextOwner() {
        let vault = VaultModel(engine: VaultEngine(root: root.appendingPathComponent("gate")))
        let old = vault.beginOperation()
        vault.lock()
        XCTAssertTrue(vault.busy)
        XCTAssertFalse(vault.unlocked)
        vault.endOperation(old)
        XCTAssertFalse(vault.busy)
        let next = vault.beginOperation()
        vault.endOperation(old)
        XCTAssertTrue(vault.busy, "A stale callback cannot release new work")
        vault.endOperation(next)
        XCTAssertFalse(vault.busy)
    }
    func testCommittedChangeAtLockInvalidatesFilesCoverageWithoutRestoringPrivateUI() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("committed-before-lock"))
        _ = try await engine.create(password: secret)
        let libraryID = try await engine.identifier()
        let vault = VaultModel(engine: engine)
        let defaults = UserDefaults.standard
        let keys = ["libraryNeedsBackup", "lastBackupLibraryID", "lastEncryptedExport", "lastBackupDigest", "lastBackupRevision"]
            + CloudProvider.backupProviders.map { "cloudReceipt." + $0.rawValue }
        let prior = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, prior) { defaults.set(value, forKey: key) }
        }
        vault.unlocked = true
        vault.cloud.setLibrary(libraryID)
        defaults.set(libraryID.uuidString, forKey: "lastBackupLibraryID")
        defaults.set(Date().timeIntervalSince1970, forKey: "lastEncryptedExport")
        defaults.set(String(repeating: "a", count: 64), forKey: "lastBackupDigest")
        defaults.set(false, forKey: "libraryNeedsBackup")
        defaults.set(try await engine.backupRevision(), forKey: "lastBackupRevision")
        XCTAssertTrue(vault.cloud.backupHealth(for: vault).currentFilesCopy)

        // Place lock precisely between the engine's completed write and
        // applying its result on the main actor. No time-based race.
        let ticket = vault.generation
        let token = vault.beginOperation()
        let bytes = Data("archived later".utf8)
        let updated = try await engine.add(data: bytes, name: "later.txt", contentType: "public.plain-text")
        let id = try XCTUnwrap(updated.first).id
        vault.lock(forBackground: true)
        XCTAssertFalse(vault.recordCommittedChange(in: ticket))
        vault.endOperation(token)
        XCTAssertTrue(defaults.bool(forKey: "libraryNeedsBackup"))
        XCTAssertFalse(vault.unlocked)
        XCTAssertTrue(vault.items.isEmpty)
        XCTAssertNil(vault.cloud.libraryID)
        await engine.lock()
        vault.items = try await engine.unlock(password: secret)
        vault.cloud.setLibrary(libraryID)
        vault.unlocked = true
        XCTAssertFalse(vault.cloud.backupHealth(for: vault).currentFilesCopy)
        XCTAssertTrue(vault.cloud.backupHealth(for: vault).unprotectedIDs.contains(id))
        let restored = try await engine.contents(id: id)
        XCTAssertEqual(restored, bytes)
        XCTAssertTrue(vault.recordCommittedChange(in: vault.generation))
        vault.lock()
    }

    func testActualBackupInterruptedByLockReleasesBusyAndRetainsLibrary() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("interrupted"))
        _ = try await engine.create(password: secret)
        _ = try await engine.add(data: Data("keep this".utf8), name: "original.txt", contentType: "public.plain-text")
        let vault = VaultModel(engine: engine)
        vault.unlocked = true
        let work = Task { await vault.backup() }
        for _ in 0..<100 {
            if vault.busy { break }
            await Task.yield()
        }
        XCTAssertTrue(vault.busy)
        vault.lock()
        await work.value
        XCTAssertFalse(vault.busy, "Lock must not strand the backup's operation owner")
        XCTAssertNil(vault.backupActivity, "A backup suspended at its first await must not republish activity after lock")
        // Drain the queued lock before independently checking stored bytes.
        await engine.lock()
        let restored = try await engine.unlock(password: secret)
        XCTAssertEqual(restored.count, 1)
        let bytes = try await engine.contents(id: XCTUnwrap(restored.first).id)
        XCTAssertEqual(bytes, Data("keep this".utf8))
    }
    func testExportCompletionCleansOnlyItsOwnedFolderOnce() throws {
        let owned = root.appendingPathComponent("export"), other = root.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: owned, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        var completions = 0
        let coordinator = ActivitySheet.Coordinator(folder: owned) { _ in completions += 1 }
        coordinator.finish(false); coordinator.finish(true)
        XCTAssertEqual(completions, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: owned.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    func testModelOwnedPreparationRetainsExportUntilPickerCancellation() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("pending"))
        _ = try await engine.create(password: secret)
        _ = try await engine.add(data: Data("retained".utf8), name: "keep.txt", contentType: "public.plain-text")
        let vault = VaultModel(engine: engine)
        vault.unlocked = true
        vault.startBackupForFiles()
        for _ in 0..<400 {
            if vault.pendingBackup != nil { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let request = try XCTUnwrap(vault.pendingBackup)
        XCTAssertTrue(vault.busy, "Prepared snapshots retain operation ownership until the picker returns")
        XCTAssertTrue(FileManager.default.fileExists(atPath: request.url.path))
        XCTAssertFalse(try XCTUnwrap(vault.backupActivity).running)
        vault.finishBackupExport(request, destination: nil)
        for _ in 0..<100 {
            if !vault.busy { break }
            await Task.yield()
        }
        XCTAssertFalse(vault.busy)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertFalse(FileManager.default.fileExists(atPath: request.url.path))
        let contents = try await engine.unlock(password: secret)
        XCTAssertEqual(contents.count, 1)
    }

    func testPreparedBackupCancellationDrainsAndRejectsTheOldSaveCallbackAfterRetry() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("cancel-ready"))
        _ = try await engine.create(password: secret)
        _ = try await engine.add(data: Data("keep the original".utf8), name: "keep.txt", contentType: "public.plain-text")
        let vault = VaultModel(engine: engine)
        vault.unlocked = true
        let firstResult = await vault.prepareBackupForFiles()
        let first = try XCTUnwrap(firstResult)
        XCTAssertTrue(vault.canCancelBackup, "A ready archive must remain cancellable while another settings page is visible")
        vault.cancelBackup()
        XCTAssertNil(vault.pendingBackup)
        XCTAssertTrue(vault.busy, "Cancellation retains ownership until staged-file cleanup finishes")
        for _ in 0..<400 {
            if !vault.busy { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertFalse(vault.busy)
        XCTAssertFalse(vault.canCancelBackup)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertNil(vault.backupActivity?.error)

        let nextResult = await vault.prepareBackupForFiles()
        let next = try XCTUnwrap(nextResult)
        vault.finishBackupExport(first, destination: root.appendingPathComponent("obsolete-provider-result.calc84backup"))
        XCTAssertEqual(vault.pendingBackup?.id, next.id)
        XCTAssertTrue(vault.busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: next.url.path))
        vault.cancelBackup()
        vault.cancelBackup()
        for _ in 0..<400 {
            if !vault.busy { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertFalse(vault.busy)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertFalse(FileManager.default.fileExists(atPath: next.url.path))
        let items = try await engine.unlock(password: secret)
        let original = try XCTUnwrap(items.first)
        let contents = try await engine.contents(id: original.id)
        XCTAssertEqual(contents, Data("keep the original".utf8))
    }

    func testCancelledBackupCheckDrainsAndCanBeRetriedWithoutFailureAlert() async throws {
        let source = try archive()
        let vault = VaultModel(engine: VaultEngine(root: root.appendingPathComponent("check-cancellation")))
        vault.unlocked = true
        let work = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await vault.verifyBackup(url: source, recovery: secret)
        }
        let cancelled = await work.value
        XCTAssertFalse(cancelled)
        XCTAssertFalse(vault.busy)
        XCTAssertNil(vault.message)
        XCTAssertFalse(vault.backupActivity?.running ?? true)
        let retried = await vault.verifyBackup(url: source, recovery: secret)
        XCTAssertTrue(retried)
        XCTAssertFalse(vault.busy)
    }

    func testInactiveSceneImmediatelyRevokesAccessWithoutBackgrounding() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("inactive"))
        _ = try await engine.create(password: secret)
        let access = DeviceAccess(service: "test.inactive." + UUID().uuidString)
        let credential = try await engine.credential()
        try await access.enroll(code: "876543", credential: credential)
        let center = NotificationCenter()
        let vault = VaultModel(engine: engine, deviceAccess: access, privacyNotifications: center)
        vault.items = try await engine.add(data: Data("retained".utf8), name: "keep.txt", contentType: "public.plain-text")
        vault.unlocked = true
        for event in [UIScene.willDeactivateNotification, UIApplication.willResignActiveNotification,
                      UIApplication.protectedDataWillBecomeUnavailableNotification, UIScene.didEnterBackgroundNotification, UIApplication.didEnterBackgroundNotification] {
            let generation = vault.generation
            vault.rememberReveal(generation: generation)
            XCTAssertTrue(vault.revealForSession)
            center.post(name: event, object: nil)
            XCTAssertFalse(vault.unlocked)
            XCTAssertTrue(vault.items.isEmpty)
            XCTAssertNotEqual(generation, vault.generation)
            let locked = vault.generation
            vault.rememberReveal(generation: generation)
            XCTAssertFalse(vault.revealForSession)
            center.post(name: UIApplication.willResignActiveNotification, object: nil)
            XCTAssertEqual(locked, vault.generation)
            let premature = await vault.enter(code: "876543")
            XCTAssertFalse(premature)
            center.post(name: UIScene.didActivateNotification, object: nil)
            XCTAssertFalse(vault.unlocked)
            XCTAssertTrue(vault.items.isEmpty)
            let authenticated = await vault.enter(code: "876543")
            XCTAssertTrue(authenticated)
            XCTAssertEqual(vault.items.map(\.name), ["keep.txt"])
        }
        vault.lock()
        try await access.forget(for: credential.id)
    }

    func testReadyArchiveSurvivesBackgroundAndRequiresFreshAuthentication() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("reauth"))
        _ = try await engine.create(password: secret)
        let access = DeviceAccess(service: "test.backup." + UUID().uuidString)
        let credential = try await engine.credential()
        try await access.enroll(code: "876543", credential: credential)
        let vault = VaultModel(engine: engine, deviceAccess: access, backupRuntime: { ForegroundBackupRuntime() })
        vault.unlocked = true
        let oldResult = await vault.prepareBackupForFiles()
        let old = try XCTUnwrap(oldResult)
        vault.lock(forBackground: true)
        XCTAssertFalse(vault.unlocked); XCTAssertFalse(vault.busy); XCTAssertNil(vault.pendingBackup)
        // The camera widget can be tapped after the device has already locked.
        vault.returnForPublicShortcut()
        XCTAssertFalse(vault.unlocked)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.url.path))
        let wrong = await vault.enter(code: "111111")
        XCTAssertFalse(wrong); XCTAssertNil(vault.pendingBackup)
        let correct = await vault.enter(code: "876543")
        XCTAssertTrue(correct)
        let fresh = try XCTUnwrap(vault.pendingBackup)
        XCTAssertNotEqual(old.id, fresh.id); XCTAssertNotEqual(old.generation, fresh.generation)
        XCTAssertEqual(old.url, fresh.url)
        vault.finishBackupExport(old, destination: nil)
        XCTAssertEqual(vault.pendingBackup?.id, fresh.id)
        vault.returnForPublicShortcut()
        XCTAssertFalse(vault.unlocked)
        XCTAssertNil(vault.pendingBackup)
        let again = await vault.enter(code: "876543")
        XCTAssertTrue(again)
        XCTAssertEqual(vault.pendingBackup?.url, old.url)
        XCTAssertNotEqual(vault.pendingBackup?.id, fresh.id)
        vault.cancelBackup()
        try await waitForIdle(vault)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fresh.url.path))
        try await access.forget(for: credential.id)
    }

    func testGrantedRuntimeContinuesAcrossBackgroundWhileMainEngineLocks() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("continued"))
        _ = try await engine.create(password: secret)
        let bytes = Data(repeating: 31, count: 16 * 1024 * 1024)
        let items = try await engine.add(data: bytes, name: "original.bin", contentType: "public.data")
        let runtime = ControlledBackupRuntime(granted: true)
        let access = DeviceAccess(service: "test.backup." + UUID().uuidString)
        let credential = try await engine.credential()
        try await access.enroll(code: "876543", credential: credential)
        let vault = VaultModel(engine: engine, deviceAccess: access, backupRuntime: { runtime })
        vault.unlocked = true; vault.items = items
        var locked = false
        runtime.onProgress = { value in
            guard !locked, value.stage == .copyingSnapshot else { return }
            locked = true
            vault.lock(forBackground: true)
            XCTAssertFalse(vault.unlocked); XCTAssertTrue(vault.items.isEmpty)
            XCTAssertTrue(vault.busy, "A running worker keeps its mutation gate")
        }
        let result = await vault.prepareBackupForFiles()
        XCTAssertNil(result); XCTAssertTrue(locked); XCTAssertFalse(vault.busy)
        XCTAssertNil(vault.pendingBackup); XCTAssertFalse(vault.unlocked)
        XCTAssertEqual(runtime.completions, [true])
        do { _ = try await engine.contents(id: XCTUnwrap(items.first).id); XCTFail("Engine was reopened") }
        catch { XCTAssertEqual(error as? VaultError, .locked) }
        let entered = await vault.enter(code: "876543")
        XCTAssertTrue(entered)
        let ready = try XCTUnwrap(vault.pendingBackup)
        let restored = VaultRepository(root: root.appendingPathComponent("continued-restored"))
        try restored.restore(from: ready.url, password: secret)
        XCTAssertEqual(try restored.contents(of: XCTUnwrap(items.first).id), bytes)
        vault.cancelBackup(); try await waitForIdle(vault)
        try await access.forget(for: credential.id)
    }

    func testRejectedRuntimeCancelsOnBackgroundAndNeverOffersArchive() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("rejected"))
        _ = try await engine.create(password: secret)
        let runtime = ControlledBackupRuntime(granted: false)
        let vault = VaultModel(engine: engine, backupRuntime: { runtime })
        vault.unlocked = true
        runtime.onBegin = {
            vault.lock(forBackground: true)
            XCTAssertTrue(vault.busy)
        }
        let result = await vault.prepareBackupForFiles()
        XCTAssertNil(result); XCTAssertNil(vault.pendingBackup); XCTAssertFalse(vault.busy)
        XCTAssertEqual(runtime.completions, [false])
        let original = try await engine.unlock(password: secret)
        XCTAssertTrue(original.isEmpty)
    }

    func testExpirationAndExplicitLockDrainGrantedWorkersWithoutFalseSuccess() async throws {
        for expiration in [true, false] {
            let engine = VaultEngine(root: root.appendingPathComponent("cancel-" + String(expiration)))
            _ = try await engine.create(password: secret)
            let items = try await engine.add(data: Data(repeating: 77, count: 16 * 1024 * 1024),
                                            name: "keep.bin", contentType: "public.data")
            let runtime = ControlledBackupRuntime(granted: true)
            let vault = VaultModel(engine: engine, backupRuntime: { runtime })
            vault.unlocked = true; vault.items = items
            var interrupted = false
            runtime.onProgress = { value in
                guard !interrupted, value.stage == .copyingSnapshot else { return }
                interrupted = true
                if expiration { runtime.expire() }
                else { vault.lock() }
                XCTAssertTrue(vault.busy, "Cancellation cannot release the gate before the writer drains")
            }
            let result = await vault.prepareBackupForFiles()
            XCTAssertTrue(interrupted); XCTAssertNil(result)
            XCTAssertFalse(vault.busy); XCTAssertNil(vault.pendingBackup)
            XCTAssertEqual(runtime.completions, [false])
            _ = try await engine.unlock(password: secret)
            let original = try await engine.contents(id: XCTUnwrap(items.first).id)
            XCTAssertEqual(original, Data(repeating: 77, count: 16 * 1024 * 1024))
        }
    }

    func testFailedProviderReadbackPreservesCopyAndDoesNotRecordSuccess() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("readback"))
        _ = try await engine.create(password: secret)
        let vault = VaultModel(engine: engine, backupRuntime: { ForegroundBackupRuntime() })
        vault.unlocked = true
        let result = await vault.prepareBackupForFiles()
        let ready = try XCTUnwrap(result)
        let destination = root.appendingPathComponent("provider-copy.calc84backup")
        let bytes = try Data(contentsOf: ready.url)
        try bytes.write(to: destination)
        let priorReceipt = UserDefaults.standard.object(forKey: "lastEncryptedExport") as? Double
        // An in-app path is deliberately rejected by the real provider boundary.
        vault.finishBackupExport(ready, destination: destination)
        try await waitForIdle(vault)
        XCTAssertNotNil(vault.backupActivity?.error)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "lastEncryptedExport") as? Double, priorReceipt)
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ready.url.path))
    }

    func testBuiltApplicationDeclaresBackgroundTaskWithoutIncomingShareRoutes() {
        let identifiers = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        XCTAssertTrue(identifiers?.contains((Bundle.main.bundleIdentifier ?? "") + ".file-export.*") == true)
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes"))
        let types = Bundle.main.object(forInfoDictionaryKey: "UTExportedTypeDeclarations") as? [[String: Any]]
        XCTAssertTrue(types?.contains { $0["UTTypeIdentifier"] as? String == "studio.n3mo.calc84.backup" } == true)
    }

    func testRetainedArchiveCannotBeOfferedToAReplacementLibrary() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("replacement"))
        _ = try await engine.create(password: secret)
        let oldID = try await engine.identifier()
        let access = DeviceAccess(service: "test.backup." + UUID().uuidString)
        let vault = VaultModel(engine: engine, deviceAccess: access, backupRuntime: { ForegroundBackupRuntime() })
        vault.unlocked = true
        let result = await vault.prepareBackupForFiles()
        let old = try XCTUnwrap(result)
        vault.lock(forBackground: true)
        await engine.lock()
        // Simulate a different authenticated library through real core operations.
        // Production erase additionally discards retained archives before replacing it.
        try await engine.erase(expectedID: oldID)
        _ = try await engine.create(password: secret)
        let credential = try await engine.credential()
        try await access.enroll(code: "876543", credential: credential)
        let entered = await vault.enter(code: "876543")
        XCTAssertTrue(entered); XCTAssertNil(vault.pendingBackup); XCTAssertFalse(vault.busy)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.url.path))
        try await access.forget(for: credential.id)
    }

    private func waitForIdle(_ vault: VaultModel) async throws {
        for _ in 0..<400 {
            if !vault.busy { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("Backup operation did not drain")
    }

    func testCancelledPreparationDrainsBeforeRetryAndNeverOffersArchive() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("cancel-preparation"))
        _ = try await engine.create(password: secret)
        let vault = VaultModel(engine: engine)
        vault.unlocked = true
        let work = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await vault.prepareBackupForFiles()
        }
        let request = await work.value
        XCTAssertNil(request)
        XCTAssertNil(vault.pendingBackup)
        XCTAssertFalse(vault.busy)
        let prepared = await vault.prepareBackupForFiles()
        let retried = try XCTUnwrap(prepared)
        vault.finishBackupExport(retried, destination: nil)
        for _ in 0..<100 { if !vault.busy { break }; await Task.yield() }
        XCTAssertFalse(vault.busy)
    }
}
