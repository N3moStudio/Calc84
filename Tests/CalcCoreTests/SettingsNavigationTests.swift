import XCTest
@testable import CalcCore

final class SettingsNavigationTests: XCTestCase {
    func testLibraryReselectionStepsBackOneFilterAtATime() {
        var navigation = LibraryTabNavigation()
        navigation.libraryFilter = "Photos"
        navigation.libraryFilter = "Videos"
        navigation.libraryFilter = "Videos"
        XCTAssertEqual(navigation.libraryFilter, "Videos")
        navigation.select(.library)
        XCTAssertEqual(navigation.libraryFilter, "Photos")
        navigation.select(.library)
        XCTAssertEqual(navigation.libraryFilter, "All")
        navigation.select(.library)
        XCTAssertEqual(navigation, LibraryTabNavigation())
    }

    func testDoneInSearchReturnsToExactOrigin() {
        var navigation = LibraryTabNavigation()
        navigation.libraryFilter = "Videos"
        navigation.select(.search)
        navigation.select(.search)
        navigation.finishSearch()
        XCTAssertEqual(navigation.selected, .library)
        XCTAssertEqual(navigation.libraryFilter, "Videos")
        navigation.openAlbum("album:Coast")
        navigation.select(.search)
        navigation.finishSearch()
        XCTAssertEqual(navigation.selected, .albums)
        XCTAssertEqual(navigation.albumPath, ["album:Coast"])
        navigation.finishSearch()
        XCTAssertEqual(navigation.albumPath, ["album:Coast"])
    }

    func testExplicitAllClearsHistoryAndSessionsAreIndependent() {
        var navigation = LibraryTabNavigation()
        navigation.libraryFilter = "Favorites"
        navigation.libraryFilter = "Not in an Album"
        XCTAssertEqual(LibraryTabNavigation().libraryFilter, "All")
        navigation.libraryFilter = "All"
        navigation.libraryFilter = "Photos"
        navigation.select(.library)
        XCTAssertEqual(navigation, LibraryTabNavigation())
    }

    func testReturningToLibraryAndSelectingPreserveFilterHistory() {
        var navigation = LibraryTabNavigation()
        navigation.libraryFilter = "Photos"
        navigation.libraryFilter = "Videos"
        navigation.libraryFilter = "Photos"
        navigation.openAlbum("album:Garden")
        navigation.select(.library)
        navigation.select(.search)
        navigation.select(.search)
        navigation.select(.library)
        navigation.select(.library, selecting: true)
        XCTAssertEqual(navigation.libraryFilter, "Photos")
        for expected in ["Videos", "Photos", "All"] {
            navigation.select(.library)
            XCTAssertEqual(navigation.libraryFilter, expected)
        }
        XCTAssertEqual(navigation.albumPath, ["album:Garden"])
    }

    func testLibraryReselectionClearsOnlyItsOwnFilter() {
        for filter in ["Photos", "Videos", "Favorites", "Not in an Album"] {
            var navigation = LibraryTabNavigation()
            XCTAssertEqual(navigation.libraryFilter, "All")
            navigation.libraryFilter = filter
            navigation.openAlbum("Recently Deleted")
            navigation.select(.search)
            navigation.select(.search)
            navigation.select(.library)
            XCTAssertEqual(navigation.libraryFilter, filter)
            navigation.select(.library)
            XCTAssertEqual(navigation.libraryFilter, "All")
            XCTAssertEqual(navigation.albumPath, ["Recently Deleted"])
            navigation.select(.albums)
            XCTAssertEqual(navigation.albumPath, ["Recently Deleted"])
        }
    }

    func testTabTapsDoNotResetAnActiveSelection() {
        var navigation = LibraryTabNavigation()
        navigation.libraryFilter = "Videos"
        navigation.select(.library, selecting: true)
        navigation.select(.albums, selecting: true)
        XCTAssertEqual(navigation.selected, .library)
        XCTAssertEqual(navigation.libraryFilter, "Videos")
        navigation.openAlbum("album:Garden")
        navigation.select(.albums, selecting: true)
        XCTAssertEqual(navigation.albumPath, ["album:Garden"])
        navigation.select(.albums)
        XCTAssertTrue(navigation.albumPath.isEmpty)
        XCTAssertEqual(navigation.libraryFilter, "Videos")
    }

    func testCollectionsRetainsNestedAlbumOnSwitchAndResetsOnReselection() {
        XCTAssertEqual(LibraryTab.allCases.map(\.rawValue), ["Library", "Collections", "Search"])
        var navigation = LibraryTabNavigation()
        navigation.libraryFilter = "Photos"
        navigation.select(.albums)
        navigation.allAlbums = true
        navigation.openAlbum("album:Garden")
        navigation.select(.search)
        navigation.select(.albums)
        XCTAssertTrue(navigation.allAlbums)
        XCTAssertEqual(navigation.albumPath, ["album:Garden"])
        navigation.select(.albums, selecting: true)
        XCTAssertTrue(navigation.allAlbums)
        navigation.select(.albums)
        XCTAssertFalse(navigation.allAlbums)
        XCTAssertTrue(navigation.albumPath.isEmpty)
        XCTAssertEqual(navigation.libraryFilter, "Photos")
    }

    func testAlbumRouteSurvivesTabChangesAndReselectPopsIt() {
        var navigation = LibraryTabNavigation()
        navigation.openAlbum("Recently Deleted")
        XCTAssertEqual(navigation.selected, .albums)
        navigation.select(.library)
        XCTAssertEqual(navigation.albumPath, ["Recently Deleted"])
        navigation.select(.albums)
        XCTAssertEqual(navigation.albumPath, ["Recently Deleted"])
        navigation.select(.albums)
        XCTAssertTrue(navigation.albumPath.isEmpty)
    }

    func testDefaultPreferencesPreserveOptOuts() throws {
        let name = "Calc84-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(AppPreferences.reminders(in: defaults))
        XCTAssertTrue(AppPreferences.cellular(in: defaults))
        defaults.set(false, forKey: AppPreferences.remindersKey)
        defaults.set(false, forKey: AppPreferences.cellularKey)
        AppPreferences.register(in: defaults)
        XCTAssertFalse(AppPreferences.reminders(in: defaults))
        XCTAssertFalse(AppPreferences.cellular(in: defaults))
    }
}
