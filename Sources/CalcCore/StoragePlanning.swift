import Foundation

/// The engine authenticates originals and Live Photo motion before returning
/// groups. Never use name, capture date, size, or a thumbnail to infer a match.
public struct DuplicateReview: Sendable {
    public struct Match: Identifiable, Sendable {
        public let id: UUID
        public let copies: [VaultItem]
        public let possibleSavings: Int64
        // Showing even a visible duplicate here identifies a covered original.
        // This only applies in Exact Copies, never to the stored record.
        public let coversPreviews: Bool
        public var overviewSavings: Int64? { coversPreviews ? nil : possibleSavings }
    }

    public let groups: [Match]
    public let possibleSavings: Int64
    private let sizes: [UUID: Int64]
    private let coveredIDs: Set<UUID>
    public var overviewSavings: Int64? { coveredIDs.isEmpty ? possibleSavings : nil }

    public func overviewSavings(for selection: Set<UUID>) -> Int64? {
        selection.isDisjoint(with: coveredIDs) ? savings(for: selection) : nil
    }

    public init(groups: [DuplicateGroup], items: [VaultItem], report: LibraryStorageReport) throws {
        let active = try Self.activeItems(in: items)
        var sizes: [UUID: Int64] = [:]
        var matches: [Match] = []
        for group in groups {
            guard group.ids.count > 1 else { throw VaultError.changed }
            var copies: [VaultItem] = []
            var total: Int64 = 0, smallest = Int64.max
            var protectedBytes: Int64 = 0
            for id in group.ids {
                guard let item = active[id], sizes[id] == nil else { throw VaultError.changed }
                let ids = [item.id, item.companionID, item.thumbnailID].compactMap { $0 }
                guard ids.allSatisfy({ report.resourceBytes[$0] != nil }) else { throw VaultError.missing }
                let bytes = report.bytes(for: item)
                sizes[id] = bytes
                if item.isDeletionProtected { protectedBytes += bytes }
                total += bytes
                smallest = min(bytes, smallest)
                copies.append(item)
            }
            // Keep at least one copy. Preview lengths can differ even when
            // the underlying originals are identical.
            let savings = total - (copies.contains(where: \.isDeletionProtected) ? protectedBytes : smallest)
            matches.append(.init(id: group.id, copies: copies, possibleSavings: savings,
                                 coversPreviews: copies.contains(where: \.isPreviewHidden)))
        }
        self.coveredIDs = Set(matches.filter(\.coversPreviews).flatMap { $0.copies.map(\.id) })
        // Do not disclose even the relative size of a hidden group by ordering it.
        self.groups = matches.sorted { ($0.overviewSavings ?? -1) > ($1.overviewSavings ?? -1) }
        self.possibleSavings = matches.reduce(0) { $0 + $1.possibleSavings }
        self.sizes = sizes
    }

    public func savings(for selection: Set<UUID>) -> Int64 {
        selection.reduce(0) { $0 + (sizes[$1] ?? 0) }
    }

    private static func activeItems(in items: [VaultItem]) throws -> [UUID: VaultItem] {
        // A retained copy must never depend on a resource belonging to a copy
        // that could subsequently be purged from Recently Deleted.
        var resources = Set<UUID>()
        var active: [UUID: VaultItem] = [:]
        for item in items where item.visible {
            for id in [item.id, item.companionID, item.thumbnailID].compactMap({ $0 }) {
                guard resources.insert(id).inserted else { throw VaultError.invalidBackup }
            }
            if item.deletedAt == nil { active[item.id] = item }
        }
        return active
    }

    /// Reject stale confirmations and selections that would remove the last
    /// active copy. The caller uses only the reversible Recently Deleted path.
    public func itemsToMove(_ selection: Set<UUID>, current: [VaultItem]) throws -> [VaultItem] {
        let active = try Self.activeItems(in: current)
        var chosen: [VaultItem] = []
        for group in groups {
            let subset = group.copies.filter { selection.contains($0.id) }
            if subset.isEmpty { continue }
            guard !subset.contains(where: \.isDeletionProtected) else { throw DeletionProtectionError.protectedItem }
            guard subset.count < group.copies.count,
                  group.copies.allSatisfy({ active[$0.id] == $0 }) else { throw VaultError.changed }
            chosen.append(contentsOf: subset)
        }
        guard chosen.count == selection.count else { throw VaultError.changed }
        return chosen
    }
}

/// A local estimate, never a live quota or an assertion about remote state.
/// Count the current selection against the latest matching completed receipt.
public struct CloudStorageForecast: Sendable {
    public let pendingBytes: Int64
    public let recentBytes: Int64
    public let eligibleCount: Int
    public let missingCount: Int

    public init(items: [VaultItem], report: LibraryStorageReport, policy: CloudBackupPolicy,
                receipt: CloudReceipt?, libraryID: UUID?, now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        let covered: Set<UUID>
        if let receipt, receipt.matches(libraryID: libraryID), receipt.saved != nil, receipt.snapshotID != nil {
            covered = receipt.itemIDs
        } else {
            covered = []
        }
        var pending = Set<UUID>(), recent = Set<UUID>()
        var eligible = 0, missing = 0
        for item in items where policy.includes(item) {
            eligible += 1
            let ids = [item.id, item.companionID, item.thumbnailID].compactMap { $0 }
            if ids.contains(where: { report.resourceBytes[$0] == nil }) {
                missing += 1
                continue
            }
            if !covered.contains(item.id) { pending.formUnion(ids) }
            // Capture dates may predate this library by many years.
            if item.added > cutoff && item.added <= now { recent.formUnion(ids) }
        }
        pendingBytes = pending.reduce(0) { $0 + (report.resourceBytes[$1] ?? 0) }
        recentBytes = recent.reduce(0) { $0 + (report.resourceBytes[$1] ?? 0) }
        eligibleCount = eligible
        missingCount = missing
    }

    public enum Estimate: Equatable, Sendable {
        case incomplete
        case shortfall(Int64)
        case full
        case noRecentActivity
        case days(Double)
    }

    public func estimate(freeBytes: Int64) -> Estimate {
        guard missingCount == 0, freeBytes >= 0 else { return .incomplete }
        if pendingBytes > freeBytes { return .shortfall(pendingBytes - freeBytes) }
        if pendingBytes == freeBytes { return .full }
        guard recentBytes > 0 else { return .noRecentActivity }
        return .days(30 * Double(freeBytes - pendingBytes) / Double(recentBytes))
    }

    /// Quotas are entered in decimal GB. Reject grouping separators and
    /// exponents instead of interpreting ambiguous text as extra free space.
    public static func bytes(fromGB input: String, locale: Locale = .current) -> Int64? {
        let separator = locale.decimalSeparator ?? "."
        let number = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = number.components(separatedBy: separator)
        guard parts.count <= 2, number.utf8.count <= 24,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              parts.contains(where: { !$0.isEmpty }) else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard fraction.count <= 9 else { return nil }
        return Int64(parts[0] + fraction + String(repeating: "0", count: 9 - fraction.count))
    }
}
