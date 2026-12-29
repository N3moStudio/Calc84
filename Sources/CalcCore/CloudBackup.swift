import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Only ciphertext, opaque identifiers, lengths and hashes leave the vault.
/// Each immutable catalog is published LAST, after every referenced object is checked.
public struct CloudRecord: Codable, Equatable, Sendable {
    public let id: UUID
    public let bytes: Int
    public let sha256: String
    public var filename: String { id.uuidString + "-" + sha256 + ".enc" }
    // A checked set of parts doesn't vouch for a separate whole file of
    // the same total length, or vice versa.
    public var partsReceipt: String { filename + ".parts" }
}

public struct CloudSnapshot: Codable, Sendable {
    public static let maximumBytes = 32 * 1024 * 1024
    public var version = 1
    public let id: UUID
    public let vaultID: UUID
    public let created: Date
    public let header: Data
    public let index: Data
    public let records: [CloudRecord]
    public var archiveEnvelope: Data? = nil
    // Version 3 adds only transport layout. Original lengths and digests
    // still have to match the authenticated portable recovery envelope.
    public var segmentedIDs: [UUID]? = nil
    public var prefix: String { "c84/v1/" + vaultID.uuidString + "/" }
    public var path: String { self.prefix + "snapshots/" + id.uuidString + ".c84cloud" }
    public func objectPath(_ record: CloudRecord) -> String { self.prefix + "objects/" + record.filename }
    public func validate() throws {
        if version == 3 {
            guard let ids = segmentedIDs, !ids.isEmpty, ids.count <= records.count,
                  Set(ids).count == ids.count,
                  Set(ids).isSubset(of: Set(records.filter { $0.bytes > CloudTransfer.partBytes }.map(\.id)))
            else { throw VaultError.invalidBackup }
        } else if segmentedIDs != nil { throw VaultError.invalidBackup }
        guard [1, 2, 3].contains(version), created.timeIntervalSince1970.isFinite,
              (version == 1 && archiveEnvelope == nil) || (version >= 2 && archiveEnvelope != nil),
              (archiveEnvelope?.count ?? 0) <= Calc84BackupArchive.envelopeLimit,
              header.count <= 4096, index.count <= VaultLimits.manifestBytes,
              records.count <= VaultLimits.itemCount,
              Set(records.map(\.id)).count == records.count,
              records.allSatisfy({ $0.bytes >= 28 && $0.bytes <= VaultStream.encryptedSize(VaultLimits.fileBytes)
                  && $0.sha256.count == 64 && $0.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) }),
              records.reduce(Int64(0), { $0 + Int64($1.bytes) }) <= Int64(VaultLimits.backupBytes) else { throw VaultError.invalidBackup }
        let decoded = try JSONDecoder().decode(VaultHeader.self, from: header)
        try decoded.validate()
        guard decoded.id == vaultID else { throw VaultError.invalidBackup }
    }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw VaultError.limit }
        let snapshot = try JSONDecoder().decode(Self.self, from: data)
        try snapshot.validate(); return snapshot
    }
}

public struct CloudPlan: Sendable {
    public let snapshot: CloudSnapshot
    public let sources: [UUID: URL]
    public let itemIDs: Set<UUID>
    public let revision: Data
}

public enum CloudBackup {
    public static func hash(_ url: URL) throws -> String { try BackupCopy.digest(url).map { String(format: "%02x", $0) }.joined() }
    public static func catalogSHA256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    /// Convert a downloaded set to the existing, independently recoverable archive.
    /// The repository's restore then authenticates all bytes with the recovery key.
    public static func assemble(_ snapshot: CloudSnapshot, objects: [UUID: URL], to destination: URL) throws {
        try snapshot.validate()
        if let envelope = snapshot.archiveEnvelope {
            let records = snapshot.records.map { Calc84BackupArchive.Record(id: $0.id, bytes: $0.bytes, sha256: $0.sha256) }
            try Calc84BackupArchive.write(.init(envelope: envelope, records: records), sources: objects, to: destination)
            return
        }
        let output = try VaultStream.newFile(destination)
        var finished = false
        defer { try? output.close(); if !finished { try? FileManager.default.removeItem(at: destination) } }
        try output.write(contentsOf: Data("C84B0002".utf8))
        try VaultStream.block(snapshot.header, to: output)
        try VaultStream.block(snapshot.index, to: output)
        try VaultStream.number(UInt64(snapshot.records.count), to: output)
        for record in snapshot.records {
            try Task.checkCancellation()
            guard let url = objects[record.id], try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == record.bytes,
                  try hash(url) == record.sha256 else { throw VaultError.invalidBackup }
            try output.write(contentsOf: Data(record.id.uuidString.utf8))
            try VaultStream.number(UInt64(record.bytes), to: output)
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            try VaultStream.copy(input, to: output, count: record.bytes)
        }
        try output.synchronize(); finished = true
    }
}

