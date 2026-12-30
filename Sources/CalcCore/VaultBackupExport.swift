import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The app keeps this local receipt only after the saved archive passes its
/// readback check. No list of library identifiers is stored in cleartext.
public struct FilesBackupReceipt: Sendable {
    public let revision: Data
    public let encryptedMembers: Data

    init(header: VaultHeader, key: SymmetricKey, revision: Data, items: [VaultItem]) throws {
        let identifiers = items.compactMap { $0.visible ? $0.id : nil }
        self.revision = revision
        encryptedMembers = try VaultCrypto.seal(JSONEncoder().encode(identifiers), key: key,
            context: Self.context(header, revision))
    }

    static func members(_ sealed: Data, revision: Data, header: VaultHeader, key: SymmetricKey) throws -> Set<UUID> {
        guard revision.count == 32, sealed.count <= 64 + VaultLimits.itemCount * 40 else {
            throw VaultError.invalidBackup
        }
        let clear = try VaultCrypto.open(sealed, key: key, context: context(header, revision))
        let ids = try JSONDecoder().decode([UUID].self, from: clear)
        guard ids.count <= VaultLimits.itemCount else { throw VaultError.invalidBackup }
        return Set(ids)
    }

    private static func context(_ header: VaultHeader, _ revision: Data) -> String {
        VaultRepository.context(header, "files-members-v1/" + revision.base64EncodedString())
    }
}

/// Read-only authority for one explicitly requested export. It has no library
/// mutation or unlock API. The worker releases this value (including its key)
/// before offering the completed, encrypted archive to the UI.
public struct VaultBackupExport: Sendable {
    /// The live library that owns this operation, even for an independent archive.
    public let libraryID: UUID
    /// Describes the live library at snapshot time, before a file password
    /// gives the archive its own identity. Contains no names or clear media.
    public var sourceRevision: Data {
        Self.revision(header: header, indexDigest: Data(SHA256.hash(data: index)))
    }

    public func filesReceipt() throws -> FilesBackupReceipt {
        try FilesBackupReceipt(header: header, key: key, revision: sourceRevision, items: items)
    }

    static func revision(header: VaultHeader, indexDigest: Data) -> Data {
        // Both the encrypted index and the recovery key wrapper can change.
        var hash = SHA256()
        hash.update(data: header.salt)
        if let wrapper = header.wrappedKey { hash.update(data: wrapper) }
        hash.update(data: indexDigest)
        return Data(hash.finalize())
    }
    private let header: VaultHeader
    private let key: SymmetricKey
    private let index: Data
    private let items: [VaultItem]
    private let resources: [UUID: URL]
    private let passwordWrapper: (salt: Data, key: SymmetricKey)?

    init(header: VaultHeader, key: SymmetricKey, index: Data, items: [VaultItem], resources: [UUID: URL],
         passwordWrapper: (salt: Data, key: SymmetricKey)? = nil) {
        libraryID = header.id
        self.header = header; self.key = key; self.index = index
        self.items = items; self.resources = resources
        self.passwordWrapper = passwordWrapper
    }

    /// Only the fresh file key is wrapped by a custom password. Re-seal the
    /// authenticated manifest bytes intact, including legacy metadata.
    private func archiveIdentity() throws -> (header: VaultHeader, key: SymmetricKey, index: Data) {
        guard let wrapper = passwordWrapper else { return (header, key, index) }
        var archive = VaultHeader(version: 2, id: UUID(), salt: wrapper.salt, rounds: VaultCrypto.rounds)
        let fileKey = SymmetricKey(data: VaultCrypto.random(32))
        archive.wrappedKey = try VaultCrypto.seal(fileKey.withUnsafeBytes { Data($0) }, key: wrapper.key,
            context: VaultRepository.context(archive, "key"))
        try archive.validate()
        let manifest = try VaultCrypto.open(index, key: key, context: VaultRepository.context(header, "manifest"))
        let sealed = try VaultCrypto.seal(manifest, key: fileKey, context: VaultRepository.context(archive, "manifest"))
        return (archive, fileKey, sealed)
    }

    /// Stage encrypted resources into an operation-owned snapshot before checking
    /// and assembling it. Source removal or damage fails closed; originals are
    /// never changed. Callers retain their mutation gate through this operation.
    public func write(to destination: URL, progress: @Sendable (BackupProgress) -> Void = { _ in }) throws {
        try writeSnapshot(to: destination, progress: progress, written: { _ in })
    }

    /// Return the fingerprint of the emitted bytes for comparison with a
    /// separately reopened file. Do not derive the expected value from disk.
    public func writeWithDigest(to destination: URL, progress: @Sendable (BackupProgress) -> Void = { _ in }) throws -> Data {
        var hash = SHA256()
        try writeSnapshot(to: destination, progress: progress) { hash.update(data: $0) }
        return Data(hash.finalize())
    }

