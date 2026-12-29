import Foundation

public struct DuplicateGroup: Identifiable, Equatable, Sendable {
    public let ids: [UUID]
    public var id: UUID { ids[0] }
    public init(ids: [UUID]) { self.ids = ids }
}

public struct LibraryStorageReport: Sendable {
    public let encryptedBytes: Int64
    public let searchBytes: Int64
    public let resourceBytes: [UUID: Int64]
    public init(encryptedBytes: Int64, searchBytes: Int64, resourceBytes: [UUID: Int64]) {
        self.encryptedBytes = encryptedBytes; self.searchBytes = searchBytes; self.resourceBytes = resourceBytes
    }
    public func bytes(for item: VaultItem) -> Int64 {
        Set([item.id, item.companionID, item.thumbnailID].compactMap { $0 }).reduce(0) { $0 + (resourceBytes[$1] ?? 0) }
    }
}

public enum StorageBudget {
    public static let reserve: Int64 = 64 * 1024 * 1024

    /// Photos has already staged its files on this volume. The remaining
    /// writes are the encrypted resources, atomic index updates and the
    /// encrypted selection record. The caller adds the usual free-space reserve.
    public static func stagedPhoto(primary: Int, motion: Int? = nil, thumbnail: Int? = nil) throws -> Int64 {
        guard (1...VaultLimits.fileBytes).contains(primary),
              motion.map({ (1...VaultLimits.fileBytes).contains($0) }) ?? true,
              thumbnail.map({ (0...VaultLimits.memoryBytes).contains($0) }) ?? true
        else { throw VaultError.limit }
        let metadata = 2 * VaultLimits.manifestBytes + PhotoImportQueue.maximumBytes
        return [primary, motion, thumbnail].compactMap { $0 }.reduce(Int64(metadata)) {
            $0 + Int64(VaultStream.encryptedSize($1))
        }
    }

    /// Snapshot files are consumed as the archive grows. The only resource
    /// present twice is the one currently being copied. Destination provider
    /// space is separate and is needed after the snapshot has been released.
    public static func archivePreparation(_ items: [VaultItem]) throws -> Int64 {
        guard items.count <= VaultLimits.itemCount else { throw VaultError.limit }
        var largest: Int64 = 0, total: Int64 = 0
        for item in items {
            guard (0...VaultLimits.fileBytes).contains(item.byteCount) else { throw VaultError.limit }
            let bytes = Int64(VaultStream.encryptedSize(item.byteCount))
            total += bytes
            largest = max(largest, bytes)
        }
        guard total <= VaultLimits.backupBytes else { throw VaultError.limit }
        return total + largest + Int64(Calc84BackupArchive.envelopeLimit * 2 + 32)
    }

    public static func required(sourceBytes: Int64, copies: Int64) -> Int64 {
        let (total, overflow) = max(0, sourceBytes).multipliedReportingOverflow(by: max(0, copies))
        let (result, reserveOverflow) = total.addingReportingOverflow(reserve)
        return overflow || reserveOverflow ? Int64.max : result
    }
}
