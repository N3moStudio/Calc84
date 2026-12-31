import XCTest
@testable import Calc84

final class CollectionUtilityTests: XCTestCase {
    func testStandardOrderAndNoRetiredRoutes() {
        let order = CollectionUtility.restored("")
        XCTAssertEqual(order.map(\.title), [
            "Favorites", "Hidden", "Recently Deleted", "Captured by Me",
            "Unprotected", "Videos", "Screenshots", "On This Day"
        ])
        XCTAssertEqual(Set(order.map(\.route)), Set(LibrarySmartAlbum.allCases.map(\.route) + [
            "Favorites", "Hidden", "Recently Deleted"
        ]))
        XCTAssertEqual(order.count, Set(order.map(\.id)).count)
    }

    func testReopenAndResetOrderWithNoMediaData() throws {
        let suite = "Calc84.UtilityOrder." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        var reordered = CollectionUtility.standard
        reordered.swapAt(0, 4)
        prefs.set(CollectionUtility.encoded(reordered), forKey: CollectionUtility.orderKey)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        let encoded = try XCTUnwrap(reopened.string(forKey: CollectionUtility.orderKey))
        XCTAssertEqual(CollectionUtility.restored(encoded), reordered)
        XCTAssertEqual(Set(encoded.split(separator: ",").map(String.init)), Set(reordered.map(\.id)))
        let reset = CollectionUtility.encoded(CollectionUtility.standard)
        XCTAssertTrue(reset.isEmpty)
        XCTAssertEqual(CollectionUtility.restored(reset), CollectionUtility.standard)
    }

    func testUnknownDuplicateAndMissingUtilitiesAreReconciled() {
        let result = CollectionUtility.restored("large,videos,hidden,documents,duplicates,videos,missing")
        XCTAssertEqual(Array(result.prefix(2)), [.smart(.videos), .hidden])
        XCTAssertEqual(result.count, CollectionUtility.standard.count)
        XCTAssertEqual(Set(result), Set(CollectionUtility.standard))
    }

    func testLockedGroupsNeverPublishTotalsAndMissingDataStaysBlank() {
        let counts: [LibrarySmartAlbum: Int] = [.videos: 3, .unprotected: 7]
        for utility in [CollectionUtility.hidden, .deleted] {
            XCTAssertTrue(utility.locked)
            XCTAssertNil(utility.count(favorites: 4, smart: counts))
        }
        XCTAssertEqual(CollectionUtility.favorites.count(favorites: 4, smart: counts), 4)
        XCTAssertEqual(CollectionUtility.smart(.videos).count(favorites: 4, smart: counts), 3)
        XCTAssertEqual(CollectionUtility.smart(.unprotected).count(favorites: 4, smart: counts), 7)
        XCTAssertEqual(CollectionUtility.smart(.capturedByMe).count(favorites: 4, smart: counts), 0)
        XCTAssertNil(CollectionUtility.smart(.videos).count(favorites: 4, smart: nil))
    }
}
