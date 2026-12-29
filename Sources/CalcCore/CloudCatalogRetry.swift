import Foundation

/// A provider can accept a recovery catalog just before the app is terminated.
/// Keep enough information to check that exact publication after relaunch.
/// This is never proof of a backup and contains no keys, media or item lists.
public struct CloudCatalogRetry: Sendable {
    private struct Attempt: Codable {
        let provider: CloudProvider
        let connectionID, vaultID, snapshotID: UUID
        let revision: Data
        let bytes: Int
        let digest: String
    }

    private let directory: URL
    private let provider: CloudProvider
    private let connectionID: UUID
    private let confirmedSnapshotID: UUID?

    public init(directory: URL, provider: CloudProvider, connectionID: UUID, confirmedSnapshotID: UUID?) {
        self.directory = directory
        self.provider = provider
        self.connectionID = connectionID
        self.confirmedSnapshotID = confirmedSnapshotID
    }

    private static func file(in directory: URL, provider: CloudProvider) -> URL {
        directory.appendingPathComponent(provider.rawValue + ".json")
    }

    public static func discard(in directory: URL, provider: CloudProvider) {
        let url = file(in: directory, provider: provider)
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Write atomically before the final PUT. The existing receipt remains
    /// untouched until the catalog has been read back. Leave this small record
    /// in place until a subsequent receipt confirms it, even across a hard stop
    /// before the defaults database flushes.
    func remember(_ plan: CloudPlan, bytes: Int, digest: String) throws {
        try Task.checkCancellation()
        let attempt = Attempt(provider: provider, connectionID: connectionID, vaultID: plan.snapshot.vaultID,
                              snapshotID: plan.snapshot.id, revision: plan.revision, bytes: bytes, digest: digest)
        let data = try JSONEncoder().encode(attempt)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = Self.file(in: directory, provider: provider)
        #if os(iOS)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    /// Only consider an attempt for this exact account, vault and committed
    /// selection. The caller has already checked every object and its layout.
    /// A changed or incomplete catalog is left alone. A new one uses a new ID.
    func confirmed(_ plan: CloudPlan, published: CloudSnapshot, store: any CloudStore,
                   scratch: URL) async throws -> (snapshotID: UUID, catalogSHA256: String)? {
        try Task.checkCancellation()
        let url = Self.file(in: directory, provider: provider)
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, let bytes = info.fileSize, (1...2048).contains(bytes),
              let data = try? Data(contentsOf: url),
              let attempt = try? JSONDecoder().decode(Attempt.self, from: data),
              attempt.connectionID == connectionID, attempt.provider == provider,
              attempt.vaultID == published.vaultID, attempt.revision == plan.revision,
              attempt.snapshotID != confirmedSnapshotID,
              (1...CloudSnapshot.maximumBytes).contains(attempt.bytes) else { return nil }

        let path = published.prefix + "snapshots/" + attempt.snapshotID.uuidString + ".c84cloud"
        // Both providers reject a download larger than its bound. A size
        // mismatch is enough to rule out this catalog without fetching it.
        // A missing result may be temporary, so let readPublished retry it.
        if let length = try await store.size(path: path), length != attempt.bytes { return nil }
        let copy = scratch.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            try await CloudTransfer.readPublished(path, store: store, to: copy, maximum: attempt.bytes)
        } catch CloudError.missing {
            try Task.checkCancellation()
            return nil
        }
        try Task.checkCancellation()
        let catalog = try Data(contentsOf: copy)
        guard catalog.count == attempt.bytes, CloudBackup.catalogSHA256(catalog) == attempt.digest,
              let previous = try? CloudSnapshot.decode(catalog), previous.path == path,
              previous.header == published.header, previous.version == published.version,
              previous.records == published.records, previous.segmentedIDs == published.segmentedIDs else { return nil }
        return (attempt.snapshotID, attempt.digest)
    }
}
