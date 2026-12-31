#if os(iOS)
import XCTest
import AVFoundation
import UIKit
import CalcCore
@testable import Calc84

/// Hold the delegate response past Done without asking for device access.
private final class DelayedPhotoDevice: CameraDevice {
    let session = AVCaptureSession()
    let available = true
    var shot: CameraSpool.Shot?
    var callback: (@MainActor (CameraInbox.Outcome) -> Void)?
    func authorization(_ media: AVMediaType) -> AVAuthorizationStatus { media == .video ? .authorized : .denied }
    func request(_ media: AVMediaType) async -> Bool { XCTFail("Unexpected permission request"); return false }
    func configure(front: Bool, movie: Bool, audio: Bool, zoom: CGFloat) async throws -> CameraZoom? { nil }
    func setZoom(_ value: CGFloat, animated: Bool, applied: @escaping @MainActor (CameraZoom?) -> Void) {}
    func takePhoto(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                   finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) {
        self.shot = shot
        callback = finished
    }
    func record(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                started: @escaping @MainActor () -> Void,
                finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) { XCTFail("Unexpected recording") }
    func stopRecording() {}
    func pausePreview() {}
    func close() {}
}

@MainActor
final class CameraDeliveryTests: XCTestCase {
    private struct Fixture {
        let root: URL
        let service: String
        let id: UUID
        let code: String
        let recovery: String
        let inbox: CameraInbox
        let access: DeviceAccess
        let notices = NotificationCenter()
        var library: URL { root.appendingPathComponent("Library") }

        @MainActor func model() -> VaultModel {
            VaultModel(engine: VaultEngine(root: library), deviceAccess: access,
                       cameraInbox: inbox, privacyNotifications: notices)
        }
    }