public enum CloudError: Error, LocalizedError {
    case unsafeEndpoint, authentication, permission, quota, retry, service, missing, configuration
    public var errorDescription: String? {
        switch self {
        case .unsafeEndpoint: return "The service returned an unsupported or insecure connection. No files or login tokens were sent to it."
        case .authentication: return "Sign in again. Check your email, password, and verification code."
        case .permission: return "This account did not allow access to its backup folder. Check your account, then reconnect."
        case .quota: return "The account is out of storage or transfer allowance. Free up space or wait for the service to reset its allowance."
        case .retry: return "The service is busy. Try again later; completed files will be reused."
        case .service: return "The service did not complete the request. Your local library and previous backups are unchanged."
        case .missing: return "A backup file is missing. Choose another saved backup."
        case .configuration: return "Finish connecting this service first."
        }
    }
}

/// Remote deletion is deliberately absent. Phone deletions never remove backups.
public protocol CloudStore: Sendable {
    func refresh() async throws
    func listPage(prefix: String, after: String?, limit: Int) async throws -> CloudListingPage
    func size(path: String) async throws -> Int?
    func upload(file: URL, path: String) async throws
    func download(path: String, to: URL, maximum: Int) async throws
}
public extension CloudStore { func refresh() async throws {} }

public struct CloudTransferProgress: Sendable {
    public let completed: Int
    public let total: Int
    public let phase: String
    public var completedBytes: Int64 = 0
    public var totalBytes: Int64 = 0
}

public enum CloudTransfer {
    /// A successful write can briefly precede visibility in a provider's read path.
    /// Retry only the read, never the upload. Both callers own a fresh scratch URL.
    static func readPublished(_ path: String, store: any CloudStore, to file: URL, maximum: Int) async throws {
        try Task.checkCancellation()
        do {
            try await store.download(path: path, to: file, maximum: maximum)
        } catch {
            try Task.checkCancellation()
            switch error {
            case CloudError.missing, CloudError.retry: break
            case let network as URLError where network.code == .networkConnectionLost || network.code == .timedOut: break
            default: throw error
            }
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            try await store.refresh()
            try Task.checkCancellation()
            try await store.download(path: path, to: file, maximum: maximum)
        }
        try Task.checkCancellation()
    }

    /// Every object needs a size check. A matching receipt saves a repeat download
    /// on incremental uploads. Pass an empty set to recheck every remote digest.
    @discardableResult
    public static func upload(_ plan: CloudPlan, store: any CloudStore, scratch: URL, previouslyVerified: Set<String> = [],
                              requireSpace: @Sendable (Int64) async throws -> Void = { _ in },
                              verified: @Sendable (String) async -> Void = { _ in },
                              progress: @Sendable (CloudTransferProgress) async -> Void) async throws -> String {
        try await publish(plan, store: store, scratch: scratch, retry: nil, previouslyVerified: previouslyVerified,
                          requireSpace: requireSpace, verified: verified, progress: progress).catalogSHA256
    }

