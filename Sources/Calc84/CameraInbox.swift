#if os(iOS)
import Foundation
import Security
import CryptoKit
import ImageIO
import AVFoundation
import CalcCore

/// A distinct device-only key per destination. Never derive a camera key
/// from a calculator code, a recovery key or an unlocked vault credential.
actor CameraInbox {
    static let shared = CameraInbox()
    static let didFinish = Notification.Name("Calc84CameraInboxDidFinish")
    private static let directory = URL.applicationSupportDirectory.appendingPathComponent("CameraInbox", isDirectory: true)
    private let root: URL
    private let service: String
    private var active: [UUID: CameraSpool] = [:]
    private var destinations: [UUID: UUID] = [:]
    private var draining = Set<UUID>()
    private var finishing = Set<UUID>()
    private var waiting: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var epoch = UUID()

    /// Held only by the current camera while it is open. Preparing never
    /// reserves a shot, opens the vault or starts the camera.
    struct Prepared: Sendable {
        fileprivate let epoch: UUID
        fileprivate let library: UUID
        fileprivate let queue: CameraSpool
    }

    init(root: URL = CameraInbox.directory, service: String = "studio.n3mo.calc84.camera-inbox.v1") {
        self.root = root
        self.service = service
    }

    nonisolated func hasPending(libraryID: UUID) -> Bool {
        let folder = root.appendingPathComponent(libraryID.uuidString, isDirectory: true)
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return false }
        // Peek at one entry only. Never open a receipt or consult Keychain here.
        guard let entries = files.enumerator(at: folder, includingPropertiesForKeys: [],
                                             options: [.skipsSubdirectoryDescendants]) else { return true }
        return entries.nextObject() != nil
    }

    nonisolated static func removeAbandonedWorkingCopies() {
        CameraSpool.cleanWorkingCopies(in: directory)
    }

    private func query(_ libraryID: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: libraryID.uuidString, kSecAttrSynchronizable as String: false]
    }

    private func folder(_ libraryID: UUID) -> URL {
        root.appendingPathComponent(libraryID.uuidString, isDirectory: true)
    }

    private func spool(_ libraryID: UUID, create: Bool = false) throws -> CameraSpool {
        var request = query(libraryID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecSuccess, let key = result as? Data {
            return try CameraSpool(root: root, libraryID: libraryID, key: key)
        }
        guard create, status == errSecItemNotFound else { throw VaultError.locked }
        // Never silently rotate a key if media is already waiting.
        if FileManager.default.fileExists(atPath: folder(libraryID).path) {
            guard try FileManager.default.contentsOfDirectory(atPath: folder(libraryID).path).isEmpty
            else { throw VaultError.changed }
        }
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        var insert = query(libraryID)
        insert[kSecValueData as String] = key
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw VaultError.locked }
        return try CameraSpool(root: root, libraryID: libraryID, key: key)
    }

    func prewarm(libraryID: UUID) -> Prepared? {
        guard !Task.isCancelled, let queue = try? spool(libraryID, create: true) else { return nil }
        return Prepared(epoch: epoch, library: libraryID, queue: queue)
    }

    /// Keep the disk preflight and durable intent at shutter time. Only the
    /// device key lookup can be moved out of this path safely.
    func reserve(libraryID: UUID, movie: Bool, prepared: Prepared? = nil) throws -> CameraSpool.Shot {
        try Task.checkCancellation()
        try StoragePreflight.require(bytes: movie ? 64 * 1024 * 1024 : 24 * 1024 * 1024)
        let queue: CameraSpool
        if let prepared {
            guard prepared.epoch == epoch, prepared.library == libraryID else { throw VaultError.changed }
            queue = prepared.queue
        } else { queue = try spool(libraryID, create: true) }
        let reservation = try queue.reserve(movie: movie, captured: Date())
        // Keep the independent intake key through this one callback. The
        // Keychain may already have locked when AVFoundation finishes.
        active[reservation.id] = queue
        destinations[reservation.id] = libraryID
        return reservation
    }

    enum Outcome: Equatable { case saved, failed, pending, shortened }

    /// Finalization can outlive the camera view. Once AVFoundation has
    /// delivered bytes, prefer retaining a protected draft over losing them.
    func finish(_ shot: CameraSpool.Shot, jpeg: Data? = nil) async -> Outcome {
        guard let queue = active[shot.id], destinations[shot.id] == shot.libraryID,
              finishing.insert(shot.id).inserted else { return .failed }
        defer {
            active[shot.id] = nil
            destinations[shot.id] = nil
            finishing.remove(shot.id)
            waiting[shot.id]?.finish()
            // A code entry can race a late AVFoundation callback. Notify the
            // authorized consumer without broadcasting any capture metadata.
            NotificationCenter.default.post(name: Self.didFinish, object: self)
        }
        do {
            if let jpeg { try queue.stageJPEG(jpeg, id: shot.id) }
            if try queue.abandonIfEmpty(shot.id) { return .failed }
            try await seal(shot, in: queue)
            guard active[shot.id] != nil else { return .failed }
            return .saved
        } catch {
            guard active[shot.id] != nil else { return .failed }
            if (try? queue.abandonIfEmpty(shot.id)) == true { return .failed }
            return .pending
        }
    }

    private nonisolated func seal(_ shot: CameraSpool.Shot, in queue: CameraSpool) async throws {
        let info = try shot.source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw VaultError.changed }
        if shot.movie {
            let asset = AVURLAsset(url: shot.source)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0, try await asset.load(.isPlayable),
                  !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw VaultError.invalidBackup }
            try queue.seal(shot.id, duration: duration)
        } else {
            guard let source = CGImageSourceCreateWithURL(shot.source as CFURL, nil),
                  CGImageSourceGetCount(source) == 1, CGImageSourceGetStatus(source) == .statusComplete,
                  CGImageSourceGetType(source) as String? == "public.jpeg" else { throw VaultError.invalidBackup }
            try queue.seal(shot.id)
        }
    }

    /// A caller requesting a synchronous drain can wait for a late delegate.
    /// The app uses the nonblocking path and a completion notification instead.
    private func waitForCompletion(_ id: UUID) async throws {
        guard active[id] != nil else { return }
        let (events, signal) = AsyncStream<Void>.makeStream()
        waiting[id] = signal
        let timeout = Task {
            try await Task.sleep(for: .seconds(15))
            signal.finish()
        }
        defer { timeout.cancel(); waiting[id] = nil }
        for await _ in events {}
        try Task.checkCancellation()
    }

    struct Progress: Sendable, Equatable {
        let total: Int
        var saved = 0
        var reconciled = 0
        var waiting = 0
        var failed = 0
        var empty = 0
        var checked: Int { saved + reconciled + failed + empty }
    }

    /// Never process a file still being written, or let one damaged file
    /// prevent other captures from reaching the authenticated destination.
    func importPending(into engine: VaultEngine, libraryID: UUID, waitForLiveCapture: Bool = true,
                       progress: @MainActor @Sendable (Progress) -> Void = { _ in }) async throws -> Int {
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: folder(libraryID).path) else { return 0 }
        guard draining.insert(libraryID).inserted else { throw VaultError.changed }
        defer { draining.remove(libraryID) }
        guard try await engine.credential().id == libraryID else { throw VaultError.locked }
        let queue = try spool(libraryID)
        if waitForLiveCapture, !active.isEmpty {
            for id in try queue.pending() where active[id] != nil {
                try await waitForCompletion(id)
            }
        }
        var shots: [CameraSpool.Shot] = []
        let pending = try queue.pending()
        var state = Progress(total: pending.count)
        for id in pending {
            try Task.checkCancellation()
            if active[id] != nil { state.waiting += 1; continue }
            do { shots.append(try queue.shot(id)) }
            catch { state.failed += 1 }
        }
        await progress(state)
        for shot in shots.sorted(by: { $0.captured < $1.captured }) {
            try Task.checkCancellation()
            do {
                if !queue.isSealed(shot.id) {
                    if try queue.abandonIfEmpty(shot.id) {
                        state.empty += 1
                        await progress(state)
                        continue
                    }
                    try await seal(shot, in: queue)
                }
                let acceptance = try await queue.transfer(shot.id, into: engine) { source, type in
                    await MediaBridge.thumbnail(source, type: type)
                }
                switch acceptance {
                case .imported: state.saved += 1
                case .alreadyPresent: state.reconciled += 1
                }
            } catch {
                try Task.checkCancellation()
                state.failed += 1
            }
            await progress(state)
        }
        if state.failed > 0 || (waitForLiveCapture && state.waiting > 0) { throw VaultError.changed }
        return state.saved
    }

    /// Explicit erase only. Lock, quit and provider errors never call this.
    func discard(libraryID: UUID) throws {
        epoch = UUID()
        for (id, library) in destinations where library == libraryID {
            active[id] = nil
            destinations[id] = nil
            waiting[id]?.finish()
        }
        let url = folder(libraryID)
        if FileManager.default.fileExists(atPath: url.path) {
            guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true
            else { throw VaultError.changed }
            try FileManager.default.removeItem(at: url)
        }
        let status = SecItemDelete(query(libraryID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw VaultError.locked }
    }
}
#endif
