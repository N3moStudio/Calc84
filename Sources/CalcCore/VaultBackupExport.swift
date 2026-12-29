import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Read-only authority for one explicitly requested export. It has no library
/// mutation or unlock API. The worker releases this value (including its key)
/// before offering the completed, encrypted archive to the UI.
public struct VaultBackupExport: Sendable {
    /// The live library that owns this operation, even for an independent archive.
    public let libraryID: UUID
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
            if passwordWrapper != nil {
                try reencrypt(item, source: source, to: target, fileHeader: archive.header, fileKey: archive.key)
                copied += Int64(try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                progress(.init(stage: .copyingSnapshot, completed: copied, total: total))
            } else {
                let record = try Self.copyCiphertext(source, id: item.id, to: target) { count in
                    progress(.init(stage: .copyingSnapshot, completed: copied + count, total: total))
                }
                copied += Int64(record.bytes)
                guard copied <= Int64(VaultLimits.backupBytes) else { throw VaultError.limit }
                records.append(record)
            }
            snapshot[item.id] = target
        }
        for (offset, item) in items.enumerated() {
            try Task.checkCancellation()
            try VaultRepository.authenticateResource(item, at: snapshot[item.id]!, key: archive.key, header: archive.header)
            progress(.init(stage: .checkingItems, completed: Int64(offset + 1), total: Int64(items.count)))
        }
        let headerBytes = try JSONEncoder().encode(archive.header)
        let prepared: Calc84BackupArchive.Prepared
        if passwordWrapper != nil {
            prepared = try Calc84BackupArchive.prepare(header: headerBytes, index: archive.index,
                resources: snapshot, orderedIDs: items.map(\.id), key: archive.key, progress: progress)
        } else {
            // Reuse the copy-time digests only after authenticating every staged
            // resource. The archive writer independently hashes each one again.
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
            prepared = try Calc84BackupArchive.prepare(header: headerBytes, index: archive.index,
                records: records, key: archive.key)
        }
        try Calc84BackupArchive.write(prepared, sources: snapshot, to: destination, progress: progress)
    }

    private func reencrypt(_ item: VaultItem, source: URL, to destination: URL,
                           fileHeader: VaultHeader, fileKey: SymmetricKey) throws {
        let oldContext = VaultRepository.context(header, item.id.uuidString)
        let newContext = VaultRepository.context(fileHeader, item.id.uuidString)
        if item.storageVersion == 2 {
            try VaultStream.reencrypt(source, to: destination, size: item.byteCount, sourceKey: key,
                                      sourceContext: oldContext, key: fileKey, context: newContext)
        } else {
            // Legacy single-record resources stay in their original bounded format.
            let sealed = try VaultRepository.read(source, limit: VaultLimits.memoryBytes + 28)
            let data = try VaultCrypto.open(sealed, key: key, context: oldContext)
            guard data.count == item.byteCount else { throw VaultError.invalidBackup }
            try Task.checkCancellation()
            try VaultRepository.write(VaultCrypto.seal(data, key: fileKey, context: newContext), to: destination)
        }
    }

    private static func copyCiphertext(_ source: URL, id: UUID, to destination: URL,
                                       progress: (Int64) -> Void) throws -> Calc84BackupArchive.Record {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try Calc84BackupArchive.createExclusive(destination)
        defer { try? output.close() }
        let limit = Int64(min(VaultLimits.backupBytes, VaultStream.encryptedSize(VaultLimits.fileBytes)))
        var copied: Int64 = 0
        var hash = SHA256()
        var ended = false
        var lastReport = ProcessInfo.processInfo.systemUptime
        while !ended {
            try Task.checkCancellation()
            try VaultStream.withChunkPool {
                guard let chunk = try input.read(upToCount: VaultLimits.chunkBytes), !chunk.isEmpty else { ended = true; return }
                copied += Int64(chunk.count)
                guard copied <= limit else { throw VaultError.limit }
                hash.update(data: chunk)
                try output.write(contentsOf: chunk)
            }
            let now = ProcessInfo.processInfo.systemUptime
            if ended || now - lastReport >= 0.1 { progress(copied); lastReport = now }
        }
        try Task.checkCancellation()
        guard copied >= 28 else { throw VaultError.limit }
        try output.synchronize()
        return .init(id: id, bytes: Int(copied), sha256: hash.finalize().map { String(format: "%02x", $0) }.joined())
    }
}
