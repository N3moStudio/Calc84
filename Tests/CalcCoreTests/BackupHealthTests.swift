import XCTest
@testable import CalcCore

final class BackupHealthTests: XCTestCase {
    private let library = UUID()
    private let account = UUID()

    private func item() -> VaultItem {
        VaultItem(id: UUID(), name: "memory.jpg", contentType: "public.jpeg", byteCount: 1024, added: .distantPast)
    }

    private func receipt(_ ids: Set<UUID>) -> CloudReceipt {
        var result = CloudReceipt()
        result.vaultID = library
        result.connectionID = account
        result.snapshotID = UUID()
        result.catalogSHA256 = String(repeating: "b", count: 64)
        result.itemIDs = ids
        result.saved = Date()
        result.needsBackup = false
        return result
    }

    func testEachOriginalAppearsOnceAndHiddenResourcesAreNeverCounted() {
        let kept = item(), waiting = item(), blocked = item(), failed = item()
        var companion = item(), thumbnail = item(), trash = item(), staged = item()
        companion.isCompanion = true
        thumbnail.isThumbnail = true
        trash.deletedAt = Date()
        staged.pendingImport = true
        let items = [kept, waiting, blocked, failed, companion, thumbnail, trash, staged]
        var preferences = CloudPreferences()
        preferences.mega = .init(mode: .automatic, blocked: [blocked.id])
        preferences.koofr = .init(selected: [kept.id, failed.id])
        let first = receipt([kept.id])
        var second = receipt([])
        second.failedItemIDs = [kept.id, failed.id]
        let report = BackupHealth(items: items, libraryID: library, preferences: preferences,
                                  approved: [.mega: account, .koofr: account], receipts: [.mega: first, .koofr: second],
                                  currentFilesCopy: false, automaticFolderPending: false)
        XCTAssertEqual(report.protectedIDs, [kept.id])
        XCTAssertEqual(report.pendingIDs, [waiting.id])
        XCTAssertEqual(report.uncoveredIDs, [blocked.id])
        XCTAssertEqual(report.failedIDs, [failed.id])
        XCTAssertEqual(report.unprotectedIDs, [waiting.id, blocked.id, failed.id])
        XCTAssertEqual(report.failed[.koofr], [kept.id, failed.id])
    }

    func testExcludingAnOriginalCannotRestoreTrustAfterFailedVerification() {
        let failed = item(), saved = item(), other = item()
        var copy = receipt([failed.id, saved.id])
        copy.failedItemIDs = [failed.id]
        var preferences = CloudPreferences()
        preferences.mega.mode = .automatic
        func report(files: Bool = false) -> BackupHealth {
            BackupHealth(items: [failed, saved, other], libraryID: library, preferences: preferences,
                         approved: [.mega: account], receipts: [.mega: copy], currentFilesCopy: files,
                         automaticFolderPending: false)
        }
        XCTAssertEqual(report().failedIDs, [failed.id])
        preferences.mega.blocked = [failed.id, saved.id]
        XCTAssertTrue(report().failedIDs.isEmpty)
        XCTAssertEqual(report().copies[.mega], [saved.id])
        XCTAssertEqual(report().uncoveredIDs, [failed.id])
        XCTAssertEqual(report().protectedIDs, [saved.id])
        XCTAssertEqual(report(files: true).protectedIDs, [failed.id, saved.id, other.id])
        XCTAssertEqual(report(files: true).copies[.mega], [saved.id])
        preferences.mega.blocked.remove(failed.id)
        XCTAssertEqual(report().failedIDs, [failed.id])
    }

    func testOlderReceiptsAndOtherLibrariesDoNotGrantProtection() throws {
        let active = item()
        let valid = receipt([active.id])
        var old = valid
        old.connectionID = nil
        let legacy = try JSONDecoder().decode(CloudReceipt.self, from: JSONEncoder().encode(old))
        func checked(_ candidate: CloudReceipt, _ libraryID: UUID?, _ connection: UUID?) -> Bool {
            let report = BackupHealth(items: [active], libraryID: libraryID, preferences: .init(),
                                      approved: connection.map { [.mega: $0] } ?? [:], receipts: [.mega: candidate],
                                      currentFilesCopy: false, automaticFolderPending: false)
            return report.protectedIDs.contains(active.id)
        }
        XCTAssertTrue(checked(valid, library, account))
        XCTAssertFalse(checked(legacy, library, account))
        XCTAssertFalse(checked(valid, nil, account))
        XCTAssertFalse(checked(valid, library, nil))
        XCTAssertFalse(checked(valid, UUID(), account))
        XCTAssertFalse(checked(valid, library, UUID()))
        var partial = valid
        partial.catalogSHA256 = nil
        XCTAssertFalse(checked(partial, library, account))
    }

    func testRemovalRequiresOneCompleteCurrentSnapshot() {
        let ids: Set<UUID> = [UUID(), UUID()]
        var candidate = receipt(ids)
        func allows(_ review: Set<UUID>) -> Bool {
            BackupHealth.permitsRemoval(ids: review, receipt: candidate, libraryID: library, connectionID: account)
        }
        XCTAssertTrue(allows(ids))
        XCTAssertFalse(allows([]))
        XCTAssertFalse(allows(ids.union([UUID()])))
        candidate.needsBackup = true
        XCTAssertFalse(allows(ids))
        candidate.needsBackup = false
        candidate.failedItemIDs = ids
        XCTAssertFalse(allows(ids))
    }

    func testFiveThousandOriginalsSwitchFromPendingToCheckedFiles() {
        let items = (0..<5_000).map { _ in item() }
        let ids = Set(items.map(\.id))
        func report(current: Bool, libraryID: UUID?) -> BackupHealth {
            BackupHealth(items: items, libraryID: libraryID, preferences: .init(), approved: [:], receipts: [:],
                         currentFilesCopy: current, automaticFolderPending: true)
        }
        XCTAssertEqual(report(current: false, libraryID: library).pendingIDs, ids)
        XCTAssertEqual(report(current: true, libraryID: library).protectedIDs, ids)
        XCTAssertEqual(report(current: true, libraryID: nil).unprotectedIDs, ids)
    }
}
