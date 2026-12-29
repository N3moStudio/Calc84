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
    private static let directory = URL.applicationSupportDirectory.appendingPathComponent("CameraInbox", isDirectory: true)
    private let root: URL
    private let service: String
    private var active: [UUID: CameraSpool] = [:]
    private var draining = Set<UUID>()
    private var finishing = Set<UUID>()
    private var waiting: [UUID: AsyncStream<Void>.Continuation] = [:]

    init(root: URL = CameraInbox.directory, service: String = "studio.n3mo.calc84.camera-inbox.v1") {
        self.root = root
        self.service = service
    }

    nonisolated static func hasPending(libraryID: UUID) -> Bool {
        let folder = directory.appendingPathComponent(libraryID.uuidString, isDirectory: true)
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

    /// Only the foreground shutter action can reserve a new shot.
    func reserve(libraryID: UUID, movie: Bool) throws -> CameraSpool.Shot {
        try StoragePreflight.require(bytes: movie ? 64 * 1024 * 1024 : 24 * 1024 * 1024)
        let queue = try spool(libraryID, create: true)
        let reservation = try queue.reserve(movie: movie, captured: Date())
        // Keep the independent intake key through this one callback. The
        // Keychain may already have locked when AVFoundation finishes.
        active[reservation.id] = queue
        return reservation
    }

    enum Outcome: Equatable { case saved, failed, pending, shortened }

    /// Finalization can outlive the camera view. Once AVFoundation has
    /// delivered bytes, prefer retaining a protected draft over losing them.
    func finish(_ shot: CameraSpool.Shot, jpeg: Data? = nil) async -> Outcome {
        guard let queue = active[shot.id], finishing.insert(shot.id).inserted else { return .failed }
        defer {
            active[shot.id] = nil
            finishing.remove(shot.id)
            waiting[shot.id]?.finish()
        }
        do {
            if let jpeg { try queue.stageJPEG(jpeg, id: shot.id) }
            if try queue.abandonIfEmpty(shot.id) { return .failed }
            try await seal(shot, in: queue)
            return .saved
        } catch {
            if (try? queue.abandonIfEmpty(shot.id)) == true { return .failed }
            return .pending
        }
    }

    private func seal(_ shot: CameraSpool.Shot, in queue: CameraSpool) async throws {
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

    /// Done waits for the save, but a system interruption can dismiss the
    /// view first. Let a late delegate finish before reporting a pending error.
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

    /// Called by VaultModel only after successful library-code authentication.
    /// A failed draft stays pending and never blocks later, complete shots.
    func importPending(into engine: VaultEngine, libraryID: UUID) async throws -> Int {
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: folder(libraryID).path) else { return 0 }
        guard draining.insert(libraryID).inserted else { throw VaultError.changed }
        defer { draining.remove(libraryID) }
        guard try await engine.credential().id == libraryID else { throw VaultError.locked }
        let queue = try spool(libraryID)
        if !active.isEmpty {
            for id in try queue.pending() where active[id] != nil {
                try await waitForCompletion(id)
            }
        }
        var shots: [CameraSpool.Shot] = []
        var incomplete = false
        for id in try queue.pending() {
            try Task.checkCancellation()
            if active[id] != nil { incomplete = true; continue }
            do { shots.append(try queue.shot(id)) }
            catch { incomplete = true }
        }
        var count = 0
        for shot in shots.sorted(by: { $0.captured < $1.captured }) {
            try Task.checkCancellation()
            do {
                if !queue.isSealed(shot.id) {
                    if try queue.abandonIfEmpty(shot.id) { continue }
                    try await seal(shot, in: queue)
                }
                _ = try await queue.transfer(shot.id, into: engine) { source, type in
                    await MediaBridge.thumbnail(source, type: type)
                }
                count += 1
            } catch {
                try Task.checkCancellation()
                incomplete = true
            }
        }
        if incomplete { throw VaultError.changed }
        return count
    }

    /// Explicit erase only. Lock, quit and provider errors never call this.
    func discard(libraryID: UUID) throws {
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
