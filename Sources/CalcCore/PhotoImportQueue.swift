import Foundation

/// Confirmation applies to just this encrypted record, in this unlocked session.
/// No Photos identifiers or decryption material leave the repository.
public struct PhotoImportRecovery: Equatable, Sendable {
    let libraryID: UUID
    let sessionID: UUID
    let fileID: UInt64
    let fingerprint: Data
}

/// Transient fingerprints of the original PhotoKit chunks, before staging.
/// They are neither saved in the selection journal nor shipped in backups.
public struct PhotoSourceDigests: Sendable {
    let primary: Data
    let motion: Data?
    public init(primary: Data, motion: Data?) {
        self.primary = primary
        self.motion = motion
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

    var savedWithoutIdentifier: Bool { slots.contains { saved.contains($0.id) && $0.assetID == nil } }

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
