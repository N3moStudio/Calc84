import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// One serial CameraInbox owns these files. A capture has a durable ID before
/// recording starts. It keeps that ID through sealing, relaunch and acceptance.
public struct CameraSpool: Sendable {
    public struct Shot: Sendable {
        public let id: UUID
        public let libraryID: UUID
        public let movie: Bool
        public let captured: Date
        public let source: URL
    }

    private struct Intent: Codable {
        let movie: Bool
        let captured: Date
    }

    private struct Commit: Codable {
        let size: Int
        let digest: Data
        let duration: TimeInterval?
    }

    private let root: URL
    private let libraryID: UUID
    private let key: SymmetricKey
    private var folder: URL { root.appendingPathComponent(libraryID.uuidString, isDirectory: true) }
    private var files: FileManager { .default }

    public init(root: URL, libraryID: UUID, key: Data) throws {
        guard root.isFileURL, key.count == 32 else { throw VaultError.invalidBackup }
        self.root = root
        self.libraryID = libraryID
        self.key = SymmetricKey(data: key)
    }

    private static func requireFolder(_ url: URL) throws {
        let metadata = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard metadata.isDirectory == true, metadata.isSymbolicLink != true else { throw VaultError.changed }
    }

    private static func makeFolder(_ url: URL, create: Bool = false) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else {
            if create { throw VaultError.exists }
            return try requireFolder(url)
        }
        #if os(iOS)
        let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.complete]
        #else
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        #endif
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: !create, attributes: attributes)
        try requireFolder(url)
    }

    private func directory(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func context(_ id: UUID, _ field: String) -> String {
        "camera/1/\(libraryID.uuidString)/\(id.uuidString)/\(field)"
    }

    private func write<T: Encodable>(_ value: T, id: UUID, name: String) throws {
        let url = directory(id).appendingPathComponent(name)
        let data = try VaultCrypto.seal(JSONEncoder().encode(value), key: key, context: context(id, name))
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    private func size(of url: URL, maximum: Int) throws -> Int {
        var url = url
        url.removeAllCachedResourceValues()
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
              size > 0, size <= maximum else { throw VaultError.changed }
        return size
    }

    private func read<T: Decodable>(_ type: T.Type, id: UUID, name: String) throws -> T {
        let url = directory(id).appendingPathComponent(name)
        _ = try size(of: url, maximum: 1024)
        let data = try VaultCrypto.open(Data(contentsOf: url), key: key, context: context(id, name))
        return try JSONDecoder().decode(type, from: data)
    }

    public func reserve(movie: Bool, captured: Date) throws -> Shot {
        try Task.checkCancellation()
        guard captured.timeIntervalSince1970.isFinite else { throw VaultError.changed }
        try Self.makeFolder(root)
        #if os(iOS)
        var parent = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try parent.setResourceValues(values)
        #endif
        try Self.makeFolder(folder)
        let id = UUID()
        try Self.makeFolder(directory(id), create: true)
        do {
            try write(Intent(movie: movie, captured: captured), id: id, name: "intent")
            return try shot(id)
        } catch {
            // No caller can have received this new reservation yet.
            try? files.removeItem(at: directory(id))
            throw error
        }
    }

    public func pending() throws -> [UUID] {
        guard files.fileExists(atPath: folder.path) else { return [] }
        try Self.requireFolder(root)
        try Self.requireFolder(folder)
        return try files.contentsOfDirectory(atPath: folder.path).compactMap { UUID(uuidString: $0) }
    }

    public func shot(_ id: UUID) throws -> Shot {
        try Self.requireFolder(root)
        try Self.requireFolder(folder)
        try Self.requireFolder(directory(id))
        let intent = try read(Intent.self, id: id, name: "intent")
        guard intent.captured.timeIntervalSince1970.isFinite else { throw VaultError.changed }
        return Shot(id: id, libraryID: libraryID, movie: intent.movie, captured: intent.captured,
                    source: directory(id).appendingPathComponent(intent.movie ? "capture.mov" : "capture.jpg"))
    }

    public func stageJPEG(_ data: Data, id: UUID) throws {
        let entry = try shot(id)
        guard !entry.movie, !data.isEmpty, data.count <= VaultLimits.memoryBytes,
              !isSealed(id) else { throw VaultError.changed }
        #if os(iOS)
        try data.write(to: entry.source, options: [.withoutOverwriting, .completeFileProtection])
        #else
        try data.write(to: entry.source, options: .withoutOverwriting)
        #endif
    }

    public func isSealed(_ id: UUID) -> Bool {
        files.fileExists(atPath: directory(id).appendingPathComponent("commit").path)
    }

    /// An unfinished AVFoundation output is protected in the private directory.
    /// Never discard the source on errors, including a lock during readback.
    public func seal(_ id: UUID, duration: TimeInterval? = nil) throws {
        try Task.checkCancellation()
        let shot = try shot(id)
        guard !isSealed(id), duration.map({ shot.movie && $0.isFinite && $0 >= 0 }) ?? true
        else { throw VaultError.changed }
        let bytes = try size(of: shot.source, maximum: VaultLimits.fileBytes)
        #if os(iOS)
        try files.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: shot.source.path)
        #endif
        let digest = try BackupCopy.digest(shot.source)
        let media = directory(id).appendingPathComponent("media")
        // A previous process may have stopped before it wrote the commit.
        if files.fileExists(atPath: media.path) {
            let attributes = try media.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            guard attributes.isSymbolicLink != true, attributes.isRegularFile == true else { throw VaultError.changed }
            try files.removeItem(at: media)
        }
        try VaultStream.encrypt(shot.source, to: media, size: bytes, key: key, context: context(id, "media"))
        guard try VaultStream.digest(media, size: bytes, key: key, context: context(id, "media")) == digest
        else { throw VaultError.changed }
        try Task.checkCancellation()
        try write(Commit(size: bytes, digest: digest, duration: duration), id: id, name: "commit")
        let verified = try read(Commit.self, id: id, name: "commit")
        guard verified.size == bytes, verified.digest == digest else { throw VaultError.changed }
        try files.removeItem(at: shot.source)
    }

    /// The UI calls this only after code authentication. No API hands the
    /// decoded media back to the calculator or to the capture service.
    public func transfer(_ id: UUID, into engine: VaultEngine,
                         thumbnail: (@Sendable (URL, String) async -> Data?)? = nil) async throws -> CaptureAcceptance {
        try Task.checkCancellation()
        guard try await engine.credential().id == libraryID else { throw VaultError.locked }
        try Task.checkCancellation()
        let entry = try shot(id)
        let record = try read(Commit.self, id: id, name: "commit")
        guard (1...VaultLimits.fileBytes).contains(record.size), record.digest.count == 32
        else { throw VaultError.changed }
        let media = directory(id).appendingPathComponent("media")
        guard try size(of: media, maximum: VaultStream.encryptedSize(record.size)) == VaultStream.encryptedSize(record.size)
        else { throw VaultError.changed }
        let work = root.appendingPathComponent("Work", isDirectory: true)
        try Self.makeFolder(work)
        let temp = work.appendingPathComponent(UUID().uuidString).appendingPathExtension(entry.movie ? "mov" : "jpg")
        try VaultStream.decrypt(media, to: temp, size: record.size, key: key, context: context(id, "media"))
        defer { try? files.removeItem(at: temp) }
        try Task.checkCancellation()
        let receipt = CaptureReceipt(id: id, libraryID: libraryID, format: entry.movie ? .movie : .jpeg,
                                     captured: entry.captured, duration: record.duration, digest: record.digest)
        var preview: Data?
        if let thumbnail, try await engine.needsCaptureThumbnail(receipt) {
            try Task.checkCancellation()
            preview = await thumbnail(temp, receipt.format.rawValue)
            try Task.checkCancellation()
        }
        let accepted = try await engine.acceptCapture(receipt, file: temp, thumbnail: preview)
        // Move away from the pending list atomically before recursive removal.
        // A crash before this move retries the same ID, never a new photo.
        try retire(id)
        return accepted
    }

    private func retire(_ id: UUID) throws {
        let retired = root.appendingPathComponent("Accepted", isDirectory: true)
        try Self.makeFolder(retired)
        let old = retired.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.moveItem(at: directory(id), to: old)
        try? files.removeItem(at: old)
    }

    /// Before recording, AVCapture may fail without producing a file. Only
    /// remove the reservation if it has never received a single media byte.
    public func abandonIfEmpty(_ id: UUID) throws -> Bool {
        let entry = try shot(id)
        let names = Set(try files.contentsOfDirectory(atPath: directory(id).path))
        if names != ["intent"] {
            guard names == ["intent", entry.source.lastPathComponent] else { return false }
            let info = try entry.source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == 0 else { return false }
        }
        try retire(id)
        return true
    }

    public static func cleanWorkingCopies(in root: URL) {
        guard (try? requireFolder(root)) != nil else { return }
        for name in ["Work", "Accepted"] {
            let child = root.appendingPathComponent(name, isDirectory: true)
            if (try? requireFolder(child)) != nil { try? FileManager.default.removeItem(at: child) }
        }
    }
}
