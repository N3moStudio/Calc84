import Foundation

public enum LibraryEfficiency {
    public static func allowsOptionalWork(active: Bool, lowPower: Bool, thermallyLimited: Bool) -> Bool {
        active && !lowPower && !thermallyLimited
    }
    /// A saved Files copy starts a cooldown. Its age alone never warrants a
    /// reminder. Use the verified membership even when the device clock or
    /// the original import date predates the save. Older receipts have dates only.
    public static func needsReminder(enabled: Bool, unlocked: Bool, items: [VaultItem], changed: Bool,
                                     now: Date, lastBackup: Date?, snoozedUntil: Date?,
                                     savedIDs: Set<UUID>? = nil,
                                     protectedIDs: @autoclosure () -> Set<UUID>) -> Bool {
        guard enabled, unlocked, !items.isEmpty, changed else { return false }
        if let snoozedUntil, now < snoozedUntil { return false }
        if let lastBackup, now.timeIntervalSince(lastBackup) < 7 * 24 * 60 * 60 { return false }
        let covered = protectedIDs()
        return items.contains { item in
            guard item.visible, item.deletedAt == nil, !covered.contains(item.id) else { return false }
            if lastBackup != nil, let savedIDs { return !savedIDs.contains(item.id) }
            return lastBackup.map { item.added > $0 } ?? true
        }
    }
}
