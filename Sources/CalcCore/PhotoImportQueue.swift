import Foundation

/// Only the encrypted, local library knows which Photos assets were selected.
/// Each slot is also the future primary record ID. If the process stops between
/// the index commit and the queue update, unlock can identify that exact copy.
public struct PhotoImportQueue: Codable, Equatable, Sendable {
    public struct Slot: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public let assetID: String?
    }

    public let id: UUID
    let slots: [Slot]
    private(set) var saved: Set<UUID>
    public var total: Int { slots.count }
    public var completed: Int { saved.count }
    public var remaining: [Slot] { slots.filter { !saved.contains($0.id) } }

    init(assetIDs: [String?]) throws {
        id = UUID()
        slots = assetIDs.map { Slot(id: UUID(), assetID: $0?.isEmpty == false ? $0 : nil) }
        saved = []
        try validate()
    }

    var savedWithoutIdentifier: Bool { slots.contains { saved.contains($0.id) && $0.assetID == nil } }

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
        let ids = Set(slots.map(\.id))
        guard (1...250).contains(total), ids.count == total, saved.isSubset(of: ids),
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