    private func fixture() async throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let service = "studio.n3mo.calc84.delivery-test." + UUID().uuidString
        let inbox = CameraInbox(root: root.appendingPathComponent("Inbox"), service: service)
        let access = DeviceAccess(service: service + ".access")
        let engine = VaultEngine(root: root.appendingPathComponent("Library"))
        let recovery = VaultCode.generateRecovery(), code = String(Int.random(in: 10_000_000...99_999_999))
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "libraryNeedsBackup") as? Bool
        addTeardownBlock {
            UserDefaults.standard.set(previous, forKey: "libraryNeedsBackup")
            if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        }
        _ = try await engine.create(password: recovery)
        let credential = try await engine.credential(), id = credential.id
        addTeardownBlock { try await access.forget(for: id) }
        addTeardownBlock { try await inbox.discard(libraryID: id) }
        try await access.enroll(code: code, credential: credential)
        await engine.lock()
        return Fixture(root: root, service: service, id: id, code: code, recovery: recovery, inbox: inbox, access: access)
    }

    private var jpeg: Data {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 16)).jpegData(withCompressionQuality: 0.9) {
            UIColor.systemOrange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 20, height: 16))
        }
    }

    private func wait(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Camera delivery did not settle", line: line)
        throw VaultError.changed
    }

    private func enter(_ vault: VaultModel, _ code: String) async throws {
        let opened = await vault.enter(code: code)
        guard opened, vault.unlocked else { XCTFail("Code entry failed"); throw VaultError.locked }
    }

    private func verify(_ shot: CameraSpool.Shot, _ bytes: Data, in vault: VaultModel) async throws {
        let item = try XCTUnwrap(vault.visibleItem(shot.id))
        XCTAssertTrue(item.isPreviewHidden && item.captured == shot.captured)
        XCTAssertTrue(item.capturedByMe == true)
        XCTAssertFalse(vault.permitsThumbnail(item.id, generation: vault.generation))
        let original = try await vault.engine.contents(id: item.id)
        XCTAssertTrue(original == bytes)
        let thumbnail = try await vault.engine.contents(id: XCTUnwrap(item.thumbnailID))
        XCTAssertNotNil(UIImage(data: thumbnail))
        let policies = try await vault.engine.cloudPreferences()
        for provider in CloudProvider.backupProviders {
            XCTAssertTrue(policies[provider].blocked.contains(item.id))
            XCTAssertTrue(vault.cloudPreferences[provider].blocked.contains(item.id))
            XCTAssertNil(vault.cloud.verifiedCopyDate(item, provider: provider))
        }
        XCTAssertFalse(vault.lastFilesMembers?.contains(item.id) == true)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "libraryNeedsBackup"))
    }

    func testDoneThenRapidUnlockDoesNotWaitForThePhotoDelegate() async throws {
        let f = try await fixture(), device = DelayedPhotoDevice()
        let id = f.id, vault = f.model(), bytes = jpeg
        defer { vault.lock() }
        let camera = QuickCamera(device: device, inbox: f.inbox) { id }
        camera.launch()
        try await wait { camera.phase == .ready }
        camera.shutter()
        try await wait { device.callback != nil }
        let shot = try XCTUnwrap(device.shot)
        camera.done()
        XCTAssertEqual(camera.phase, .closed)
        UserDefaults.standard.set(false, forKey: "libraryNeedsBackup")
        try await enter(vault, f.code)
        try await wait { !vault.busy && vault.cameraSaves.phase == .finishing }
        XCTAssertTrue(vault.items.isEmpty && vault.message == nil && vault.status.isEmpty)
        XCTAssertEqual(vault.cameraSaves.progress.waiting, 1)
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "libraryNeedsBackup"))

        let listener = NotificationCenter.default.addObserver(forName: CameraInbox.didFinish, object: nil, queue: nil) { [inbox = f.inbox] note in
            guard let sender = note.object as? CameraInbox, sender === inbox else { return }
            XCTAssertTrue(note.userInfo == nil)
        }
        defer { NotificationCenter.default.removeObserver(listener) }
        let outcome = await f.inbox.finish(shot, jpeg: bytes)
        device.callback?(outcome)
        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(camera.phase, .closed)
        try await wait { !vault.busy && vault.cameraSaves.phase == .complete }
        try await verify(shot, bytes, in: vault)
        let duplicate = await f.inbox.finish(shot, jpeg: bytes)
        XCTAssertEqual(duplicate, .failed)
        vault.retryCameraSaves()
        XCTAssertEqual(vault.cameraSaves.saved, 1)
        XCTAssertEqual(vault.items.filter(\.visible).count, 1)
        XCTAssertFalse(f.inbox.hasPending(libraryID: id))
    }

    func testInterruptedDraftNeedsCodeEvenAfterRecoveryAndForeground() async throws {
        let f = try await fixture(), bytes = jpeg
        // Simulate process death between writing a protected draft and sealing it.
        let original = CameraInbox(root: f.root.appendingPathComponent("Inbox"),
                                   service: f.service)
        let shot = try await original.reserve(libraryID: f.id, movie: false)
        try bytes.write(to: shot.source, options: [.withoutOverwriting, .completeFileProtection])
        _ = try await original.reserve(libraryID: f.id, movie: false)
        let vault = f.model()
        defer { vault.lock() }
        vault.open(password: f.recovery, code: f.code, creating: false)
        try await wait { !vault.busy && vault.unlocked }
        f.notices.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        vault.retryCameraSaves()
        XCTAssertTrue(vault.cameraSaves.phase == .needsCode && vault.items.isEmpty && !vault.busy)
        XCTAssertTrue(FileManager.default.fileExists(atPath: shot.source.path))
        vault.lock()
        let wrong = await vault.enter(code: f.code + "0")
        XCTAssertFalse(wrong || vault.unlocked)
        XCTAssertTrue(f.inbox.hasPending(libraryID: f.id))
        try await enter(vault, f.code)
        try await wait { !vault.busy && vault.cameraSaves.phase == .complete }
        XCTAssertEqual(vault.cameraSaves.empty, 1)
        XCTAssertEqual(vault.cameraSaves.saved, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shot.source.path))
        try await verify(shot, bytes, in: vault)
        vault.lock()
        XCTAssertTrue(vault.items.isEmpty && vault.cameraSaves.phase == .needsCode)
        XCTAssertEqual(vault.cameraSaves.progress.total + vault.cameraSaves.saved + vault.cameraSaves.empty, 0)
    }

    func testInvalidFirstDraftPreservesLaterProgressAndListenerRetriesOnlyPendingSaves() async throws {
        let f = try await fixture(), bytes = jpeg
        let broken = try await f.inbox.reserve(libraryID: f.id, movie: false)
        let bad = await f.inbox.finish(broken, jpeg: Data([1, 2, 3]))
        XCTAssertEqual(bad, .pending)
        let good = try await f.inbox.reserve(libraryID: f.id, movie: false)
        XCTAssertLessThan(broken.captured, good.captured)
        let first = await f.inbox.finish(good, jpeg: bytes)
        XCTAssertEqual(first, .saved)
        let live = try await f.inbox.reserve(libraryID: f.id, movie: false)
        let vault = f.model()
        defer { vault.lock() }
        try await enter(vault, f.code)
        let monitor = vault.cameraSaves
        try await wait { !vault.busy && monitor.phase == .retry }
        XCTAssertEqual(monitor.progress.total, 3)
        XCTAssertEqual(monitor.progress.failed, 1)
        XCTAssertEqual(monitor.progress.waiting, 1)
        XCTAssertEqual(monitor.progress.checked, 2)
        XCTAssertEqual(monitor.saved, 1)
        XCTAssertNotNil(vault.message)
        XCTAssertEqual(vault.items.filter(\.visible).count, 1)
        try await verify(good, bytes, in: vault)
        vault.retryCameraSaves()
        try await wait { !vault.busy && monitor.phase == .retry }
        XCTAssertEqual(monitor.progress.total, 2)
        XCTAssertEqual(monitor.saved, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: broken.source.path))

        // Stand in for the missing complete draft becoming available on disk.
        try bytes.write(to: broken.source, options: [.atomic, .completeFileProtection])
        let outcome = await f.inbox.finish(live, jpeg: bytes)
        XCTAssertEqual(outcome, .saved)
        try await wait { !vault.busy && monitor.phase == .complete }
        XCTAssertTrue(vault.message == nil)
        XCTAssertEqual(monitor.saved, 3)
        XCTAssertEqual(monitor.progress.failed + monitor.progress.waiting, 0)
        XCTAssertEqual(vault.items.filter(\.visible).count, 3)
        XCTAssertFalse(f.inbox.hasPending(libraryID: f.id))
        try await verify(broken, bytes, in: vault)
        try await verify(live, bytes, in: vault)
    }

    func testLockRevokesCallbackQueuedBehindAnotherOperation() async throws {
        let f = try await fixture(), vault = f.model(), bytes = jpeg
        defer { vault.lock() }
        let shot = try await f.inbox.reserve(libraryID: f.id, movie: false)
        try await enter(vault, f.code)
        try await wait { !vault.busy && vault.cameraSaves.phase == .finishing }
        let token = vault.beginOperation()
        // A different inbox must not queue a retry on this model.
        let other = CameraInbox(root: f.root.appendingPathComponent("Other"), service: f.service + ".other")
        NotificationCenter.default.post(name: CameraInbox.didFinish, object: other)
        await withCheckedContinuation { continuation in RunLoop.main.perform { continuation.resume() } }
        XCTAssertTrue(vault.cameraSaves.phase == .finishing)
        let outcome = await f.inbox.finish(shot, jpeg: bytes)
        XCTAssertEqual(outcome, .saved)
        try await wait { vault.cameraSaves.phase == .checking }
        XCTAssertTrue(vault.busy && vault.items.isEmpty)
        f.notices.post(name: UIApplication.willResignActiveNotification, object: nil)
        vault.endOperation(token)
        f.notices.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        vault.retryCameraSaves()
        XCTAssertFalse(vault.unlocked || vault.busy)
        XCTAssertTrue(vault.cameraSaves.phase == .needsCode && vault.items.isEmpty)
        XCTAssertTrue(f.inbox.hasPending(libraryID: f.id))
        try await enter(vault, f.code)
        try await wait { !vault.busy && vault.cameraSaves.phase == .complete }
        XCTAssertEqual(vault.cameraSaves.saved, 1)
        try await verify(shot, bytes, in: vault)
    }

    func testCancelledDrainAndReplayedAcknowledgementPreserveOneOriginalAndItsEdits() async throws {
        let f = try await fixture(), bytes = jpeg
        let shot = try await f.inbox.reserve(libraryID: f.id, movie: false)
        let outcome = await f.inbox.finish(shot, jpeg: bytes)
        XCTAssertEqual(outcome, .saved)
        let directory = shot.source.deletingLastPathComponent()
        let replay = f.root.appendingPathComponent("Replay")
        try FileManager.default.copyItem(at: directory, to: replay)
        let vault = f.model()
        defer { vault.lock() }
        let engine = vault.engine
        _ = try await engine.unlock(password: f.recovery)
        let cancelled = Task {
            try await f.inbox.importPending(into: engine, libraryID: f.id) { progress in
                if progress.checked == 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { _ = try await cancelled.value; XCTFail("Cancelled delivery committed a shot") }
        catch is CancellationError {}
        let empty = try await engine.currentItems()
        XCTAssertTrue(empty.isEmpty && f.inbox.hasPending(libraryID: f.id))
        await engine.lock()
        try await enter(vault, f.code)
        try await wait { !vault.busy && vault.cameraSaves.phase == .complete }
        try await verify(shot, bytes, in: vault)
        _ = try await engine.setPreviewHidden(ids: [shot.id], enabled: false)
        _ = try await engine.setCloudLock(ids: [shot.id], enabled: false)
        // Recreate a crash between committing the index and retiring the sealed folder.
        try FileManager.default.copyItem(at: replay, to: directory)
        vault.message = "Unrelated operation"
        vault.retryCameraSaves()
        try await wait { !vault.busy && vault.cameraSaves.phase == .complete }
        XCTAssertTrue(vault.message == "Unrelated operation")
        XCTAssertEqual(vault.cameraSaves.progress.reconciled, 1)
        XCTAssertEqual(vault.cameraSaves.saved, 1)
        XCTAssertEqual(vault.items.filter(\.visible).count, 1)
        XCTAssertTrue(vault.visibleItem(shot.id)?.isPreviewHidden == false)
        for provider in CloudProvider.backupProviders {
            XCTAssertFalse(vault.cloudPreferences[provider].blocked.contains(shot.id))
        }
        XCTAssertFalse(f.inbox.hasPending(libraryID: f.id))
    }

    func testDiscardInvalidatesPreparedKeyAndLateCallback() async throws {
        let f = try await fixture()
        let prepared = await f.inbox.prewarm(libraryID: f.id)
        let token = try XCTUnwrap(prepared)
        XCTAssertFalse(f.inbox.hasPending(libraryID: f.id))
        do {
            _ = try await f.inbox.reserve(libraryID: UUID(), movie: false, prepared: token)
            XCTFail("Prepared the wrong destination")
        } catch VaultError.changed {}
        let shot = try await f.inbox.reserve(libraryID: f.id, movie: false, prepared: token)
        try await f.inbox.discard(libraryID: f.id)
        let late = await f.inbox.finish(shot, jpeg: jpeg)
        XCTAssertEqual(late, .failed)
        do {
            _ = try await f.inbox.reserve(libraryID: f.id, movie: false, prepared: token)
            XCTFail("Reused discarded camera state")
        } catch VaultError.changed {}
        XCTAssertFalse(f.inbox.hasPending(libraryID: f.id))
    }
}
#endif
