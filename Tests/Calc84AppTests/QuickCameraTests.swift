#if os(iOS)
import XCTest
import UIKit
import AVFoundation
import CalcCore
@testable import Calc84

/// No camera or microphone request reaches hardware in these tests.
private final class CameraFixture: CameraDevice {
    let session = AVCaptureSession()
    var available = true
    var cameraAccess: AVAuthorizationStatus = .authorized
    var requestReply: CheckedContinuation<Bool, Never>?
    var permissions = [AVMediaType]()
    var configurations = [String]()
    var shots = [CameraSpool.Shot]()
    var stopped = 0
    var closed = 0
    var started: (@MainActor () -> Void)?
    var completed: (@MainActor (CameraInbox.Outcome) -> Void)?

    func authorization(_ media: AVMediaType) -> AVAuthorizationStatus {
        media == .video ? cameraAccess : .denied
    }
    func request(_ media: AVMediaType) async -> Bool {
        permissions.append(media)
        return await withCheckedContinuation { requestReply = $0 }
    }
    func configure(front: Bool, movie: Bool, audio: Bool) async throws {
        configurations.append("\(front)-\(movie)-\(audio)")
    }
    func takePhoto(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                   finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) {
        shots.append(shot)
        completed = finished
    }
    func record(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                started: @escaping @MainActor () -> Void,
                finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) {
        shots.append(shot)
        self.started = started
        completed = finished
    }
    func stopRecording() { stopped += 1 }
    func pausePreview() {}
    func close() { closed += 1 }
}

@MainActor
final class QuickCameraTests: XCTestCase {
    private func wait(_ condition: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Camera did not reach its expected state", line: line)
        throw VaultError.changed
    }

    private func inbox(for id: UUID) -> CameraInbox {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let inbox = CameraInbox(root: root, service: "studio.n3mo.calc84.camera-test." + UUID().uuidString)
        addTeardownBlock {
            try await inbox.discard(libraryID: id)
            if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        }
        return inbox
    }

    func testUnavailableOrDeniedCameraCanCloseWithoutCapture() async throws {
        let requests = CameraShortcut()
        requests.request()
        requests.request()
        XCTAssertTrue(requests.consume())
        XCTAssertFalse(requests.consume())
        for waitForSheet in [false, true] {
            var route = CameraArrival.idle
            route.prepare(dismissing: waitForSheet)
            XCTAssertFalse(route.take(active: false, protectedDataAvailable: true))
            XCTAssertFalse(route.take(active: true, protectedDataAvailable: false))
            if waitForSheet {
                XCTAssertFalse(route.take(active: true, protectedDataAvailable: true))
                route.didDismiss()
            }
            XCTAssertTrue(route.take(active: true, protectedDataAvailable: true))
            route.didDismiss()
            XCTAssertFalse(route.take(active: true, protectedDataAvailable: true))
            route.prepare(dismissing: true)
            route = .idle  // another background or Lock Screen event
            route.didDismiss()
            XCTAssertFalse(route.take(active: true, protectedDataAvailable: true))
        }
        for available in [false, true] {
            let device = CameraFixture()
            device.available = available
            device.cameraAccess = .denied
            let camera = QuickCamera(device: device) { UUID() }
            camera.launch()
            try await wait { camera.phase == (available ? .denied : .unavailable) }
            camera.shutter()
            camera.done()
            camera.close()
            XCTAssertEqual(camera.phase, .closed)
            XCTAssertEqual(device.closed, 1)
            XCTAssertTrue(device.permissions.isEmpty)
            XCTAssertTrue(device.configurations.isEmpty && device.shots.isEmpty)
        }
    }

