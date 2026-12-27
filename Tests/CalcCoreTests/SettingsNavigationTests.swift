import XCTest
@testable import CalcCore

final class SettingsNavigationTests: XCTestCase {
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
