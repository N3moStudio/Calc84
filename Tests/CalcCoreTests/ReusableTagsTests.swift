import XCTest
@testable import CalcCore

final class ReusableTagsTests: XCTestCase {
    private func photo(_ tags: [String]? = nil) -> VaultItem {
        VaultItem(id: UUID(), name: "photo.jpg", contentType: "public.jpeg",
                  byteCount: 1, added: .distantPast, tags: tags)
    }

    func testOnlyVisibleActiveOriginalsContributeTagsOrAffectRanking() {
        var hidden = photo(["private", "Beach"])
        hidden.previewHidden = true
        var deleted = photo(["deleted", "Beach"])
        deleted.deletedAt = .distantPast
        var staged = photo(["staged", "Beach"])
        staged.pendingImport = true
        var thumbnail = photo(["thumbnail", "Beach"])
        thumbnail.isThumbnail = true
        var companion = photo(["companion", "Beach"])
        companion.isCompanion = true
        let excluded = [hidden, deleted, staged, thumbnail, companion, photo(), photo([])]
        XCTAssertEqual(LibraryOrganization.reusableTags(in: excluded), [])

        var locked = photo(["Album", "Beach"])
        locked.deletionProtected = true
        locked.thumbnailID = thumbnail.id
        locked.companionID = companion.id
        XCTAssertEqual(LibraryOrganization.reusableTags(in: excluded + [locked]), ["Album", "Beach"])
    }

    func testFrequencyCountsEachOriginalOnceAndBreaksTiesInNaturalOrder() {
        let repeated = photo(["Zoo", "Zoo", "Zoo"])
        let items = [repeated, photo(["Trip 10", "Zebra"]), repeated, photo(["Zebra", "Trip 2"])]
        let expected = ["Zebra", "Trip 2", "Trip 10", "Zoo"]
        XCTAssertEqual(LibraryOrganization.reusableTags(in: items), expected)
        XCTAssertEqual(LibraryOrganization.reusableTags(in: Array(items.reversed())), expected)
    }

    func testCaseAndPunctuationSurviveReuseAcrossMultipleSelections() {
        let tag = "Coast, #2!"
        let source = photo([tag, "coast, #2!"])
        let suggestions = LibraryOrganization.reusableTags(in: [source, photo([tag])])
        XCTAssertEqual(suggestions, [tag, "coast, #2!"])

        let selected = [photo(["Home"]), photo(["coast, #2!", tag]), photo()]
        let chosen = Array(suggestions.prefix(1))
        let added = selected.map {
            LibraryOrganization.applying(chosen, to: $0.tags ?? [], mode: .add, limit: 64)
        }
        XCTAssertEqual(added, [["Home", tag], ["coast, #2!", tag], [tag]])
        let removed = added.map {
            LibraryOrganization.applying(chosen, to: $0, mode: .remove, limit: 64)
        }
        XCTAssertEqual(removed, [["Home"], ["coast, #2!"], []])
    }
}
