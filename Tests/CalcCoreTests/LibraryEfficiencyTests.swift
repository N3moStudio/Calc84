import XCTest
@testable import CalcCore

final class LibraryEfficiencyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testOptionalWorkRequiresActiveNormalPowerAndTemperature() {
        for active in [false, true] {
            for lowPower in [false, true] {
                for hot in [false, true] {
                    let allowed = LibraryEfficiency.allowsOptionalWork(active: active, lowPower: lowPower, thermallyLimited: hot)
                    if active && !lowPower && !hot { XCTAssertTrue(allowed) }
                    else { XCTAssertFalse(allowed) }
                }
            }
        }
    }

    private func item(added: Date? = nil) -> VaultItem {
        VaultItem(id: UUID(), name: "photo.jpg", contentType: "public.jpeg", byteCount: 100, added: added ?? now)
    }

    private func reminder(enabled: Bool = true, unlocked: Bool = true, items: [VaultItem]? = nil,
                          changed: Bool = true, lastBackup: Date? = nil, snooze: Date? = nil,
                          protectedIDs: Set<UUID> = []) -> Bool {
        LibraryEfficiency.needsReminder(enabled: enabled, unlocked: unlocked, items: items ?? [item()],
            changed: changed, now: now, lastBackup: lastBackup, snoozedUntil: snooze, protectedIDs: protectedIDs)
    }

    func testUnbackedChangesCanRemindButOnlyInsideAnOptedInUnlockedLibrary() {
        XCTAssertTrue(reminder())
        XCTAssertFalse(reminder(enabled: false))
        XCTAssertFalse(reminder(unlocked: false))
        XCTAssertFalse(reminder(items: []))
        XCTAssertFalse(reminder(changed: false))
    }

    func testOldBackupAndMetadataChangesAloneStayQuiet() {
        let saved = now.addingTimeInterval(-30 * 24 * 60 * 60)
        var edited = item(added: saved.addingTimeInterval(-1))
        edited.favorite = true
        edited.captured = now
        edited.album = "Weekend"
        let old = [edited, item(added: saved)]
        XCTAssertFalse(reminder(items: old, lastBackup: saved))
        var imported = item()
        imported.captured = .distantPast
        XCTAssertTrue(reminder(items: old + [imported], lastBackup: saved))
        let file = VaultItem(id: UUID(), name: "note.txt", contentType: "public.plain-text", byteCount: 1, added: now)
        XCTAssertTrue(reminder(items: old + [file], lastBackup: saved))
    }

    func testOnlyActiveOriginalsCanTriggerReminder() {
        var thumbnail = item(), companion = item(), pending = item(), trash = item()
        thumbnail.isThumbnail = true
        companion.isCompanion = true
        pending.pendingImport = true
        trash.deletedAt = now
        let inactive = [thumbnail, companion, pending, trash]
        XCTAssertFalse(reminder(items: inactive))
        var hidden = item()
        hidden.previewHidden = true
        hidden.deletionProtected = true
        XCTAssertTrue(reminder(items: inactive + [hidden]))
        XCTAssertFalse(reminder(items: inactive + [hidden], protectedIDs: [hidden.id]))
    }

    func testOnlyNewItemsLackingCheckedCoverageTriggerReminder() {
        let saved = now.addingTimeInterval(-14 * 24 * 60 * 60)
        let old = item(added: saved.addingTimeInterval(-100))
        let first = item(), second = item()
        let items = [old, first, second]
        XCTAssertFalse(reminder(items: items, lastBackup: saved, protectedIDs: [first.id, second.id]))
        XCTAssertTrue(reminder(items: items, lastBackup: saved, protectedIDs: [first.id]))
        XCTAssertFalse(reminder(items: items, protectedIDs: [old.id, first.id, second.id]))
    }

    func testWeeklyThresholdIncludesExactlySevenDays() {
        let week: TimeInterval = 7 * 24 * 60 * 60
        XCTAssertFalse(reminder(lastBackup: now.addingTimeInterval(-week + 1)))
        XCTAssertTrue(reminder(lastBackup: now.addingTimeInterval(-week)))
        XCTAssertTrue(reminder(lastBackup: now.addingTimeInterval(-week - 1)))
        XCTAssertFalse(reminder(changed: false, lastBackup: now.addingTimeInterval(-week * 2)))
    }

    func testSnoozeAppliesEvenWithoutAnyPreviousBackup() {
        XCTAssertFalse(reminder(snooze: now.addingTimeInterval(24 * 60 * 60)))
        XCTAssertFalse(reminder(lastBackup: now.addingTimeInterval(-14 * 24 * 60 * 60), snooze: now.addingTimeInterval(1)))
        XCTAssertTrue(reminder(snooze: now))
        XCTAssertTrue(reminder(snooze: now.addingTimeInterval(-1)))
    }

    func testRecentOrFutureBackupTimestampDoesNotNagAfterClockAdjustment() {
        XCTAssertFalse(reminder(lastBackup: now))
        XCTAssertFalse(reminder(lastBackup: now.addingTimeInterval(60 * 60)))
    }
}
