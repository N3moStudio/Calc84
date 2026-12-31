import XCTest
@testable import CalcCore

final class AlbumDirectoryContentsTests: XCTestCase {
    func testHomeAndFolderListsAreDisjointAndKeepTheChosenOrder() throws {
        var directory = AlbumDirectory()
        let ordered = ["Zoo", "Trip", "Beach", "Empty", "Garden"]
        let names = Set(ordered)
        try directory.apply(.create("Travel"), albums: names)
        try directory.apply(.create("Work"), albums: names)
        let travel = try XCTUnwrap(directory.folders.first?.id)
        let work = try XCTUnwrap(directory.folders.last?.id)
        try directory.apply(.move(["Beach", "Trip"], to: travel), albums: names)
        try directory.apply(.move(["Garden"], to: work), albums: names)
        let reopened = try JSONDecoder().decode(AlbumDirectory.self, from: JSONEncoder().encode(directory))
        let result = reopened.contents(of: ordered)
        XCTAssertEqual(result.root, ["Zoo", "Empty"])
        XCTAssertEqual(result.inFolders[travel], ["Trip", "Beach"])
        XCTAssertEqual(result.inFolders[work], ["Garden"])

        // An album outside this view must not reappear through its folder.
        let subset = reopened.contents(of: ["Garden", "Empty", "Trip"])
        XCTAssertEqual(subset.root, ["Empty"])
        XCTAssertEqual(subset.inFolders[travel], ["Trip"])
        XCTAssertEqual(subset.inFolders[work], ["Garden"])
    }

    func testMovingAnAlbumAndDeletingItsFolderRestoresRootOrderWithoutDuplicates() throws {
        var directory = AlbumDirectory()
        let ordered = ["One", "Two", "Three"]
        let names = Set(ordered)
        try directory.apply(.create("Folder"), albums: names)
        let id = try XCTUnwrap(directory.folders.first?.id)
        XCTAssertEqual(directory.contents(of: ordered).root, ordered)
        try directory.apply(.move(["One", "Three"], to: id), albums: names)
        XCTAssertEqual(directory.contents(of: ordered).root, ["Two"])
        try directory.apply(.move(["One"], to: nil), albums: names)
        XCTAssertEqual(directory.contents(of: ordered).root, ["One", "Two"])
        XCTAssertEqual(directory.contents(of: ordered).inFolders[id], ["Three"])
        try directory.apply(.delete(id), albums: names)
        let restored = directory.contents(of: ordered)
        XCTAssertEqual(restored.root, ordered)
        XCTAssertTrue(restored.inFolders.isEmpty)
    }
}
