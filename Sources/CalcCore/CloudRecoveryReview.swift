import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// A transient, authenticated view of a single backup. No source password
/// is retained. Selection never grants access to an unrelated resource.
public struct CloudRecoveryReview: Identifiable, Sendable {
    public var id: UUID { snapshot.id }
    public let items: [VaultItem]
    public let albums: [String: Set<UUID>]
    private let snapshot: CloudSnapshot
    private let header: VaultHeader
    private let credential: VaultCredential
    private let resources: [UUID: VaultItem]
    private let sizes: [UUID: Int64]

    public init(_ snapshot: CloudSnapshot, password: String) throws {
        let inventory = try VaultRepository.authenticatedCloudInventory(snapshot, password: password)
        let resources = Dictionary(uniqueKeysWithValues: inventory.items.map { ($0.id, $0) })
        let bytes = Dictionary(uniqueKeysWithValues: snapshot.records.map { ($0.id, Int64($0.bytes)) })
        let visible = inventory.items.filter { $0.visible && $0.deletedAt == nil }
        var sizes: [UUID: Int64] = [:]
        var owners: Set<UUID> = []
        var albums: [String: Set<UUID>] = [:]
        for item in inventory.items where item.visible {
            try Task.checkCancellation()
            guard var total = bytes[item.id] else { throw VaultError.invalidBackup }
            for (link, motion) in [(item.companionID, true), (item.thumbnailID, false)] {
                guard let link else { continue }
                guard let child = resources[link], let size = bytes[link],
                      child.pendingImport != true, child.companionID == nil, child.thumbnailID == nil,
                      motion ? child.isCompanion == true : child.isThumbnail == true,
                      owners.insert(link).inserted else { throw VaultError.invalidBackup }
                total += size
            }
            guard item.deletedAt == nil else { continue }
            sizes[item.id] = total
            for name in item.albumNames { albums[name, default: []].insert(item.id) }
        }
        self.snapshot = snapshot
        self.header = inventory.header
        self.credential = inventory.credential
        self.resources = resources
        self.items = visible
        self.albums = albums
        self.sizes = sizes
    }

    public func downloadBytes(for selection: Set<UUID>) -> Int64 {
        selection.reduce(0) { $0 + (sizes[$1] ?? 0) }
    }

    /// Only this projection supplies picker text, search terms and album
    /// selections. Restore still uses the complete authenticated inventory.
    public struct Picker: Sendable {
        public struct Row: Identifiable, Sendable {
            public let id: UUID
            public let title: String
            public let date: Date?
            fileprivate let albumNames: [String]
        }
        public let rows: [Row]
        public let albums: [String: Set<UUID>]
        public let hiddenIDs: Set<UUID>

        public func matches(_ query: String) -> [Row] {
            guard !query.isEmpty else { return rows }
            return rows.filter { row in
                row.title.localizedCaseInsensitiveContains(query) ||
                    row.albumNames.contains { $0.localizedCaseInsensitiveContains(query) }
            }
        }
    }

    public func picker(concealing locallyHidden: Set<UUID>) -> Picker {
        var rows = [Picker.Row]()
        var groups = [String: Set<UUID>]()
        var hidden = Set<UUID>()
        for item in items {
            // An earlier snapshot can predate Hide Preview on this phone.
            if item.isPreviewHidden || locallyHidden.contains(item.id) {
                hidden.insert(item.id)
                rows.append(.init(id: item.id, title: "Hidden item \(hidden.count)", date: nil, albumNames: []))
            } else {
                rows.append(.init(id: item.id, title: item.name, date: item.chronologicalDate, albumNames: item.albumNames))
                for name in item.albumNames { groups[name, default: []].insert(item.id) }
            }
        }
        return Picker(rows: rows, albums: groups, hiddenIDs: hidden)
    }

    /// Stage only verified ciphertext. Keep the authenticated source index
    /// intact and let the existing atomic importer remap IDs and re-encrypt.
    public func restore(_ selection: Set<UUID>, from store: any CloudStore, into destination: VaultEngine,
                        scratch: URL, progress: @Sendable (CloudTransferProgress) async -> Void = { _ in })
        async throws -> BackupImportResult {
        try Task.checkCancellation()
        guard !selection.isEmpty, selection.allSatisfy({ sizes[$0] != nil }) else { throw VaultError.invalidBackup }
        let ids = Set(items.filter { selection.contains($0.id) }.flatMap {
            [$0.id, $0.companionID, $0.thumbnailID].compactMap { $0 }
        })
        let records = snapshot.records.filter { ids.contains($0.id) }
        guard records.count == ids.count else { throw VaultError.invalidBackup }
        let root = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = SymmetricKey(data: credential.key)
        let total = downloadBytes(for: selection)
        var completed: Int64 = 0
        for (position, record) in records.enumerated() {
            await progress(.init(completed: position, total: records.count, phase: "Downloading selected files",
                                 completedBytes: completed, totalBytes: total))
            try Task.checkCancellation()
            let url = root.appendingPathComponent(record.id.uuidString + ".enc")
            try await CloudTransfer.downloadObject(record, snapshot: snapshot, store: store, to: url)
            try Task.checkCancellation()
            // Transport verified size and digest. Authenticate even a duplicate
            // or a thumbnail the importer might otherwise skip.
            guard let item = resources[record.id] else { throw VaultError.invalidBackup }
            try VaultRepository.authenticateResource(item, at: url, key: key, header: header)
            completed += Int64(record.bytes)
        }
        try VaultRepository.write(snapshot.header, to: root.appendingPathComponent("header.json"))
        try VaultRepository.write(snapshot.index, to: root.appendingPathComponent("index.enc"))
        await progress(.init(completed: records.count, total: records.count, phase: "Adding verified items",
                             completedBytes: completed, totalBytes: total))
        try Task.checkCancellation()
        return try await destination.importBackup(from: root, credential: credential, selected: selection)
    }
}
