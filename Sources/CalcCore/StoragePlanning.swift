import Foundation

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
