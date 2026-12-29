import XCTest
import SwiftUI
import CalcCore
@testable import Calc84

@MainActor
final class UtilityOrderEditorTests: XCTestCase {
    private func item(id: UUID = UUID(), movie: Bool = false, hidden: Bool = true,
                      deleted: Bool = false) throws -> VaultItem {
        var fields: [String: Any] = [
            "id": id.uuidString, "name": movie ? "Private.mov" : "Private.jpg",
            "contentType": movie ? "com.apple.quicktime-movie" : "public.jpeg",
            "previewHidden": hidden, "added": 123, "byteCount": 12
        ]
        if deleted { fields["deletedAt"] = 456 }
        return try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    func testHiddenRowsKeepAnonymousNumbersWhenMoved() throws {
        let photo = try item()
        let video = try item(movie: true)
        var draft = UtilityOrderEditor.Draft(collection: .hidden, items: [photo, video])
        draft.move(from: 1, to: 0)
        XCTAssertEqual(draft.ids, [video.id, photo.id])
        XCTAssertEqual(draft.order.compactMap { draft.placeholder(at: $0) }, ["Hidden video 2", "Hidden photo 1"])
        XCTAssertTrue(draft.matches([video, try item(hidden: false), photo]))
        XCTAssertFalse(draft.matches([photo, video, try item()]))
        XCTAssertFalse(draft.matches([photo, photo]))
        XCTAssertFalse(draft.matches([photo, try item(id: video.id, movie: true, deleted: true)]))
    }

    func testHandleUsesFinalDestinationBothWaysAndRejectsStaleRows() throws {
        let photos = try (0..<4).map { _ in try item() }
        var draft = UtilityOrderEditor.Draft(collection: .hidden, items: photos)
        draft.move(from: 0, to: 3)
        XCTAssertEqual(draft.order, [1, 2, 3, 0])
        draft.move(from: 3, to: 1)
        draft.move(from: 4, to: 0)
        draft.move(from: 1, to: -1)
        draft.move(from: 0, to: 4)
        XCTAssertEqual(draft.order, [1, 0, 2, 3])
        XCTAssertEqual(draft.ids, [photos[1].id, photos[0].id, photos[2].id, photos[3].id])
    }

    func testDeletedItemsRejectStaleVisibilityAndMembership() throws {
        let hidden = try item(deleted: true)
        let visible = try item(hidden: false, deleted: true)
        let draft = UtilityOrderEditor.Draft(collection: .recentlyDeleted, items: [visible, hidden])
        XCTAssertNil(draft.placeholder(at: 0))
        XCTAssertEqual(draft.placeholder(at: 1), "Hidden photo 2")
        XCTAssertTrue(draft.matches([hidden, visible, try item()]))
        XCTAssertFalse(draft.matches([hidden, try item(id: visible.id, deleted: true)]))
        XCTAssertFalse(draft.matches([visible, try item(id: hidden.id)]))
        XCTAssertFalse(draft.matches([hidden]))
    }

    func testSeparateOrderingPreferencesSurviveReopeningWithoutChangingLibraryOrBackup() async throws {
        let suite = "UtilityOrderTests." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        prefs.set("captured", forKey: "libraryDateSource")
        prefs.set(true, forKey: "libraryNewestFirst")
        let engine = VaultEngine(root: root)
        let password = VaultCode.generateRecovery()
        _ = try await engine.create(password: password)
        var ids: [UUID] = []
        for i in 0..<4 {
            let next = try await engine.add(data: Data([UInt8(i)]), name: "\(i).jpg", contentType: "public.jpeg")
            ids.append(try XCTUnwrap(next.first?.id))
        }
        _ = try await engine.setPreviewHidden(ids: Set(ids.prefix(2)), enabled: true)
        let vault = VaultModel(engine: engine, privacyNotifications: NotificationCenter())
        vault.items = try await engine.updateMany(ids: Set(ids.suffix(2)), deleted: true)
        vault.unlocked = true
        defer { vault.lock() }
        let hidden = UtilityOrder(.hidden, defaults: prefs)
        let deleted = UtilityOrder(.recentlyDeleted, defaults: prefs)
        await hidden.load(from: vault)
        await deleted.load(from: vault)
        hidden.selectDate(.imported)
        hidden.setNewestFirst(false)
        XCTAssertEqual(deleted.source, .captured)
        XCTAssertTrue(deleted.newestFirst)
        let hiddenIDs = [ids[1], ids[0]], deletedIDs = [ids[3], ids[2]]
        // Feed the same anonymous indices and final destination as UIKit.
        // The fixture photos are visually identical in the UI walkthrough.
        let originals = try ids.prefix(2).map { id in try XCTUnwrap(vault.items.first { $0.id == id }) }
        var draft = UtilityOrderEditor.Draft(collection: .hidden, items: originals)
        let initial = draft.order
        let moved = try XCTUnwrap(draft.move(from: 1, to: 0, displayed: initial))
        XCTAssertEqual(moved, [1, 0])
        XCTAssertNil(draft.move(from: 1, to: 0, displayed: initial))
        XCTAssertEqual(draft.ids, hiddenIDs)
        let savedHidden = await hidden.save(draft.ids, in: vault)
        let savedDeleted = await deleted.save(deletedIDs, in: vault)
        XCTAssertTrue(savedHidden && savedDeleted)
        let orderFolder = root.appendingPathComponent("local-orders", isDirectory: true)
        let attributes = try orderFolder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(attributes.isExcludedFromBackup, true)
        deleted.selectDate(.captured)
        XCTAssertNil(deleted.manualOrder)
        let fresh = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = UtilityOrder(.hidden, defaults: fresh)
        let trash = UtilityOrder(.recentlyDeleted, defaults: fresh)
        await reopened.load(from: vault)
        await trash.load(from: vault)
        XCTAssertEqual(reopened.manualOrder, hiddenIDs)
        XCTAssertEqual(reopened.source, .imported)
        XCTAssertFalse(reopened.newestFirst)
        XCTAssertNil(trash.manualOrder)
        XCTAssertTrue(trash.restorePrevious())
        XCTAssertEqual(trash.manualOrder, deletedIDs)
        trash.setNewestFirst(false)
        XCTAssertNil(trash.manualOrder)
        XCTAssertEqual(trash.criterion, "captured")
        XCTAssertTrue(trash.restorePrevious())
        XCTAssertEqual(fresh.string(forKey: "libraryDateSource"), "captured")
        XCTAssertTrue(fresh.bool(forKey: "libraryNewestFirst"))
        let settings = String(describing: fresh.persistentDomain(forName: suite))
        XCTAssertTrue(ids.allSatisfy { !settings.contains($0.uuidString) })
        let store = LibraryContentStore()
        var query = LibraryQuery(filter: "Recently Deleted", search: "", dateSource: .captured, newestFirst: true)
        query.manualOrder = deletedIDs
        store.update(items: vault.items, query: query)
        let custom = try XCTUnwrap(store.sections.first)
        XCTAssertEqual(custom.items.map(\.id), deletedIDs)
        XCTAssertNil(LibraryOverviewMonth(custom))
        XCTAssertEqual(LibraryOverviewMonth.scrubberLabel(custom, item: 0), "Custom Order")
        query.filter = "All"
        store.update(items: vault.items, query: query)
        XCTAssertFalse(store.sections.contains(where: \.isCustomOrder))
        XCTAssertEqual(Set(store.visible.map(\.id)), Set(hiddenIDs))
    }
}
