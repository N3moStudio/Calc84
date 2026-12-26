import XCTest
import UIKit
import CalcCore
@testable import Calc84

@MainActor
final class MemoryGridTests: XCTestCase {
    func testImportInsertsIntoExistingMonthAndAddsNewMonth() throws {
        let oldest = try item(added: 0)
        let newest = try item(added: 20)
        let between = try item(added: 10)
        let nextMonth = try item(added: 40 * 86400)
        let before = sections([oldest, newest])
        let after = sections([oldest, newest, between, nextMonth])

        let update = try XCTUnwrap(MemoryGridInsertions(from: before, to: after))
        XCTAssertEqual(update.sections, IndexSet(integer: 0))
        XCTAssertEqual(update.items, [IndexPath(item: 1, section: 1)])
    }

    func testRemovalEditAndReorderFallBackToReload() throws {
        let oldest = try item(added: 0)
        let newest = try item(added: 20)
        let before = sections([oldest, newest])
        var renamed = oldest
        renamed.name = "Renamed"

        XCTAssertNil(MemoryGridInsertions(from: before, to: sections([newest])))
        XCTAssertNil(MemoryGridInsertions(from: before, to: sections([renamed, newest])))
        XCTAssertNil(MemoryGridInsertions(from: before, to: sections([oldest, newest], newestFirst: false)))
    }

    func testFirstImportInsertsSectionsWithoutDuplicateItemInsertions() throws {
        let initial = sections([try item(added: 0), try item(added: 40 * 86400)])
        let update = try XCTUnwrap(MemoryGridInsertions(from: [], to: initial))
        XCTAssertEqual(update.sections, IndexSet(integersIn: 0..<2))
        XCTAssertTrue(update.items.isEmpty)
    }

