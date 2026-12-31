#if os(iOS)
@preconcurrency import AVFoundation
import Foundation
import CalcCore

/// No gallery or playback capability. Previewing, choosing a mode and
/// granting permissions never invoke either shutter command.
protocol CameraDevice: AnyObject {
    var session: AVCaptureSession { get }
    var available: Bool { get async }
    func authorization(_ media: AVMediaType) -> AVAuthorizationStatus
    func request(_ media: AVMediaType) async -> Bool
    func configure(front: Bool, movie: Bool, audio: Bool, zoom: CGFloat) async throws -> CameraZoom?
    func setZoom(_ value: CGFloat, animated: Bool, applied: @escaping @MainActor (CameraZoom?) -> Void)
    func takePhoto(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                   finished: @escaping @MainActor (CameraInbox.Outcome) -> Void)
    func record(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                started: @escaping @MainActor () -> Void,
                finished: @escaping @MainActor (CameraInbox.Outcome) -> Void)
    func stopRecording()
    func pausePreview()
    func close()
}

/// Only the session queue configures or drives AVCaptureSession. The preview
/// layer uses the session on the main thread. Closing retires even queued work.
final class LiveCameraDevice: NSObject, CameraDevice, AVCapturePhotoCaptureDelegate,
                              AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "studio.n3mo.calc84.camera", qos: .userInitiated)
    private let lock = NSLock()
    private var closed = false
    // Protected by lock. A drag can deliver more events than the session
    // can apply. Keep only the newest request behind the current write.
    private struct ZoomRequest {
        let value: CGFloat
        let animated: Bool
        let applied: @MainActor (CameraZoom?) -> Void
    }
    private var pendingZoom: ZoomRequest?
    private var cameraInput: AVCaptureDeviceInput? // session queue only
    private var microphoneInput: AVCaptureDeviceInput?
    private var photo: AVCapturePhotoOutput?
    private var movie: AVCaptureMovieFileOutput?
    private var current: CameraSpool.Shot?
    private var photoID: Int64?
    private var processedJPEG: Data?
    private var started: (@MainActor () -> Void)?
    private var finished: (@MainActor (CameraInbox.Outcome) -> Void)?
    private var stopRequested = false
    private var stopIssued = false
    // AVFoundation delegates can finish after a forced dismissal.
    private var lifetime: LiveCameraDevice?

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    var available: Bool {
        get async {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    continuation.resume(returning: !isClosed && AVCaptureDevice.default(for: .video) != nil)
                }
            }
        }
    }
    func authorization(_ media: AVMediaType) -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: media)
    }
    func request(_ media: AVMediaType) async -> Bool {
        await AVCaptureDevice.requestAccess(for: media)
    }

    func configure(front: Bool, movie: Bool, audio: Bool, zoom: CGFloat) async throws -> CameraZoom? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CameraZoom?, Error>) in
            queue.async { [self] in
                do {
                    guard !isClosed, current == nil else { throw CancellationError() }
                    try install(front: front, video: movie, audio: audio)
                    guard !isClosed else { throw CancellationError() }
                    photo?.setPreparedPhotoSettingsArray([photoSettings()], completionHandler: nil)
                    if !session.isRunning { session.startRunning() }
                    guard !isClosed, session.isRunning else { throw VaultError.missing }
                    continuation.resume(returning: applyZoom(zoom, animated: false))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func install(front: Bool, video: Bool, audio: Bool) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        // Switch only what changed. In particular a mode change keeps the
        // camera input, and flipping the lens keeps the current output.
        if video, let photo {
            session.removeOutput(photo)
            self.photo = nil
        }
        if !video, let movie {
            session.removeOutput(movie)
            self.movie = nil
        }
        if let microphoneInput, !video || !audio {
            session.removeInput(microphoneInput)
            self.microphoneInput = nil
        }
        let position: AVCaptureDevice.Position = front ? .front : .back
        if cameraInput?.device.position != position {
            if let cameraInput { session.removeInput(cameraInput) }
            cameraInput = nil
            // Virtual cameras switch physical lenses without interrupting
            // a movie. Keep a single-camera fallback.
            let types: [AVCaptureDevice.DeviceType] = front ? [.builtInWideAngleCamera] :
                [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            for type in types {
                guard let device = AVCaptureDevice.default(type, for: .video, position: position),
                      let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { continue }
                session.addInput(input)
                cameraInput = input
                break
            }
        }
        guard cameraInput != nil else { throw VaultError.missing }
        let preset: AVCaptureSession.Preset = video ? .high : .photo
        if session.sessionPreset != preset, session.canSetSessionPreset(preset) { session.sessionPreset = preset }
        if video {
            if audio && microphoneInput == nil {
                guard let mic = AVCaptureDevice.default(for: .audio) else { throw VaultError.missing }
                let audioInput = try AVCaptureDeviceInput(device: mic)
                guard session.canAddInput(audioInput) else { throw VaultError.missing }
                session.addInput(audioInput)
                microphoneInput = audioInput
            }
            guard movie == nil else { return }
            let output = AVCaptureMovieFileOutput()
            guard session.canAddOutput(output) else { throw VaultError.missing }
            session.addOutput(output)
            output.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)
            output.minFreeDiskSpaceLimit = 128 * 1024 * 1024
            movie = output
        } else {
            if photo == nil {
                let output = AVCapturePhotoOutput()
                guard session.canAddOutput(output) else { throw VaultError.missing }
                session.addOutput(output)
                photo = output
            }
            guard let photo, photo.availablePhotoCodecTypes.contains(.jpeg) else { throw VaultError.missing }
            if photo.isZeroShutterLagSupported && !photo.isZeroShutterLagEnabled {
                photo.isZeroShutterLagEnabled = true
            }
        }
    }

    private func photoSettings() -> AVCapturePhotoSettings {
        AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
    }

    func setZoom(_ value: CGFloat, animated: Bool, applied: @escaping @MainActor (CameraZoom?) -> Void) {
        let enqueue = lock.withLock {
            guard !closed else { return false }
            let first = pendingZoom == nil
            pendingZoom = ZoomRequest(value: value, animated: animated, applied: applied)
            return first
        }
        guard enqueue else { return }
        queue.async { [self] in
            let request = lock.withLock {
                defer { pendingZoom = nil }
                return pendingZoom
            }
            guard let request, !isClosed else { return }
            let state = applyZoom(request.value, animated: request.animated)
            Task { @MainActor in request.applied(state) }
        }
    }

    private func applyZoom(_ value: CGFloat, animated: Bool) -> CameraZoom? {
        guard let lens = cameraInput?.device, session.isRunning, !isClosed else { return nil }
        do { try lens.lockForConfiguration() } catch { return nil }
        defer { lens.unlockForConfiguration() }
        // Recheck limits under the configuration lock. Active formats and
        // available ranges can change between preview and recording.
        let format = lens.activeFormat
        var multiplier: CGFloat?
        var recommended: ClosedRange<CGFloat>?
        if #available(iOS 18.0, *) {
            multiplier = lens.displayVideoZoomFactorMultiplier
            recommended = format.systemRecommendedVideoZoomRange
        }
        guard !isClosed, let zoom = CameraZoom(
            minimum: lens.minAvailableVideoZoomFactor,
            maximum: min(lens.maxAvailableVideoZoomFactor, format.videoMaxZoomFactor),
            recommended: recommended, multiplier: multiplier,
            wideIndex: lens.constituentDevices.firstIndex { $0.deviceType == .builtInWideAngleCamera },
            switches: lens.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) },
            native: format.secondaryNativeResolutionZoomFactors, value: value
        ) else { return nil }
        let target = zoom.deviceFactor
        if lens.isRampingVideoZoom { lens.cancelVideoZoomRamp() }
        if animated && target != lens.videoZoomFactor {
            let stops = abs(log2(target / lens.videoZoomFactor))
            lens.ramp(toVideoZoomFactor: target, withRate: Float(max(4, stops * 5)))
        } else {
            lens.videoZoomFactor = target
        }
        return zoom
    }

    private func begin(_ shot: CameraSpool.Shot, output: AVCaptureOutput?,
                       orientation: AVCaptureVideoOrientation,
                       finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) -> Bool {
        guard current == nil, session.isRunning,
              let connection = output?.connection(with: .video), connection.isActive, !isClosed else {
            Task {
                _ = await CameraInbox.shared.finish(shot)
                await finished(.failed)
            }
            return false
        }
        if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
        current = shot
        stopRequested = false
        stopIssued = false
        self.finished = finished
        lifetime = self
        return true
    }

    func takePhoto(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                   finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) {
        queue.async { [self] in
            guard begin(shot, output: photo, orientation: orientation, finished: finished), let photo else { return }
            let settings = photoSettings()
            guard !isClosed else { complete(); return }
            photoID = settings.uniqueID
            photo.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            if photoID == id { processedJPEG = data }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        // Only this terminal callback releases the session. A rejected
        // capture may never deliver a processed photo.
        let id = resolvedSettings.uniqueID
        queue.async { [self] in
            if photoID == id { complete(jpeg: processedJPEG) }
        }
    }

    func record(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                started: @escaping @MainActor () -> Void,
                finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) {
        queue.async { [self] in
            // Reserve room for sealing, authenticated import and readback.
            let available = (try? StoragePreflight.available()) ?? Int64(VaultLimits.fileBytes)
            guard begin(shot, output: movie, orientation: orientation, finished: finished), let movie else { return }
            movie.maxRecordedFileSize = min(Int64(VaultLimits.fileBytes), max(1, (available - 128 * 1024 * 1024) / 3))
            guard !isClosed else { complete(); return }
            self.started = started
            movie.startRecording(to: shot.source, recordingDelegate: self)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        queue.async { [self] in
            guard current?.id.uuidString == fileURL.deletingLastPathComponent().lastPathComponent,
                  let started else { return }
            self.started = nil
            if stopRequested || isClosed { requestStop() }
            else { Task { @MainActor in started() } }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        let cutShort = error != nil
        queue.async { [self] in
            guard current?.id.uuidString == outputFileURL.deletingLastPathComponent().lastPathComponent else { return }
            // A valid playable recording may survive an interruption. The inbox
            // verifies the media before acknowledging even a successful callback.
            complete(cutShort: cutShort)
        }
    }

    private func complete(jpeg: Data? = nil, cutShort: Bool = false) {
        guard let shot = current, let finished else { return }
        self.finished = nil
        current = nil
        started = nil
        photoID = nil
        processedJPEG = nil
        lifetime = nil
        Task {
            let outcome = await CameraInbox.shared.finish(shot, jpeg: jpeg)
            await finished(cutShort && outcome == .saved ? .shortened : outcome)
        }
        if isClosed { stopIdlePreview() }
    }

    func stopRecording() {
        queue.async { [self] in requestStop() }
    }

    // A stop can race both the first frame and close(). Wait for the
    // recording delegate to report startup, then issue at most one stop.
    // A startup failure goes straight to the terminal delegate instead.
    private func requestStop() {
        guard current != nil, let movie, !stopIssued else { return }
        stopRequested = true
        guard started == nil else { return }
        stopIssued = true
        if movie.isRecording { movie.stopRecording() }
    }

    private func stopIdlePreview() {
        if current == nil, session.isRunning { session.stopRunning() }
    }

    func pausePreview() {
        queue.async { [self] in stopIdlePreview() }
    }

    func close() {
        lock.lock()
        let first = !closed
        closed = true
        pendingZoom = nil
        lock.unlock()
        if first {
            queue.async { [self] in
                requestStop()
                stopIdlePreview()
            }
        }
    }
}
#endif