    private func writeSnapshot(to destination: URL, progress: @Sendable (BackupProgress) -> Void,
                               written: (Data) -> Void) throws {
        try Task.checkCancellation()
        let archive = try archiveIdentity()
        let fm = FileManager.default
        let stage = destination.deletingLastPathComponent().appendingPathComponent("snapshot-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let total = try resources.values.reduce(Int64(0)) {
            let size = Int64(try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            let (sum, overflow) = $0.addingReportingOverflow(size)
            guard size >= 0, !overflow, sum <= Int64(VaultLimits.backupBytes) else { throw VaultError.limit }
            return sum
        }
        var copied: Int64 = 0
        var snapshot: [UUID: URL] = [:]
        var records: [Calc84BackupArchive.Record] = []
        progress(.init(stage: .copyingSnapshot, completed: 0, total: total))
        for item in items {
            try Task.checkCancellation()
            guard let source = resources[item.id] else { throw VaultError.invalidBackup }
            let target = stage.appendingPathComponent(item.id.uuidString)
            var hash = SHA256()
            var length = 0
            var lastReport = ProcessInfo.processInfo.systemUptime
            func record(_ bytes: Data) {
                hash.update(data: bytes)
                length += bytes.count
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastReport >= 0.1 {
                    progress(.init(stage: .copyingSnapshot, completed: copied + Int64(length), total: total))
                    lastReport = now
                }
            }
            if passwordWrapper != nil {
                try reencrypt(item, source: source, to: target, fileHeader: archive.header, fileKey: archive.key,
                              didWrite: record)
            } else {
                try Self.copyCiphertext(source, to: target, didWrite: record)
            }
            copied += Int64(length)
            guard copied <= Int64(VaultLimits.backupBytes) else { throw VaultError.limit }
            records.append(.init(id: item.id, bytes: length,
                                 sha256: hash.finalize().map { String(format: "%02x", $0) }.joined()))
            progress(.init(stage: .copyingSnapshot, completed: copied, total: total))
            snapshot[item.id] = target
        }
        for (offset, item) in items.enumerated() {
            try Task.checkCancellation()
            try VaultRepository.authenticateResource(item, at: snapshot[item.id]!, key: archive.key, header: archive.header)
            progress(.init(stage: .checkingItems, completed: Int64(offset + 1), total: Int64(items.count)))
        }
        let headerBytes = try JSONEncoder().encode(archive.header)
        // Record bytes as emitted for both password and recovery-key backups.
        // Never derive the expected digest from a file after authentication.
        // The archive writer verifies every resource against its original record.
        try Task.checkCancellation()
        let count = Int64(records.count)
        progress(.init(stage: .preparingArchive, completed: 0, total: count))
        for (offset, record) in records.enumerated() {
            try Task.checkCancellation()
            guard let url = snapshot[record.id] else { throw VaultError.missing }
            let file = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard file.isRegularFile == true, file.isSymbolicLink != true,
                  file.fileSize == record.bytes else { throw VaultError.invalidBackup }
            progress(.init(stage: .preparingArchive, completed: Int64(offset + 1), total: count))
        }
        let prepared = try Calc84BackupArchive.prepare(header: headerBytes, index: archive.index,
            records: records, key: archive.key)
        try Calc84BackupArchive.assemble(prepared, sources: snapshot, to: destination,
                                         progress: progress, written: written) { id in
            // Only files created in this operation's private staging directory
            // are disposable. The live library never supplies these paths.
            try fm.removeItem(at: stage.appendingPathComponent(id.uuidString))
        }
    }

    private func reencrypt(_ item: VaultItem, source: URL, to destination: URL,
                           fileHeader: VaultHeader, fileKey: SymmetricKey, didWrite: (Data) -> Void) throws {
        let oldContext = VaultRepository.context(header, item.id.uuidString)
        let newContext = VaultRepository.context(fileHeader, item.id.uuidString)
        if item.storageVersion == 2 {
            try VaultStream.reencrypt(source, to: destination, size: item.byteCount, sourceKey: key,
                                      sourceContext: oldContext, key: fileKey, context: newContext, didWrite: didWrite)
        } else {
            // Legacy single-record resources stay in their original bounded format.
            let sealed = try VaultRepository.read(source, limit: VaultLimits.memoryBytes + 28)
            let data = try VaultCrypto.open(sealed, key: key, context: oldContext)
            guard data.count == item.byteCount else { throw VaultError.invalidBackup }
            try Task.checkCancellation()
            let encoded = try VaultCrypto.seal(data, key: fileKey, context: newContext)
            try VaultRepository.write(encoded, to: destination)
            didWrite(encoded)
        }
    }

    private static func copyCiphertext(_ source: URL, to destination: URL, didWrite: (Data) -> Void) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let (output, identity) = try Calc84BackupArchive.createExclusive(destination)
        defer { try? output.close() }
        let limit = min(VaultLimits.backupBytes, VaultStream.encryptedSize(VaultLimits.fileBytes))
        var copied = 0
        var ended = false
        while !ended {
            try Task.checkCancellation()
            try VaultStream.withChunkPool {
                guard let chunk = try input.read(upToCount: VaultLimits.chunkBytes), !chunk.isEmpty else { ended = true; return }
                copied += chunk.count
                guard copied <= limit else { throw VaultError.limit }
                try output.write(contentsOf: chunk)
                didWrite(chunk)
            }
        }
        try Task.checkCancellation()
        guard copied >= 28 else { throw VaultError.limit }
        try output.synchronize()
        try output.close()
        try identity.requireCurrent()
    }
}
