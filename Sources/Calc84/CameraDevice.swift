#if os(iOS)
@preconcurrency import AVFoundation
import Foundation
import CalcCore

/// No gallery or playback capability. Previewing, choosing a mode and
/// granting permissions never invoke either shutter command.
protocol CameraDevice: AnyObject {
    var session: AVCaptureSession { get }
    var available: Bool { get }
    func authorization(_ media: AVMediaType) -> AVAuthorizationStatus
    func request(_ media: AVMediaType) async -> Bool
    func configure(front: Bool, movie: Bool, audio: Bool) async throws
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
    private var photo: AVCapturePhotoOutput?
    private var movie: AVCaptureMovieFileOutput?
    private var current: CameraSpool.Shot?
    private var photoID: Int64?
    private var started: (@MainActor () -> Void)?
    private var finished: (@MainActor (CameraInbox.Outcome) -> Void)?
    private var stopping = false
    // AVFoundation delegates can finish after a forced dismissal.
    private var lifetime: LiveCameraDevice?

    private var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    var available: Bool { AVCaptureDevice.default(for: .video) != nil }
    func authorization(_ media: AVMediaType) -> AVAuthorizationStatus {
        AVCaptureDevice.authorizationStatus(for: media)
    }
    func request(_ media: AVMediaType) async -> Bool {
        await AVCaptureDevice.requestAccess(for: media)
    }

    func configure(front: Bool, movie: Bool, audio: Bool) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                do {
                    guard !isClosed, current == nil else { throw CancellationError() }
                    if session.isRunning { session.stopRunning() }
                    try install(front: front, video: movie, audio: audio)
                    guard !isClosed else { throw CancellationError() }
                    session.startRunning()
                    guard !isClosed, session.isRunning else { throw VaultError.missing }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private func install(front: Bool, video: Bool, audio: Bool) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.outputs.forEach { session.removeOutput($0) }
        session.inputs.forEach { session.removeInput($0) }
        photo = nil
        movie = nil
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video,
                                                    position: front ? .front : .back) else { throw VaultError.missing }
        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input) else { throw VaultError.missing }
        session.addInput(input)
        let preset: AVCaptureSession.Preset = video ? .high : .photo
        if session.canSetSessionPreset(preset) { session.sessionPreset = preset }
        if video {
            if audio {
                guard let mic = AVCaptureDevice.default(for: .audio) else { throw VaultError.missing }
                let audioInput = try AVCaptureDeviceInput(device: mic)
                guard session.canAddInput(audioInput) else { throw VaultError.missing }
                session.addInput(audioInput)
            }
            let output = AVCaptureMovieFileOutput()
            guard session.canAddOutput(output) else { throw VaultError.missing }
            session.addOutput(output)
            output.movieFragmentInterval = CMTime(seconds: 1, preferredTimescale: 600)
            output.minFreeDiskSpaceLimit = 128 * 1024 * 1024
            movie = output
        } else {
            let output = AVCapturePhotoOutput()
            guard session.canAddOutput(output) else { throw VaultError.missing }
            session.addOutput(output)
            guard output.availablePhotoCodecTypes.contains(.jpeg) else { throw VaultError.missing }
            photo = output
        }
    }

    private func begin(_ shot: CameraSpool.Shot, output: AVCaptureOutput?,
                       orientation: AVCaptureVideoOrientation,
                       finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) -> Bool {
        guard !isClosed, current == nil, session.isRunning,
              let connection = output?.connection(with: .video), connection.isActive else {
            Task {
                _ = await CameraInbox.shared.finish(shot)
                await finished(.failed)
            }
            return false
        }
        if connection.isVideoOrientationSupported { connection.videoOrientation = orientation }
        current = shot
        stopping = false
        self.finished = finished
        lifetime = self
        return true
    }

    func takePhoto(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                   finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) {
        queue.async { [self] in
            guard begin(shot, output: photo, orientation: orientation, finished: finished), let photo else { return }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            photoID = settings.uniqueID
            photo.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async { [self] in
            if photoID == id { complete(jpeg: data) }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        // AVFoundation may reject a capture without delivering a processed photo.
        let id = resolvedSettings.uniqueID
        queue.async { [self] in
            if photoID == id { complete() }
        }
    }

    func record(_ shot: CameraSpool.Shot, orientation: AVCaptureVideoOrientation,
                started: @escaping @MainActor () -> Void,
                finished: @escaping @MainActor (CameraInbox.Outcome) -> Void) {
        queue.async { [self] in
            guard begin(shot, output: movie, orientation: orientation, finished: finished), let movie else { return }
            self.started = started
            // Reserve room for sealing, authenticated import and readback.
            let available = (try? StoragePreflight.available()) ?? Int64(VaultLimits.fileBytes)
            movie.maxRecordedFileSize = min(Int64(VaultLimits.fileBytes), max(1, (available - 128 * 1024 * 1024) / 3))
            movie.startRecording(to: shot.source, recordingDelegate: self)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        queue.async { [self] in
            guard current?.id.uuidString == fileURL.deletingLastPathComponent().lastPathComponent else { return }
            if stopping || isClosed { movie?.stopRecording() }
            else if let started { Task { @MainActor in started() } }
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
        lifetime = nil
        Task {
            let outcome = await CameraInbox.shared.finish(shot, jpeg: jpeg)
            await finished(cutShort && outcome == .saved ? .shortened : outcome)
        }
    }

    func stopRecording() {
        queue.async { [self] in
            stopping = true
            if movie?.isRecording == true { movie?.stopRecording() }
        }
    }

    func pausePreview() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func close() {
        lock.lock()
        let first = !closed
        closed = true
        lock.unlock()
        if first {
            stopRecording()
            pausePreview()
        }
    }
}
#endif
