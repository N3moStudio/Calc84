import Foundation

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
    public var local: Bool { id.source == nil }
}

public struct ReviewMatch: Identifiable, Sendable {
    public let id: String
    public var copies: [ReviewCopy]
    public var date: Date { copies[0].item.chronologicalDate }
    public var hasLocal: Bool { copies.contains(where: \.local) }
}

public struct ImportReview: Sendable {
    public let matches: [ReviewMatch]
    let sources: [ReviewSource]
    let sourceRevisions: [UUID: Data]
    let destination: UUID
    let revision: Data
    public var suggested: Set<ReviewItemID> {
        Set(matches.compactMap { $0.hasLocal ? nil : $0.copies.first?.id })
    }
    public var incoming: Set<ReviewItemID> {
        Set(matches.flatMap { $0.copies.filter { !$0.local }.map(\.id) })
    }
    public func limitingDuplicates(_ selections: Set<ReviewItemID>) -> Set<ReviewItemID> {
        Set(matches.compactMap { group in
            guard !group.hasLocal else { return nil }
            return group.copies.first { selections.contains($0.id) }?.id
        })
    }
}
