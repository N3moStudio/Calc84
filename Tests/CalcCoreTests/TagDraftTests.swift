import XCTest
@testable import CalcCore

final class TagDraftTests: XCTestCase {
    func testTypingReturnAndRepeatedSavedChoice() {
        var draft = TagDraft(tags: ["family", "snow"])
        let saved = ["winter", "lake-trip", "friends"]
        draft.add("winter")
        XCTAssertEqual(draft.suggestions(in: saved), ["lake-trip", "friends"])
        XCTAssertEqual(TagDraft.typing("LAKE "), "lake-")
        draft.input = TagDraft.typing("LAKE  TRIP")
        XCTAssertEqual(draft.input, "lake-trip")
        XCTAssertNil(draft.submit())
        XCTAssertEqual(draft.current, ["family", "snow", "winter", "lake-trip"])
        XCTAssertEqual(draft.suggestions(in: saved), ["friends"])
        draft.input = "Lake Trip"
        XCTAssertEqual(draft.submit(), "lake-trip")
        draft.remove("winter")
        XCTAssertEqual(draft.suggestions(in: saved), ["winter", "friends"])
        draft.input = "Ski Day"
        draft.submit()
        XCTAssertEqual(draft.additions, ["lake-trip", "ski-day"])
        draft.remove("ski-day")
        XCTAssertEqual(draft.suggestions(in: saved, query: "SKI D"), ["ski-day"])
        draft.remove("family")
        XCTAssertEqual(draft.removals, ["family"])
    }

    func testBatchPasteDoesNotSplitExistingCommaAndInvalidEditsStayInDraft() {
        var draft = TagDraft(tags: ["Paris, France"])
        draft.input = "  North Shore, winter, WINTER, north-shore  "
        XCTAssertEqual(draft.proposed, ["Paris, France", "north-shore", "winter"])
        draft.submit()
        draft.input = String(repeating: "A", count: 65)
        draft.submit()
        XCTAssertFalse(draft.canSave)
        XCTAssertEqual(draft.input.count, 65)
        XCTAssertEqual(draft.current.count, 3)
    }

    func testAtomicSwapAtLimitAndReopenWithoutTouchingOtherItems() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = VaultCode.generateRecovery()
        let repo = VaultRepository(root: root)
        try repo.create(password: key)
        let ids = try (0..<3).map { try repo.add(data: Data([UInt8($0)]), name: "test.jpg", contentType: "public.jpeg").id }
        let batch = Set(ids.prefix(2))
        try repo.organize(ids: batch, albums: ["One"], tags: ["winter"], mode: .add)
        try repo.organize(ids: [ids[1]], albums: ["Keep"], tags: (1...31).map { "tag-\($0)" }, mode: .add)
        let original = repo.items
        var edit = OrganizationChanges()
        edit.addTags = ["lake-trip"]
        edit.addAlbums = ["Two"]
        edit.removeAlbums = ["One"]
        XCTAssertThrowsError(try repo.organize(ids: batch, changes: edit, requireUncovered: true))
        XCTAssertEqual(repo.items, original)
        edit.removeTags = ["winter"]
        XCTAssertTrue(try repo.organize(ids: batch, changes: edit, requireUncovered: true))
        repo.lock()
        try repo.unlock(password: key)
        let photos = Dictionary(uniqueKeysWithValues: repo.items.map { ($0.id, $0) })
        XCTAssertEqual(photos[ids[0]]?.albumNames, ["Two"])
        XCTAssertEqual(photos[ids[0]]?.tags, ["lake-trip"])
        XCTAssertEqual(photos[ids[1]]?.albumNames, ["Keep", "Two"])
        XCTAssertEqual(photos[ids[1]]?.tags?.count, 32)
        XCTAssertEqual(photos[ids[2]], original.first { $0.id == ids[2] })
        try repo.setPreviewHidden(ids: [ids[0]], enabled: true)
        let before = repo.items
        edit.removeTags = ["lake-trip"]
        edit.addTags = ["other"]
        XCTAssertThrowsError(try repo.organize(ids: batch, changes: edit, requireUncovered: true))
        XCTAssertEqual(repo.items, before)
    }
}
