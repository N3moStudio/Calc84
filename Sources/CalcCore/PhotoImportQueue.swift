import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Confirmation applies to just this encrypted record, in this unlocked session.
/// No Photos identifiers or decryption material leave the repository.
public struct PhotoImportRecovery: Equatable, Sendable {
    let libraryID: UUID
    let sessionID: UUID
    let fileID: UInt64
    let fingerprint: Data
}

/// Transient fingerprints of the original Photos chunks, before staging.
/// They are neither saved in the selection journal nor shipped in backups.
public struct PhotoSourceDigests: Sendable {
    let primary: Data
    let motion: Data?
    public init(primary: Data, motion: Data?) {
        self.primary = primary
        self.motion = motion
    }

    /// A picker-only transfer has no PhotoKit asset to fetch a second time.
    /// Hash the provider stream while it is available, then compare it with
    /// the encrypted copy during the usual verification before index commit.
    public static func stagePickerFile(_ source: URL, to destination: URL, expectedBytes: Int) throws -> Self {
        guard expectedBytes > 0 else { throw CocoaError(.fileReadCorruptFile) }
        guard expectedBytes <= VaultLimits.fileBytes else { throw VaultError.limit }
        try Task.checkCancellation()
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try VaultStream.newFile(destination)
        do {
            var remaining = expectedBytes
            var hash = SHA256()
            while remaining > 0 {
                try Task.checkCancellation()
                try VaultStream.withChunkPool {
                    guard let chunk = try input.read(upToCount: min(VaultLimits.chunkBytes, remaining)),
                          !chunk.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                    try output.write(contentsOf: chunk)
                    hash.update(data: chunk)
                    remaining -= chunk.count
                }
            }
            guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            try output.synchronize()
            try output.close()
            try Task.checkCancellation()
            guard try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize == expectedBytes else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return Self(primary: Data(hash.finalize()), motion: nil)
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

/// Only the encrypted, local library knows which Photos assets were selected.
/// Each slot is also the future primary record ID. If the process stops between
/// the index commit and the queue update, unlock can identify that exact copy.
public struct PhotoImportQueue: Codable, Equatable, Sendable {
    static let maximumBytes = 512 * 1024
    public struct Slot: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let assetID: String?
        // Optional for queues written before a second selection was supported.
        fileprivate let appended: Bool?
        public var isAdditional: Bool { appended == true }
    }

    // Missing in the original format. Reject future records before reconciling
    // a single slot, even when their other fields still decode.
    private let version: Int?
    public let id: UUID
    private(set) var slots: [Slot]
    private(set) var saved: Set<UUID>
    public var total: Int { slots.count }
    public var completed: Int { saved.count }
    public var remaining: [Slot] { slots.filter { !saved.contains($0.id) } }

    init(assetIDs: [String?]) throws {
        guard (1...250).contains(assetIDs.count) else { throw VaultError.limit }
        version = 1
        id = UUID()
        slots = assetIDs.map { Slot(id: UUID(), assetID: $0?.isEmpty == false ? $0 : nil, appended: nil) }
        saved = []
        try validate()
    }

    /// Two different Photos identifiers are distinct, even for byte-identical
    /// copies. Only missing identifiers need a content comparison on retry.
    func possibleReplays(of slot: Slot) -> Set<UUID> {
        guard slot.assetID != nil else { return saved }
        return Set(slots.compactMap { $0.assetID == nil && saved.contains($0.id) ? $0.id : nil })
    }

    /// Distinguish a replay of this selection from an unrelated pick.
    /// Without an identifier, only a byte comparison can establish a match.
    public func alreadySaved(assetID: String?) -> Bool {
        guard let assetID, !assetID.isEmpty else { return false }
        return slots.contains { $0.assetID == assetID && saved.contains($0.id) }
    }

    /// The picker limits one selection to 250. A second selection from + must
    /// not replace earlier work, including assets with no current permission.
    mutating func reserveAdditional(_ assetIDs: [String?], present: Set<UUID>) throws {
        guard (1...250).contains(assetIDs.count) else { throw VaultError.limit }
        // Retry never resurrects a deleted item. An explicit + selection can
        // add it again after permanent deletion, with a new copy identity.
        var known = Set(slots.compactMap { slot in
            !saved.contains(slot.id) || present.contains(slot.id) ? slot.assetID : nil
        })
        for value in assetIDs {
            let id = value?.isEmpty == false ? value : nil
            if let id, !known.insert(id).inserted { continue }
            slots.append(Slot(id: UUID(), assetID: id, appended: true))
        }
        try validate()
    }

    mutating func dropUnusedReservation(_ slot: Slot) {
        guard !saved.contains(slot.id) else { return }
        slots.removeAll { $0.id == slot.id }
    }

    /// A new picker result may contain the entire original selection in any
    /// order. Give each remaining slot to at most one item in that result.
    public func match(_ identifiers: [String?], excluding used: Set<UUID> = []) -> [Slot?] {
        var free = remaining.filter { !used.contains($0.id) }
        let known = Set(slots.compactMap(\.assetID))
        var seen = Set<String>()
        return identifiers.map { identifier -> Slot? in
            let assetID = identifier?.isEmpty == false ? identifier : nil
            if let assetID, !seen.insert(assetID).inserted { return nil }
            if let index = free.firstIndex(where: { $0.assetID == assetID }) {
                return free.remove(at: index)
            }
            // An already committed ID cannot use an unidentified slot.
            guard let assetID, !known.contains(assetID),
                  let index = free.firstIndex(where: { $0.assetID == nil }) else { return nil }
            return free.remove(at: index)
        }
    }

    func validate() throws {
        guard version == nil || version == 1 else { throw VaultError.invalidBackup }
        let ids = Set(slots.map(\.id))
        guard (1...VaultLimits.itemCount).contains(total), ids.count == total, saved.isSubset(of: ids),
              slots.allSatisfy({ ($0.assetID?.utf8.count ?? 0) <= 1024 }) else { throw VaultError.limit }
    }

    mutating func reconcile(with items: [VaultItem]) -> Bool {
        let pending = Set(remaining.map(\.id))
        let before = saved.count
        // A copy moved to Recently Deleted is still a completed import.
        for item in items where pending.contains(item.id) && item.pendingImport != true &&
            item.isCompanion != true && item.isThumbnail != true {
            saved.insert(item.id)
        }
        return saved.count != before
    }
}

public enum PhotoReselectionError: Error, LocalizedError, Sendable {
    case alreadySaved
    public var errorDescription: String? { "This item is already saved. Select a remaining photo or video." }
}
