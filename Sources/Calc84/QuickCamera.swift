#if os(iOS)
import SwiftUI
import UIKit
import AVFoundation
import CalcCore

/// The capture callback owns this even if the user dismisses the camera.
/// Ask for a short finalization window, never for a background recording.
@MainActor
private final class CameraSaveWindow {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var timeout: Task<Void, Never>?

    func begin() {
        guard identifier == .invalid else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: "Finish camera save") { [weak self] in
            self?.end()
        }
        guard identifier != .invalid else { return }
        timeout = Task {
            try? await Task.sleep(for: .seconds(20))
            end()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        let task = identifier
        identifier = .invalid
        timeout?.cancel()
        timeout = nil
        UIApplication.shared.endBackgroundTask(task)
    }
}

/// The calculator supplies an opaque destination only. No library model,
/// previously captured image, selection or viewer is passed into this screen.
@MainActor
final class QuickCamera: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case idle, permission, configuring, ready, starting, recording, saving, unavailable, denied, closed
    }
    let id = UUID()
    @Published private(set) var phase = Phase.idle
    @Published private(set) var movie = false
    @Published private(set) var silent = false
    private(set) var hasPreview = false
    // Continuous gestures update only the zoom readout. The preview layer,
    // elapsed-time display and shutter don't need to redraw on every tick.
    @MainActor final class ZoomReadout: ObservableObject {
        @Published fileprivate(set) var state: CameraZoom?
    }
    let zoom = ZoomReadout()
    private var zoomRevision: UInt = 0
    @Published private(set) var saved = false
    @Published var notice: String?
    private(set) var started = Date()
    var orientation: AVCaptureVideoOrientation = .portrait
    var session: AVCaptureSession { device.session }
    private let destination: @Sendable () async throws -> UUID
    private let device: any CameraDevice
    private let inbox: CameraInbox
    private var library: UUID?
    private var front = false
    private var active = true
    private var resumeAfterPermission = false
    private var prepared: CameraInbox.Prepared?
    private var submitted: CameraSaveWindow?
    private var worker: Task<Void, Never>?
    private var savedIndicator: Task<Void, Never>?

    init(device: any CameraDevice = LiveCameraDevice(), inbox: CameraInbox = .shared,
         destination: @escaping @Sendable () async throws -> UUID) {
        self.device = device
        self.destination = destination
        self.inbox = inbox
    }

    func launch() {
        guard phase == .idle else { return }
        configure()
    }

    func chooseVideo(_ value: Bool) {
        guard phase == .ready, movie != value else { return }
        movie = value
        configure()
    }

    func flip() {
        guard phase == .ready else { return }
        front.toggle()
        zoom.state = nil
        configure()
    }

    func setZoom(_ value: CGFloat, animated: Bool = false) {
        guard active, phase == .ready || phase == .recording,
              let state = zoom.state, state.adjustable, value.isFinite else { return }
        let next = state.setting(value)
        guard next != state else { return }
        zoom.state = next
        zoomRevision &+= 1
        let revision = zoomRevision
        device.setZoom(next.value, animated: animated) { [weak self] applied in
            guard let self, self.active, self.phase != .closed,
                  self.zoomRevision == revision, self.zoom.state != applied else { return }
            self.zoom.state = applied
        }
    }

    private func permission(_ media: AVMediaType) async -> Bool {
        switch device.authorization(media) {
        case .authorized: return true
        case .notDetermined:
            phase = .permission
            device.pausePreview()
            return await device.request(media)
        default: return false
        }
    }

    private func configure() {
        zoomRevision &+= 1
        saved = false
        phase = .configuring
        worker = Task {
            do {
                try Task.checkCancellation()
                if library == nil {
                    let available = await device.available
                    try Task.checkCancellation()
                    guard available else { phase = .unavailable; return }
                    library = try await destination()
                }
                try Task.checkCancellation()
                let camera = await permission(.video)
                try Task.checkCancellation()
                guard camera else {
                    prepared = nil
                    phase = .denied
                    return
                }
                // Each system prompt can briefly make the scene inactive.
                // Wait for foreground before presenting the next prompt.
                guard active else { resumeAfterPermission = true; return }
                let microphone = await permission(.audio)
                try Task.checkCancellation()
                guard active else { resumeAfterPermission = true; return }
                phase = .configuring
                silent = movie && !microphone
                let front = front, video = movie, factor = zoom.state?.value ?? 1
                async let configuration = device.configure(front: front, movie: video,
                                                           audio: video && microphone, zoom: factor)
                if prepared == nil, let library {
                    let value = await inbox.prewarm(libraryID: library)
                    try Task.checkCancellation()
                    prepared = value
                }
                let state = try await configuration
                try Task.checkCancellation()
                zoom.state = state
                hasPreview = true
                phase = .ready
            } catch {
                if !Task.isCancelled {
                    prepared = nil
                    device.close()
                    phase = .unavailable
                }
            }
        }
    }

    func shutter() {
        guard active else { return }
        if phase == .recording {
            submitted?.begin()
            phase = .saving
            device.stopRecording()
            return
        }
        guard phase == .ready, let library else { return }
        saved = false
        phase = movie ? .starting : .saving
        worker = Task {
            do {
                try Task.checkCancellation()
                let shot = try await inbox.reserve(libraryID: library, movie: movie, prepared: prepared)
                guard active, !Task.isCancelled, phase != .closed, !movie || phase == .starting else {
                    _ = await inbox.finish(shot)
                    return
                }
                let window = CameraSaveWindow()
                submitted = window
                let finished: @MainActor (CameraInbox.Outcome) -> Void = { [weak self] outcome in
                    window.end()
                    guard let self, self.submitted === window else { return }
                    self.submitted = nil
                    self.finish(outcome)
                }
                if movie {
                    device.record(shot, orientation: orientation, started: { [weak self] in
                        guard let self, self.submitted === window, self.phase == .starting else { return }
                        self.started = Date()
                        self.phase = .recording
                    }, finished: finished)
                } else {
                    window.begin()
                    device.takePhoto(shot, orientation: orientation, finished: finished)
                }
            } catch {
                if !Task.isCancelled { finish(.failed) }
            }
        }
    }

    private func finish(_ outcome: CameraInbox.Outcome) {
        guard phase != .closed else { return }
        phase = .ready
        switch outcome {
        case .saved:
            savedIndicator?.cancel()
            saved = true
            UIAccessibility.post(notification: .announcement, argument: "Saved")
            savedIndicator = Task {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { saved = false }
            }
        case .failed: notice = "Nothing was saved. Check free space and try again."
        case .pending: notice = "Couldn’t verify the save. Keep Calc84 installed and free up space before retrying."
        case .shortened: notice = "Recording stopped early. The playable part was saved."
        }
    }

    func done() { close() }

    func activate() {
        guard phase != .closed else { return }
        active = true
        if resumeAfterPermission, phase == .permission {
            resumeAfterPermission = false
            configure()
        }
    }

    /// The system camera or microphone prompt can return to preview. No
    /// capture resumes automatically, and background always retires the view.
    @discardableResult func deactivate(background: Bool) -> Bool {
        active = false
        if !background && phase == .permission { return false }
        close()
        return true
    }

    func close() {
        guard phase != .closed else { return }
        active = false
        worker?.cancel()
        savedIndicator?.cancel()
        prepared = nil
        if let submitted, phase == .starting || phase == .recording {
            submitted.begin()
            device.stopRecording()
        }
        submitted = nil
        device.close()
        phase = .closed
    }
}
#endif
