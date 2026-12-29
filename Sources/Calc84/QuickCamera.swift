#if os(iOS)
import SwiftUI
import UIKit
import AVFoundation
import CalcCore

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
    private var closeWhenSaved = false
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
        configure()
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
        saved = false
        phase = .configuring
        worker = Task {
            do {
                guard device.available else { phase = .unavailable; return }
                if library == nil { library = try await destination() }
                try Task.checkCancellation()
                let camera = await permission(.video)
                try Task.checkCancellation()
                guard camera else { phase = .denied; return }
                let audio = movie ? await permission(.audio) : false
                try Task.checkCancellation()
                guard active else { resumeAfterPermission = true; return }
                phase = .configuring
                silent = movie && !audio
                try await device.configure(front: front, movie: movie, audio: audio)
                try Task.checkCancellation()
                phase = .ready
            } catch {
                if !Task.isCancelled {
                    device.close()
                    phase = .unavailable
                }
            }
        }
    }

    func shutter() {
        guard active else { return }
        if phase == .recording {
            phase = .saving
            device.stopRecording()
            return
        }
        guard phase == .ready, let library else { return }
        saved = false
        phase = movie ? .starting : .saving
        worker = Task {
            do {
                let shot = try await inbox.reserve(libraryID: library, movie: movie)
                guard active, !Task.isCancelled, phase != .closed, !movie || phase == .starting else {
                    _ = await inbox.finish(shot)
                    if closeWhenSaved { close() }
                    return
                }
                if movie {
                    device.record(shot, orientation: orientation, started: { [weak self] in
                        guard let self, self.phase == .starting else { return }
                        self.started = Date()
                        self.phase = .recording
                    }, finished: { [weak self] outcome in self?.finish(outcome) })
                } else {
                    device.takePhoto(shot, orientation: orientation, finished: { [weak self] outcome in
                        self?.finish(outcome)
                    })
                }
            } catch {
                if !Task.isCancelled { finish(.failed) }
            }
        }
    }

    private func finish(_ outcome: CameraInbox.Outcome) {
        guard phase != .closed else { return }
        if closeWhenSaved, outcome == .saved { close(); return }
        closeWhenSaved = false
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

    func done() {
        switch phase {
        case .starting, .recording:
            closeWhenSaved = true
            phase = .saving
            device.stopRecording()
        case .saving: closeWhenSaved = true
        default: close()
        }
    }

    func activate() {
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
        device.close()
        phase = .closed
    }
}
#endif