    /// A resumed publication can confirm the previous attempt's ID. Always use
    /// the returned ID and digest together when updating the checked receipt.
    public static func publish(_ plan: CloudPlan, store: any CloudStore, scratch: URL, retry: CloudCatalogRetry?,
                               previouslyVerified: Set<String> = [],
                               requireSpace: @Sendable (Int64) async throws -> Void = { _ in },
                               verified: @Sendable (String) async -> Void = { _ in },
                               progress: @Sendable (CloudTransferProgress) async -> Void)
        async throws -> (snapshotID: UUID, catalogSHA256: String) {
        try Task.checkCancellation()
        try plan.snapshot.validate()
        // Parts, readback and catalog use bounded space even for long videos.
        // Older single-file objects may need more when actually read back.
        let workspace = Int64(2 * max(partBytes, CloudSnapshot.maximumBytes))
        try await requireSpace(workspace)
        try Task.checkCancellation()
        try await store.refresh()
        let total = plan.snapshot.records.count + 1
        let totalBytes = plan.snapshot.records.reduce(Int64(0)) { $0 + Int64($1.bytes) }
        var completedBytes: Int64 = 0
        var segmented: [UUID] = []
        for (position, record) in plan.snapshot.records.enumerated() {
            try Task.checkCancellation()
            defer { completedBytes += Int64(record.bytes) }
            let path = plan.snapshot.objectPath(record)
            await progress(.init(completed: position, total: total, phase: "Checking encrypted files", completedBytes: completedBytes, totalBytes: totalBytes))
            try Task.checkCancellation()
            var matches = false
            let remoteSize = try await store.size(path: path)
            try Task.checkCancellation()
            // Do not duplicate an already uploaded full-size legacy object.
            if record.bytes > partBytes, plan.snapshot.version == 2, remoteSize != record.bytes {
                guard let source = plan.sources[record.id] else { throw VaultError.missing }
                let base = completedBytes
                try await uploadParts(record, source: source, path: path, store: store, scratch: scratch,
                                      trusted: previouslyVerified.contains(record.partsReceipt)) { count in
                    await progress(.init(completed: position, total: total, phase: "Checking video and file parts",
                                         completedBytes: base + Int64(count), totalBytes: totalBytes))
                }
                segmented.append(record.id)
                await verified(record.partsReceipt)
                continue
            }
            if remoteSize == record.bytes, previouslyVerified.contains(record.filename) { continue }
            if Int64(record.bytes) > workspace {
                try await requireSpace(Int64(record.bytes))
                try Task.checkCancellation()
            }
            if remoteSize == record.bytes {
                let check = scratch.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: check) }
                try await store.download(path: path, to: check, maximum: record.bytes)
                matches = try CloudBackup.hash(check) == record.sha256
            }
            if !matches {
                guard let source = plan.sources[record.id] else { throw VaultError.missing }
                await progress(.init(completed: position, total: total, phase: "Uploading encrypted files", completedBytes: completedBytes, totalBytes: totalBytes))
                try Task.checkCancellation()
                // A failed readback may be a damaged response. An older catalog
                // can reference this path, so never repair it from a changed file.
                if remoteSize != nil, try CloudBackup.hash(source) != record.sha256 { throw VaultError.changed }
                try Task.checkCancellation()
                try await store.upload(file: source, path: path)
                try Task.checkCancellation()
                let check = scratch.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: check) }
                await progress(.init(completed: position, total: total, phase: "Checking downloaded copy", completedBytes: completedBytes, totalBytes: totalBytes))
                try await readPublished(path, store: store, to: check, maximum: record.bytes)
                guard try CloudBackup.hash(check) == record.sha256 else { throw VaultError.invalidBackup }
            }
            await verified(record.filename)
        }
        try Task.checkCancellation()
        let catalog = scratch.appendingPathComponent(UUID().uuidString)
        let readBack = scratch.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: catalog); try? FileManager.default.removeItem(at: readBack) }
        // Replaying the same plan after a lost acknowledgement must reproduce the
        // same catalog bytes and receipt, even if the first write actually landed.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var published = plan.snapshot
        if !segmented.isEmpty {
            published.version = 3
            published.segmentedIDs = segmented
        }
        try published.validate()
        await progress(.init(completed: total - 1, total: total, phase: "Saving recovery catalog", completedBytes: totalBytes, totalBytes: totalBytes))
        try Task.checkCancellation()
        if let previous = try await retry?.confirmed(plan, published: published, store: store, scratch: scratch) {
            try Task.checkCancellation()
            await progress(.init(completed: total, total: total, phase: "Backup verified", completedBytes: totalBytes, totalBytes: totalBytes))
            return previous
        }
        try Task.checkCancellation()
        let data = try encoder.encode(published)
        guard data.count <= CloudSnapshot.maximumBytes else { throw VaultError.limit }
        let digest = CloudBackup.catalogSHA256(data)
        try Task.checkCancellation()
        if let existing = try await store.size(path: plan.snapshot.path) {
            guard existing == data.count else { throw VaultError.invalidBackup }
        } else {
            try Task.checkCancellation()
            try data.write(to: catalog, options: .withoutOverwriting)
            try retry?.remember(plan, bytes: data.count, digest: digest)
            try Task.checkCancellation()
            try await store.upload(file: catalog, path: plan.snapshot.path)
        }
        try await readPublished(plan.snapshot.path, store: store, to: readBack, maximum: data.count)
        guard try Data(contentsOf: readBack) == data else { throw VaultError.invalidBackup }
        try Task.checkCancellation()
        await progress(.init(completed: total, total: total, phase: "Backup verified", completedBytes: totalBytes, totalBytes: totalBytes))
        return (published.id, digest)
    }
    public static func download(_ snapshot: CloudSnapshot, store: any CloudStore, scratch: URL,
                                destination: URL, progress: @Sendable (CloudTransferProgress) async -> Void) async throws {
        try Task.checkCancellation()
        try snapshot.validate()
        var objects: [UUID: URL] = [:]
        defer { for url in objects.values { try? FileManager.default.removeItem(at: url) } }
        for (position, record) in snapshot.records.enumerated() {
            try Task.checkCancellation()
            await progress(.init(completed: position, total: snapshot.records.count + 1, phase: "Downloading encrypted files"))
            try Task.checkCancellation()
            let url = scratch.appendingPathComponent(UUID().uuidString)
            objects[record.id] = url
            try await downloadObject(record, snapshot: snapshot, store: store, to: url)
        }
        try Task.checkCancellation()
        await progress(.init(completed: snapshot.records.count, total: snapshot.records.count + 1, phase: "Checking recovery files"))
        try Task.checkCancellation()
        try CloudBackup.assemble(snapshot, objects: objects, to: destination)
    }
}
