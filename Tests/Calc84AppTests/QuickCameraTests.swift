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
    var microphoneAccess: AVAuthorizationStatus = .denied
    var requestReply: CheckedContinuation<Bool, Never>?
    var permissions = [AVMediaType]()
    var configurations = [String]()
    var zoomRequests: [(value: CGFloat, animated: Bool)] = []
    var zoomReplies: [@MainActor (CameraZoom?) -> Void] = []
    var shots = [CameraSpool.Shot]()
    var stopped = 0
    var closed = 0
    var started: (@MainActor () -> Void)?
    var completed: (@MainActor (CameraInbox.Outcome) -> Void)?

    func authorization(_ media: AVMediaType) -> AVAuthorizationStatus {
        media == .video ? cameraAccess : microphoneAccess
    }
    func request(_ media: AVMediaType) async -> Bool {
        permissions.append(media)
        return await withCheckedContinuation { requestReply = $0 }
    }
    func answer(_ granted: Bool) {
        let access: AVAuthorizationStatus = granted ? .authorized : .denied
        if permissions.last == .video { cameraAccess = access }
        else { microphoneAccess = access }
        let reply = requestReply
        requestReply = nil
        reply?.resume(returning: granted)
    }
    func configure(front: Bool, movie: Bool, audio: Bool, zoom: CGFloat) async throws -> CameraZoom? {
        configurations.append("\(front)-\(movie)-\(audio)")
        if front { return CameraZoom(minimum: 1, maximum: 1, value: zoom) }
        return CameraZoom(minimum: 1, maximum: movie ? 6 : 20, multiplier: 0.5,
                          switches: [2, 6], native: [4], value: zoom)
    }
    func setZoom(_ value: CGFloat, animated: Bool, applied: @escaping @MainActor (CameraZoom?) -> Void) {
        zoomRequests.append((value, animated))
        zoomReplies.append(applied)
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

    func testZoomUsesNativeStopsAndNormalizesWideOnOlderPhones() throws {
        let modern = try XCTUnwrap(CameraZoom(minimum: 1, maximum: 96, recommended: 1...50,
                                              multiplier: 0.5, switches: [2, 8], native: [4, 8, 16]))
        XCTAssertEqual(modern.range, 0.5...25)
        XCTAssertEqual(modern.stops, [0.5, 1, 2, 4, 8])
        XCTAssertEqual(modern.value, 1)
        XCTAssertEqual(modern.deviceFactor, 2)
        XCTAssertEqual(modern.setting(8).deviceFactor, 16)
        XCTAssertEqual(modern.setting(300).deviceFactor, 50)
        let older = try XCTUnwrap(CameraZoom(minimum: 1, maximum: 12, wideIndex: 1, switches: [2, 6]))
        XCTAssertEqual(older.stops, [0.5, 1, 3])
        XCTAssertEqual(older.deviceFactor, 2)
        let tele = try XCTUnwrap(CameraZoom(minimum: 1, maximum: 8, wideIndex: 0, switches: [2.5]))
        XCTAssertEqual(tele.deviceFactor, 1)
        XCTAssertEqual(tele.stops, [1, 2.5])
        let limited = try XCTUnwrap(CameraZoom(minimum: 2, maximum: 7, recommended: 1...12,
                                              multiplier: 0.5, switches: [2, 8], native: [4, 16]))
        XCTAssertEqual(limited.range, 1...3.5)
        XCTAssertEqual(limited.stops, [1, 2])
        XCTAssertNil(CameraZoom(minimum: 1, maximum: .nan))
        XCTAssertNil(CameraZoom(minimum: 2, maximum: 1))
    }

    func testZoomPinchAndDialReverseImmediatelyAtBothLimits() throws {
        let zoom = try XCTUnwrap(CameraZoom(minimum: 1, maximum: 16, multiplier: 0.5, switches: [2, 8]))
        let step = CameraZoom.pointsPerDoubling
        XCTAssertEqual(zoom.pinching(by: 1.25).value, 1.25)
        XCTAssertEqual(zoom.scrolling(by: -step).value, 2, accuracy: 0.0001)
        XCTAssertEqual(zoom.scrolling(by: -step / 2).scrolling(by: -step / 2).value, 2, accuracy: 0.0001)
        let low = zoom.scrolling(by: 500)
        XCTAssertEqual(low.deviceFactor, 1)
        XCTAssertGreaterThan(low.scrolling(by: -1).value, low.value)
        let high = zoom.pinching(by: 100)
        XCTAssertEqual(high.deviceFactor, 16)
        XCTAssertLessThan(high.pinching(by: 0.99).value, high.value)
        XCTAssertEqual(zoom.pinching(by: 0), zoom)
        XCTAssertEqual(zoom.setting(.nan), zoom)
        XCTAssertEqual(zoom.scrolling(by: .infinity), zoom)
    }

    func testZoomPreservesModesRejectsStaleRepliesAndNeverStartsCapture() async throws {
        let id = UUID(), device = CameraFixture()
        let camera = QuickCamera(device: device, inbox: inbox(for: id)) { id }
        camera.setZoom(2)
        XCTAssertTrue(device.zoomRequests.isEmpty)
        camera.launch()
        try await wait { camera.phase == .ready }
        camera.setZoom(2, animated: true)
        camera.setZoom(2.5)
        camera.setZoom(.nan)
        XCTAssertEqual(device.zoomRequests.map(\.value), [2, 2.5])
        XCTAssertEqual(device.zoomRequests.map(\.animated), [true, false])
        device.zoomReplies.first?(nil)
        XCTAssertEqual(camera.zoom.state?.value, 2.5)
        camera.chooseVideo(true)
        try await wait { camera.phase == .ready }
        XCTAssertEqual(camera.zoom.state?.value, 2.5)
        camera.setZoom(100)
        XCTAssertEqual(device.zoomRequests.last?.value, 3)
        camera.flip()
        try await wait { camera.phase == .ready }
        device.zoomReplies.last?(nil)
        XCTAssertEqual(camera.zoom.state?.value, 1)
        camera.setZoom(2)
        XCTAssertEqual(device.zoomRequests.count, 3)
        camera.close()
        camera.setZoom(4)
        XCTAssertEqual(device.zoomRequests.count, 3)
        XCTAssertTrue(device.permissions.isEmpty && device.shots.isEmpty)
    }

    func testZoomDuringRecordingKeepsOneExplicitRecording() async throws {
        let id = UUID(), device = CameraFixture()
        let camera = QuickCamera(device: device, inbox: inbox(for: id)) { id }
        camera.launch()
        try await wait { camera.phase == .ready }
        camera.chooseVideo(true)
        try await wait { camera.phase == .ready }
        camera.shutter()
        try await wait { device.started != nil }
        device.started?()
        camera.setZoom(0.5, animated: true)
        camera.setZoom(1.8)
        XCTAssertEqual(device.zoomRequests.map(\.value), [0.5, 1.8])
        XCTAssertEqual(camera.phase, .recording)
        XCTAssertEqual(device.shots.count, 1)
        XCTAssertEqual(device.stopped, 0)
        camera.shutter()
        camera.setZoom(2)
        XCTAssertEqual(device.zoomRequests.count, 2)
        XCTAssertEqual(device.stopped, 1)
        device.completed?(.saved)
        camera.close()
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
        let device = CameraFixture()
        let camera = QuickCamera(device: device, inbox: inbox) { credential.id }
        camera.launch()
        try await wait { camera.phase == .ready }
        camera.shutter()
        try await wait { device.shots.count == 1 }
        let shot = try XCTUnwrap(device.shots.first)
        camera.done()
        XCTAssertEqual(camera.phase, .closed)
        XCTAssertEqual(device.closed, 1)
        XCTAssertEqual(device.stopped, 0)
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).jpegData(withCompressionQuality: 0.8) {
            UIColor.white.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        _ = try await engine.unlock(credential: credential)
        let callback = Task {
            try await Task.sleep(for: .milliseconds(100))
            let outcome = await inbox.finish(shot, jpeg: jpeg)
            device.completed?(outcome)
            return outcome
        }
        let count = try await inbox.importPending(into: engine, libraryID: credential.id)
        let outcome = try await callback.value
        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(camera.phase, .closed)
        XCTAssertFalse(camera.saved)
        XCTAssertNil(camera.notice)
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
        XCTAssertEqual(camera.phase, .closed)
        await Task.yield()
        XCTAssertTrue(device.shots.isEmpty)
        XCTAssertEqual(device.stopped, 0)
        XCTAssertEqual(device.closed, 1)
    }

    func testPermissionSequenceWaitsForForegroundAndAddsAudioOnlyInVideo() async throws {
        let id = UUID(), device = CameraFixture()
        device.cameraAccess = .notDetermined
        device.microphoneAccess = .notDetermined
        let camera = QuickCamera(device: device, inbox: inbox(for: id)) { id }
        camera.launch()
        try await wait { device.requestReply != nil }
        XCTAssertEqual(device.permissions, [.video])
        XCTAssertFalse(camera.deactivate(background: false))
        device.answer(true)
        await Task.yield()
        XCTAssertEqual(device.permissions, [.video])
        camera.activate()
        try await wait { device.requestReply != nil }
        XCTAssertEqual(device.permissions, [.video, .audio])
        XCTAssertFalse(camera.deactivate(background: false))
        device.answer(true)
        await Task.yield()
        XCTAssertTrue(device.configurations.isEmpty)
        camera.activate()
        try await wait { camera.phase == .ready }
        XCTAssertTrue(camera.hasPreview)
        camera.chooseVideo(true)
        try await wait { camera.phase == .ready }
        XCTAssertFalse(camera.silent)
        camera.chooseVideo(false)
        try await wait { camera.phase == .ready }
        XCTAssertEqual(device.configurations, ["false-false-false", "false-true-true", "false-false-false"])
        XCTAssertEqual(device.permissions, [.video, .audio])
        XCTAssertTrue(device.shots.isEmpty)
        camera.done()
    }

    func testClosingDuringMicrophonePromptNeverAttachesPreview() async throws {
        let id = UUID(), device = CameraFixture()
        device.microphoneAccess = .notDetermined
        let camera = QuickCamera(device: device, inbox: inbox(for: id)) { id }
        camera.launch()
        try await wait { device.requestReply != nil }
        XCTAssertEqual(device.permissions, [.audio])
        XCTAssertFalse(camera.deactivate(background: false))
        XCTAssertTrue(camera.deactivate(background: true))
        device.answer(true)
        camera.activate()
        await Task.yield()
        XCTAssertEqual(camera.phase, .closed)
        XCTAssertFalse(camera.hasPreview)
        XCTAssertTrue(device.shots.isEmpty && device.configurations.isEmpty)
    }

    func testDoneAndBackgroundStopSubmittedVideoOnceEvenBeforeFirstFrame() async throws {
        for firstFrame in [false, true] {
            let id = UUID(), device = CameraFixture()
            let inbox = inbox(for: id)
            let camera = QuickCamera(device: device, inbox: inbox) { id }
            camera.launch()
            try await wait { camera.phase == .ready }
            camera.chooseVideo(true)
            try await wait { camera.phase == .ready }
            camera.shutter()
            try await wait { device.started != nil }
            if firstFrame {
                device.started?()
                XCTAssertEqual(camera.phase, .recording)
                XCTAssertTrue(camera.deactivate(background: true))
            } else {
                XCTAssertEqual(camera.phase, .starting)
                camera.done()
            }
            XCTAssertEqual(camera.phase, .closed)
            camera.done()
            camera.activate()
            device.started?()
            camera.shutter()
            let shot = try XCTUnwrap(device.shots.first)
            let outcome = await inbox.finish(shot)
            device.completed?(outcome)
            XCTAssertEqual(device.shots.count, 1)
            XCTAssertEqual(device.stopped, 1)
            XCTAssertEqual(device.closed, 1)
            XCTAssertEqual(camera.phase, .closed)
            XCTAssertNil(camera.notice)
        }
    }

    func testOldRecordingCallbacksCannotFinishANewerCaptureOrRestartPreview() async throws {
        let id = UUID(), device = CameraFixture()
        let camera = QuickCamera(device: device, inbox: inbox(for: id)) { id }
        camera.launch()
        try await wait { camera.phase == .ready }
        camera.chooseVideo(true)
        try await wait { camera.phase == .ready }
        camera.shutter()
        try await wait { device.started != nil }
        let firstStart = try XCTUnwrap(device.started)
        let firstFinish = try XCTUnwrap(device.completed)
        firstStart()
        camera.shutter()
        firstFinish(.saved)
        camera.shutter()
        try await wait { device.shots.count == 2 }
        firstStart()
        firstFinish(.failed)
        XCTAssertEqual(camera.phase, .starting)
        XCTAssertNil(camera.notice)
        device.started?()
        camera.shutter()
        XCTAssertEqual(camera.phase, .saving)
        camera.done()
        XCTAssertEqual(camera.phase, .closed)
        XCTAssertEqual(device.stopped, 2)
        device.completed?(.shortened)
        XCTAssertNil(camera.notice)
    }

    func testClosingDuringPermissionCannotStartPreviewOrRecording() async throws {
        let device = CameraFixture()
        device.cameraAccess = .notDetermined
        let camera = QuickCamera(device: device) { UUID() }
        camera.launch()
        try await wait { device.requestReply != nil }
        XCTAssertFalse(camera.deactivate(background: false))
        XCTAssertTrue(camera.deactivate(background: true))
        device.answer(true)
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