    func testFilePlaceholderIsBoundedAndPrivacyClearRemovesContent() throws {
        let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: 110, height: 177))
        let engine = VaultEngine(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        cell.configure(try item(added: 0), engine: engine, cache: NSCache<NSUUID, UIImage>())
        cell.layoutIfNeeded()

        let photo = try XCTUnwrap(cell.transitionView as? UIImageView)
        XCTAssertNil(photo.image)
        let placeholder = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UIImageView }
            .first { !$0.isHidden && $0.image != nil })
        XCTAssertLessThanOrEqual(placeholder.frame.width, 32)
        XCTAssertLessThanOrEqual(placeholder.frame.height, 32)
        XCTAssertEqual(placeholder.center.x, cell.bounds.midX, accuracy: 0.5)
        XCTAssertEqual(placeholder.center.y, cell.bounds.midY, accuracy: 0.5)
        XCTAssertEqual(placeholder.contentMode, .scaleAspectFit)

        cell.clear()
        XCTAssertNil(cell.itemID)
        XCTAssertNil(cell.accessibilityLabel)
        XCTAssertNil(photo.image)
        XCTAssertTrue(placeholder.isHidden)
        XCTAssertNil(placeholder.image)
    }

    func testHiddenPreviewRejectsCachedPixelsTransitionAndStaleResults() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let pixels = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 30)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        }
        let items = try await engine.add(data: XCTUnwrap(pixels.pngData()), name: "fixture.png", contentType: "public.png")
        let item = try XCTUnwrap(items.first)
        let vault = VaultModel(engine: engine)
        vault.items = items; vault.unlocked = true
        let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: 100, height: 160))
        let cache = NSCache<NSUUID, UIImage>()
        cache.setObject(pixels, forKey: item.id as NSUUID)
        cell.configure(item, engine: engine, cache: cache, vault: vault)
        let displayed = try XCTUnwrap(cell.transitionView as? UIImageView)
        XCTAssertNotNil(displayed.image)
        let pending = MemoryCell(frame: cell.frame)
        pending.configure(item, engine: engine, cache: NSCache<NSUUID, UIImage>(), vault: vault)
        vault.items = try await engine.setPreviewHidden(ids: [item.id], enabled: true)
        let hidden = try XCTUnwrap(vault.items.first)
        // Before any grouped grid reload, both the cached and decoding cells
        // must reject the previous transition source.
        cell.prepareTransition(pixels)
        XCTAssertNil(displayed.image)
        XCTAssertNil(cache.object(forKey: item.id as NSUUID))
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertTrue(pending.transitionView is HiddenCoverView)
        XCTAssertEqual(cell.accessibilityLabel, "Hidden photo")
        cache.setObject(pixels, forKey: item.id as NSUUID)
        cell.configure(hidden, engine: engine, cache: cache, vault: vault)
        cell.prepareTransition(pixels)
        XCTAssertNil(cache.object(forKey: item.id as NSUUID))
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertEqual(cell.accessibilityLabel, "Hidden photo")
        let store = MediaPreviewStore()
        store.focus(0, items: [hidden], vault: vault)
        XCTAssertNil(store.activeID)
        XCTAssertNil(store.asset(for: hidden).operation)
        store.focus(0, items: [hidden], vault: vault, approved: RevealVisit(itemID: hidden.id, generation: UUID()))
        XCTAssertNil(store.activeID)
        store.focus(0, items: [hidden], vault: vault, approved: RevealVisit(itemID: UUID(), generation: vault.generation))
        XCTAssertNil(store.activeID)
        let visit = RevealVisit(itemID: hidden.id, generation: vault.generation)
        store.focus(0, items: [hidden], vault: vault, approved: visit)
        let asset = store.asset(for: hidden)
        await asset.operation?.value
        XCTAssertNotNil(asset.image)
        XCTAssertNil(store.image(for: hidden.id))
        vault.lock()
        XCTAssertNil(store.activeID)
        XCTAssertNil(asset.image)
        XCTAssertNil(asset.url)
        XCTAssertFalse(asset.revealed)
        XCTAssertTrue(pending.transitionView is HiddenCoverView)
        vault.items = [hidden]; vault.unlocked = true
        store.focus(0, items: [hidden], vault: vault, approved: visit)
        XCTAssertNil(store.activeID)
        XCTAssertNil(store.asset(for: hidden).operation)
        store.clear()
        vault.lock()
        cell.clear()
        cell.prepareTransition(pixels)
        XCTAssertNil(displayed.image)
        XCTAssertNil(cell.accessibilityLabel)
    }

    func testPagingRevokesVisitAndWallpaperRejectsIneligibleSources() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        // Metadata-only fixtures. No decoder or player is required for this policy test.
        let movieItems = try await engine.add(data: Data([1]), name: "fixture.mov", contentType: "com.apple.quicktime-movie")
        var movie = try XCTUnwrap(movieItems.first)
        let vault = VaultModel(engine: engine)
        vault.items = movieItems; vault.unlocked = true
        let ticket = vault.generation
        XCTAssertNotNil(vault.wallpaperItem(movie.id, generation: ticket))
        XCTAssertNil(vault.wallpaperItem(movie.id, generation: UUID()))
        movie.deletedAt = Date()
        vault.items = [movie]
        XCTAssertNil(vault.wallpaperItem(movie.id, generation: ticket))
        _ = try await engine.add(data: Data([2]), name: "fixture.txt", contentType: "public.plain-text")
        vault.items = try await engine.setPreviewHidden(ids: [movie.id], enabled: true)
        let hidden = try XCTUnwrap(vault.items.first { $0.id == movie.id })
        let next = try XCTUnwrap(vault.items.first { $0.id != movie.id })
        XCTAssertNil(vault.wallpaperItem(hidden.id, generation: ticket))
        XCTAssertNil(vault.wallpaperItem(next.id, generation: ticket))
        let store = MediaPreviewStore()
        let pages = [hidden, next]
        store.focus(0, items: pages, vault: vault, approved: RevealVisit(itemID: hidden.id, generation: ticket))
        let asset = store.asset(for: hidden)
        XCTAssertTrue(asset.revealed)
        store.focus(1, items: pages, vault: vault)
        XCTAssertFalse(asset.revealed)
        XCTAssertNil(asset.operation)
        XCTAssertNil(asset.url)
        store.focus(0, items: pages, vault: vault)
        XCTAssertNil(store.activeID)
        XCTAssertFalse(asset.revealed)
        vault.lock()
    }

    private func sections(_ items: [VaultItem], newestFirst: Bool = true) -> [LibrarySection] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return LibraryPresentation.sections(items, source: .imported, newestFirst: newestFirst, calendar: calendar)
    }

    private func item(added: Double) throws -> VaultItem {
        let values: [String: Any] = ["id": UUID().uuidString, "name": "Sample.txt",
                                     "contentType": "public.plain-text", "byteCount": 12, "added": added]
        return try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: values))
    }
}