    func testShutterIsExplicitAndDoubleTapSavesOnceWithMicrophoneDenied() async throws {
        let device = CameraFixture()
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let engine = VaultEngine(root: path)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        await engine.lock()
        let inbox = inbox(for: credential.id)
        let camera = QuickCamera(device: device, inbox: inbox) { credential.id }
        camera.launch()
        try await wait { camera.phase == .ready }
        XCTAssertTrue(device.permissions.isEmpty && device.shots.isEmpty)
        camera.shutter()
        camera.shutter()
        camera.chooseVideo(true)
        try await wait { device.shots.count == 1 }
        XCTAssertEqual(device.configurations, ["false-false-false"])
        let shot = try XCTUnwrap(device.shots.first)
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).jpegData(withCompressionQuality: 0.9) {
            UIColor.systemOrange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let outcome = await inbox.finish(shot, jpeg: jpeg)
        XCTAssertEqual(outcome, .saved)
        device.completed?(outcome)
        XCTAssertEqual(camera.phase, .ready)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shot.source.path))
        do {
            _ = try await inbox.importPending(into: engine, libraryID: credential.id)
            XCTFail("Camera must never be able to unlock a library")
        } catch VaultError.locked {}
        camera.done()
        XCTAssertEqual(camera.phase, .closed)
        _ = try await engine.unlock(credential: credential)
        let accepted = try await inbox.importPending(into: engine, libraryID: credential.id)
        let retry = try await inbox.importPending(into: engine, libraryID: credential.id)
        let bytes = try await engine.contents(id: shot.id)
        XCTAssertEqual(accepted, 1)
        XCTAssertEqual(retry, 0)
        XCTAssertEqual(bytes, jpeg)
        let items = try await engine.currentItems()
        let primary = try XCTUnwrap(items.first(where: { $0.id == shot.id }))
        XCTAssertTrue(primary.isPreviewHidden)
        let thumbnail = try await engine.contents(id: XCTUnwrap(primary.thumbnailID))
        XCTAssertNotNil(UIImage(data: thumbnail))
    }

    func testImmediateEntryWaitsForLateCaptureWithoutReportingFailure() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let engine = VaultEngine(root: path)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        await engine.lock()
        let inbox = inbox(for: credential.id)
        let shot = try await inbox.reserve(libraryID: credential.id, movie: false)
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).jpegData(withCompressionQuality: 0.8) {
            UIColor.white.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        _ = try await engine.unlock(credential: credential)
        let callback = Task {
            try await Task.sleep(for: .milliseconds(100))
            return await inbox.finish(shot, jpeg: jpeg)
        }
        let count = try await inbox.importPending(into: engine, libraryID: credential.id)
        let outcome = try await callback.value
        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(count, 1)
        let repeatCount = try await inbox.importPending(into: engine, libraryID: credential.id)
        XCTAssertEqual(repeatCount, 0)
    }

    func testDoneWhileReservingDoesNotBeginRecording() async throws {
        let id = UUID(), device = CameraFixture()
        let camera = QuickCamera(device: device, inbox: inbox(for: id)) { id }
        camera.launch()
        try await wait { camera.phase == .ready }
        camera.chooseVideo(true)
        try await wait { camera.phase == .ready }
        camera.shutter()
        camera.done()
        try await wait { camera.phase == .closed }
        XCTAssertTrue(device.shots.isEmpty)
        XCTAssertEqual(device.closed, 1)
    }

    func testClosingDuringPermissionCannotStartPreviewOrRecording() async throws {
        let device = CameraFixture()
        device.cameraAccess = .notDetermined
        let camera = QuickCamera(device: device) { UUID() }
        camera.launch()
        try await wait { device.requestReply != nil }
        XCTAssertFalse(camera.deactivate(background: false))
        XCTAssertTrue(camera.deactivate(background: true))
        device.requestReply?.resume(returning: true)
        camera.activate()
        camera.shutter()
        await Task.yield()
        XCTAssertEqual(camera.phase, .closed)
        XCTAssertEqual(device.permissions, [.video])
        XCTAssertTrue(device.configurations.isEmpty && device.shots.isEmpty)
        XCTAssertEqual(device.closed, 1)
    }

    func testSwitchingToVideoDoesNotStartItAndStopKeepsCameraOpen() async throws {
        let id = UUID(), device = CameraFixture()
        let inbox = inbox(for: id)
        let camera = QuickCamera(device: device, inbox: inbox) { id }
        camera.launch()
        try await wait { camera.phase == .ready }
        camera.flip()
        try await wait { camera.phase == .ready }
        camera.chooseVideo(true)
        try await wait { camera.phase == .ready }
        XCTAssertEqual(device.configurations, ["false-false-false", "true-false-false", "true-true-false"])
        XCTAssertTrue(camera.silent)
        XCTAssertTrue(device.shots.isEmpty)
        camera.shutter()
        camera.shutter()
        try await wait { device.started != nil }
        device.started?()
        XCTAssertEqual(camera.phase, .recording)
        camera.shutter()
        camera.shutter()
        XCTAssertEqual(device.stopped, 1)
        XCTAssertEqual(camera.phase, .saving)
        device.completed?(.saved)
        XCTAssertEqual(camera.phase, .ready)
        XCTAssertEqual(device.shots.count, 1)
        XCTAssertTrue(camera.deactivate(background: false))
        XCTAssertEqual(camera.phase, .closed)
        XCTAssertEqual(device.closed, 1)
        device.started?()
        device.completed?(.failed)
        XCTAssertEqual(camera.phase, .closed)
    }
}
#endif
