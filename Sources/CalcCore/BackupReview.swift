import Foundation

/// A full restore keeps every copy in a snapshot. Later snapshots can match
/// those copies one for one. A match must include the original and any motion.
/// This index lives only for the duration of one new-library transaction.
struct SetupCopyIndex {
    private struct Group: Hashable {
        let signature: String
        let deleted: Bool
    }
    private struct Copies {
        var order: [UUID] = []
        var originals: [UUID: UUID] = [:]
    }
    struct Assignment {
        let signature: String
        let destination: UUID
        let existing: Bool
    }
    private var byContent: [Group: Copies] = [:]

    mutating func assign(_ items: [VaultItem], signature: (VaultItem) throws -> String) throws -> [UUID: Assignment] {
        let groups = try Dictionary(grouping: items) { item in
            try Task.checkCancellation()
            return Group(signature: try signature(item), deleted: item.deletedAt != nil)
        }
        var result = [UUID: Assignment](minimumCapacity: items.count)
        for (group, records) in groups {
            var copies = byContent.removeValue(forKey: group) ?? Copies()
            // Reserve exact snapshot identities first, even if a newly made
            // duplicate appears before its original in the next backup.
            var taken = Set<UUID>()
            for item in records {
                guard let id = copies.originals[item.id], taken.insert(id).inserted else { continue }
                result[item.id] = Assignment(signature: group.signature, destination: id, existing: true)
            }
            // Independent libraries may assign different IDs to the same
            // content. Only copies from earlier archives are available.
            var available = copies.order.filter { !taken.contains($0) }.makeIterator()
            for item in records where result[item.id] == nil {
                let existing = available.next()
                let id = existing ?? UUID()
                if existing == nil { copies.order.append(id) }
                copies.originals[item.id] = id
                result[item.id] = Assignment(signature: group.signature, destination: id, existing: existing != nil)
            }
            byContent[group] = copies
        }
        return result
    }
}

public enum ReplacementError: LocalizedError, Sendable {
    case legacy
    public var errorDescription: String? {
        "This older library uses a legacy password. Keep your current installation and original backups. It cannot change keys in place."
    }
}

/// No plaintext recovery secret or media key travels in this receipt.
public struct RecoveryReplacement: Sendable {
    public let libraryID: UUID
    public let digest: Data
    public let filesReceipt: FilesBackupReceipt
    let original: Data
    let indexDigest: Data
    let replacement: Data
}

public struct ReviewSource: Sendable {
    public let id: UUID
    public let root: URL
    public let credential: VaultCredential
    public init(id: UUID, root: URL, credential: VaultCredential) {
        self.id = id; self.root = root; self.credential = credential
    }
}

public struct ReviewItemID: Sendable, Hashable {
    public let source: UUID?
    public let item: UUID
    public init(source: UUID?, item: UUID) { self.source = source; self.item = item }
}

public struct ReviewCopy: Identifiable, Sendable {
    public let id: ReviewItemID
    public let item: VaultItem
    let blocked: Set<CloudProvider>
    let encryptedBytes: Int64
    public var local: Bool { id.source == nil }
}

public struct ReviewMatch: Identifiable, Sendable {
    public let id: String
    public var copies: [ReviewCopy]
    public var date: Date { copies[0].item.chronologicalDate }
    public var hasLocal: Bool { copies.contains(where: \.local) }
    /// An earlier backup may show the very same pixels as a concealed copy.
    /// Apply the same rule to dates, thumbnails and the organization preview.
    public var concealedInOverview: Bool { copies.contains { $0.item.isPreviewHidden } }
}

public struct ImportReview: Sendable {
    public let matches: [ReviewMatch]
    /// Available only when every original already has an active local match.
    /// Deselecting new items never enables a metadata-only action.
    public internal(set) var missingDetails: BackupMissingDetails? = nil
    let sources: [ReviewSource]
    let sourceRevisions: [UUID: Data]
    let sourceDirectories: [UUID: AlbumDirectory]
    let localDirectory: AlbumDirectory
    let localAlbums: Set<String>
    let destination: UUID
    let revision: Data
    public var suggested: Set<ReviewItemID> {
        Set(matches.compactMap { $0.hasLocal ? nil : $0.copies.first?.id })
    }
    public var incoming: Set<ReviewItemID> {
        Set(matches.flatMap { $0.copies.filter { !$0.local }.map(\.id) })
    }

    /// Review copies already occupy space. Only selected new resources need
    /// another encrypted copy, and publishing them is a same-volume rename.
    public func additionalBytes(for selected: Set<ReviewItemID>) throws -> Int64 {
        var remaining = selected
        var bytes = Int64(2 * VaultLimits.manifestBytes) // new index + transaction receipt
        for match in matches {
            for copy in match.copies where !copy.local && remaining.remove(copy.id) != nil {
                let (total, overflow) = bytes.addingReportingOverflow(copy.encryptedBytes)
                guard !overflow else { throw VaultError.limit }
                bytes = total
            }
        }
        guard remaining.isEmpty else { throw VaultError.invalidBackup }
        return bytes
    }
    public func limitingDuplicates(_ selections: Set<ReviewItemID>) -> Set<ReviewItemID> {
        Set(matches.compactMap { group in
            guard !group.hasLocal else { return nil }
            return group.copies.first { selections.contains($0.id) }?.id
        })
    }

    /// A skipped copy of a selected or local snap still contributes memberships
    /// and protections. Never count copies of an entirely deselected group.
    private func forEachSkippedCopy(_ selected: Set<ReviewItemID>, visit: (ReviewItemID) -> Void) {
        for group in matches where group.hasLocal || group.copies.contains(where: { selected.contains($0.id) }) {
            for copy in group.copies where !copy.local && !selected.contains(copy.id) {
                visit(copy.id)
            }
        }
    }

    /// The review controls can count copies without allocating a second set.
    public func skippedDuplicateCount(for selected: Set<ReviewItemID>) -> Int {
        var count = 0
        forEachSkippedCopy(selected) { _ in count += 1 }
        return count
    }

    func importSelection(_ selected: Set<ReviewItemID>, skipDuplicates: Bool) throws
        -> (total: Int, merged: Set<ReviewItemID>) {
        let incoming = self.incoming
        guard !selected.isEmpty, selected.isSubset(of: incoming),
              !skipDuplicates || selected == limitingDuplicates(selected) else { throw VaultError.invalidBackup }
        guard skipDuplicates else { return (incoming.count, []) }
        var skipped = Set<ReviewItemID>()
        forEachSkippedCopy(selected) { skipped.insert($0) }
        return (incoming.count, skipped)
    }
}
