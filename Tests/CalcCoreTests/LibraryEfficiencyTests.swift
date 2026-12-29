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

    func testManualGridOrderCrossesMonthsAndPreservesNewAndRemainingItems() {
        let first = item(added: now.addingTimeInterval(-8_000_000))
        let last = item(added: now)
        let middle = item(added: now.addingTimeInterval(-4_000_000))
        let added = item(added: now.addingTimeInterval(4_000_000))
        let items = [first, last, middle, added]
        let manual = [middle.id, first.id, UUID(), middle.id]
        for newest in [false, true] {
            let arranged = LibraryPresentation.sections(items, source: .imported, newestFirst: newest, manualOrder: manual)
            XCTAssertEqual(arranged.count, 1)
            XCTAssertEqual(arranged.first?.isCustomOrder, true)
            XCTAssertEqual(arranged.first?.items, [middle, first] + (newest ? [added, last] : [last, added]))
            let byDate = LibraryPresentation.sections(items, source: .imported, newestFirst: newest)
            XCTAssertEqual(byDate.count, 4)
            XCTAssertTrue(byDate.allSatisfy { !$0.isCustomOrder })
            XCTAssertEqual(byDate.flatMap(\.items), newest ? [added, last, middle, first] : [first, middle, last, added])
        }
        XCTAssertTrue(LibraryPresentation.sections([], source: .captured, newestFirst: true, manualOrder: manual).isEmpty)
    }

    func testCalendarSectionsRespectMidnightDSTAndUUIDTieOrder() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let boundary = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 4, day: 1)))
        let march = try XCTUnwrap(calendar.date(from: DateComponents(year: 2024, month: 3, day: 1)))
        let a = item(added: boundary), b = item(added: boundary), c = item(added: boundary.addingTimeInterval(-1))
        let d = item(added: march)
        let ties = [a, b].sorted { $0.id.uuidString < $1.id.uuidString }
        for descending in [false, true] {
            let groups = LibraryPresentation.sections([c, ties[1], d, ties[0]], source: .imported,
                                                      newestFirst: descending, calendar: calendar)
            XCTAssertEqual(groups.map(\.date), descending ? [boundary, march] : [march, boundary])
            XCTAssertEqual(groups.map(\.items), descending ? [ties, [c, d]] : [[d, c], ties])
        }
    }

    func testOCRLimitKeepsWholeGraphemesAndPrunesUnavailableItems() {
        let prefix = String(repeating: "x", count: PrivateSearchIndex.textBytes - 4)
        XCTAssertEqual(PrivateSearchIndex.bounded(prefix + "📷tail"), prefix + "📷")
        XCTAssertEqual(PrivateSearchIndex.bounded(prefix + "👩🏽‍🚀tail"), prefix)
        let photo = item()
        var hidden = item(), deleted = item(), pending = item()
        hidden.previewHidden = true
        deleted.deletedAt = now
        pending.pendingImport = true
        var index = PrivateSearchIndex()
        index.enabled = true
        let original = [hidden, deleted, pending, photo]
        for value in original { index.entries[value.id] = "text" }
        index.prune(items: original)
        XCTAssertEqual(index.entries, [photo.id: "text"])
        index.prune(items: [])
        XCTAssertTrue(index.entries.isEmpty)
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

    func testFilesMembershipHandlesOlderImportsAndClockChangesWithoutNaggingForMetadataEdits() {
        let saved = now.addingTimeInterval(-8 * 86400)
        let existing = item(added: saved.addingTimeInterval(50))
        let newlyImported = item(added: saved.addingTimeInterval(-500))
        func due(_ items: [VaultItem], protected: Set<UUID> = [], date: Date? = nil) -> Bool {
            LibraryEfficiency.needsReminder(enabled: true, unlocked: true, items: items,
                changed: true, now: now, lastBackup: date ?? saved, snoozedUntil: nil,
                savedIDs: [existing.id], protectedIDs: protected)
        }
        XCTAssertFalse(due([existing]))
        XCTAssertTrue(due([existing, newlyImported]))
        XCTAssertFalse(due([existing, newlyImported], protected: [newlyImported.id]))
        XCTAssertFalse(due([existing, newlyImported], date: now))
        XCTAssertFalse(due([existing, newlyImported], date: now.addingTimeInterval(3600)))
        var removed = newlyImported
        removed.deletedAt = now
        XCTAssertFalse(due([existing, removed]))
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
