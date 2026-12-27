import Foundation

public extension CloudReceipt {
    /// A connection to a different account can never establish coverage, even
    /// for the same library and provider. Progress alone is not a catalog.
    func confirmsBackup(libraryID: UUID?, connectionID: UUID?) -> Bool {
        guard let connectionID, self.connectionID == connectionID,
              matches(libraryID: libraryID), saved != nil, snapshotID != nil,
              let digest = catalogSHA256 else { return false }
        return digest.utf8.count == 64 && digest.allSatisfy(\.isHexDigit)
    }
}

/// Coverage of active originals. Each original is counted once even if more
/// than one provider stores it. Companion resources and thumbnails are bundled
/// with their original and never counted as additional photos.
public struct BackupHealth: Sendable {
    public let protectedIDs: Set<UUID>
    public let failedIDs: Set<UUID>
    public let pendingIDs: Set<UUID>
    public let uncoveredIDs: Set<UUID>
    public var unprotectedIDs: Set<UUID> { pendingIDs.union(failedIDs).union(uncoveredIDs) }
    public let copies: [CloudProvider: Set<UUID>]
    public let failed: [CloudProvider: Set<UUID>]
    public let scheduled: [CloudProvider: Set<UUID>]
    public let currentFilesCopy: Bool

    public init(items: [VaultItem], libraryID: UUID?, preferences: CloudPreferences,
                approved: [CloudProvider: UUID], receipts: [CloudProvider: CloudReceipt],
                currentFilesCopy: Bool, automaticFolderPending: Bool) {
        let active = Set(items.lazy.filter { $0.visible && $0.deletedAt == nil }.map(\.id))
        self.currentFilesCopy = currentFilesCopy && libraryID != nil
        var checked = self.currentFilesCopy ? active : []
        var pending = automaticFolderPending && libraryID != nil ? active : []
        var failures = Set<UUID>()
        var copies: [CloudProvider: Set<UUID>] = [:]
        var failed: [CloudProvider: Set<UUID>] = [:]
        var scheduled: [CloudProvider: Set<UUID>] = [:]
        for (provider, connection) in approved where libraryID != nil {
            let eligible = preferences[provider].itemIDs(in: items)
            scheduled[provider] = eligible
            pending.formUnion(eligible)
            guard let receipt = receipts[provider], receipt.matches(libraryID: libraryID),
                  receipt.connectionID == connection else { continue }
            let interrupted = eligible.intersection(receipt.failedItemIDs ?? [])
            failed[provider] = interrupted
            failures.formUnion(interrupted)
            guard receipt.confirmsBackup(libraryID: libraryID, connectionID: connection) else { continue }
            // IDs identify immutable originals. A later edit to an album, tag
            // or policy can require a new catalog without losing that copy.
            // Excluding an original stops retries. It cannot turn a failed
            // readback into a verified copy of the excluded original.
            let stored = active.intersection(receipt.itemIDs).subtracting(receipt.failedItemIDs ?? [])
            copies[provider] = stored
            checked.formUnion(stored)
        }
        self.copies = copies
        self.failed = failed
        self.scheduled = scheduled
        protectedIDs = checked
        failedIDs = failures.subtracting(checked)
        pendingIDs = pending.subtracting(checked).subtracting(failures)
        uncoveredIDs = active.subtracting(checked).subtracting(pending)
    }

    /// More conservative than the dashboard. A single freshly checked remote
    /// snapshot must contain the entire set of imported originals.
    public static func permitsRemoval(ids: Set<UUID>, receipt: CloudReceipt?,
                                      libraryID: UUID?, connectionID: UUID?) -> Bool {
        guard !ids.isEmpty, let receipt,
              receipt.confirmsBackup(libraryID: libraryID, connectionID: connectionID),
              !receipt.needsBackup, receipt.failedItemIDs?.isEmpty != false else { return false }
        return ids.isSubset(of: receipt.itemIDs)
    }
}
