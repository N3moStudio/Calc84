import XCTest
@testable import CalcCore

final class LibraryToolsTests: XCTestCase {
    private var directory: URL!
    private let secret = "a sufficiently long recovery password"
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    private func library(_ name: String = UUID().uuidString) throws -> VaultRepository {
        let repo = VaultRepository(root: directory.appendingPathComponent(name))
        try repo.create(password: secret); return repo
    }
    private func item(_ repo: VaultRepository, data: String = "original bytes") throws -> VaultItem {
        try repo.add(data: Data(data.utf8), name: "IMG_1234.jpg", contentType: "public.jpeg")
    }
    private func restored(_ repo: VaultRepository) throws -> VaultRepository {
        let file = directory.appendingPathComponent(UUID().uuidString + ".c84backup")
        try repo.exportBackup(to: file)
        let result = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
        try result.restore(from: file, password: secret); return result
    }
    func testBatchChangesPersistTogetherAndRejectMissingIDsWithoutPartialUpdates() throws {
        let repo = try library(), first = try item(repo, data: "first"), second = try item(repo, data: "second")
        let credential = try repo.credential()
        let before = try Data(contentsOf: repo.root.appendingPathComponent("index.enc"))
        XCTAssertThrowsError(try repo.updateMany(ids: [first.id, UUID()], deleted: true))
        XCTAssertEqual(try Data(contentsOf: repo.root.appendingPathComponent("index.enc")), before)
        XCTAssertTrue(repo.items.allSatisfy { $0.deletedAt == nil })
        try repo.updateMany(ids: [first.id, second.id], album: "Together", deleted: true)
        repo.lock(); try repo.unlock(credential: credential)
        XCTAssertTrue(repo.items.allSatisfy { $0.album == "Together" && $0.deletedAt != nil })
        XCTAssertEqual(repo.items[0].deletedAt, repo.items[1].deletedAt)
        try repo.updateMany(ids: [first.id, second.id], deleted: false)
        let copy = try restored(repo)
        XCTAssertEqual(copy.items.count, 2)
        XCTAssertEqual(try copy.contents(of: first.id), Data("first".utf8))
        XCTAssertEqual(try copy.contents(of: second.id), Data("second".utf8))
        XCTAssertTrue(copy.items.allSatisfy { $0.deletedAt == nil })
    }
    func testBatchRemovalCommitsBeforeDeletingAssetsAndPreservesUnselected() throws {
        let repo = try library(), first = try item(repo, data: "first"), second = try item(repo, data: "second"), keep = try item(repo, data: "keep")
        let credential = try repo.credential()
        try repo.removeMany(ids: [first.id, second.id])
        repo.lock(); try repo.unlock(credential: credential)
        XCTAssertEqual(repo.items.map(\.id), [keep.id])
        XCTAssertEqual(try repo.contents(of: keep.id), Data("keep".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.root.appendingPathComponent(first.id.uuidString + ".enc").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: repo.root.appendingPathComponent(second.id.uuidString + ".enc").path))
        XCTAssertEqual(try restored(repo).items.map(\.id), [keep.id])
    }
    func testBatchRemovalWriteFailurePreservesAllAssetsAndInMemoryItems() throws {
        let repo = try library(), first = try item(repo, data: "first"), second = try item(repo, data: "second")
        let index = repo.root.appendingPathComponent("index.enc")
        let held = repo.root.appendingPathComponent("index-held.enc")
        try FileManager.default.moveItem(at: index, to: held)
        try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: index)
            try? FileManager.default.moveItem(at: held, to: index)
        }
        XCTAssertThrowsError(try repo.removeMany(ids: [first.id, second.id]))
        XCTAssertEqual(Set(repo.items.map(\.id)), [first.id, second.id])
        XCTAssertEqual(try repo.contents(of: first.id), Data("first".utf8))
        XCTAssertEqual(try repo.contents(of: second.id), Data("second".utf8))
    }
    func testOldSingleAlbumJSONStillDecodesAndSearches() throws {
        let repo = try library(), photo = try item(repo)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(photo)) as? [String: Any])
        object["album"] = "Summer"; object.removeValue(forKey: "albums"); object.removeValue(forKey: "tags")
        let legacy = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(legacy.albumNames, ["Summer"])
        XCTAssertTrue(LibraryOrganization.matches(legacy, query: "summer img"))
    }
    func testLegacyAlbumCoverAndMembershipsKeepTheirOrder() throws {
        let repo = try library()
        let items = try (0..<5).map { index -> VaultItem in
            var photo = try item(repo, data: "legacy \(index)")
            photo.album = "A"
            photo.albums = ["A", "B"]
            let encoded = try JSONEncoder().encode(photo)
            XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("albumOrder"))
            return try JSONDecoder().decode(VaultItem.self, from: encoded)
        }
        let legacy = try JSONSerialization.data(withJSONObject: ["pinned": true, "coverID": items[2].id.uuidString])
        let preference = try JSONDecoder().decode(AlbumPreference.self, from: legacy)
        XCTAssertEqual(preference, .init(pinned: true, coverID: items[2].id))
        XCTAssertEqual(preference.coverItems(in: items, album: "A"), [items[2]])
        XCTAssertEqual(AlbumPreference().coverItems(in: items, album: "B"), Array(items.prefix(4)))
    }

    func testAutomaticAlbumCoversRespectBatchOrderAcrossRemovalAndRestore() throws {
        let repo = try library()
        let ids = try (0..<6).map { try item(repo, data: "image \($0)").id }
        func cover(_ album: String, in source: VaultRepository) -> [UUID] {
            let members = source.items.filter { $0.albumNames.contains(album) && $0.deletedAt == nil }
            return AlbumPreference().coverItems(in: members, album: album).map(\.id)
        }
        try repo.organize(ids: [ids[5]], albums: ["A"], tags: [], mode: .add)
        try repo.organize(ids: [ids[3], ids[2]], albums: ["A", "B"], tags: [], mode: .add)
        try repo.organize(ids: Set(ids), albums: ["B", "A"], tags: ["trip"], mode: .add)
        XCTAssertEqual(cover("A", in: repo), [ids[5], ids[2], ids[3], ids[0]])
        XCTAssertEqual(cover("B", in: repo), [ids[2], ids[3], ids[0], ids[1]])
        try repo.organize(ids: [ids[2]], albums: ["A"], tags: [], mode: .remove)
        try repo.organize(ids: [ids[2]], albums: ["A"], tags: [], mode: .add)
        let copy = try restored(repo)
        XCTAssertEqual(cover("A", in: copy), [ids[5], ids[3], ids[0], ids[1]])
        XCTAssertEqual(cover("B", in: copy), [ids[2], ids[3], ids[0], ids[1]])
    }

    func testFourPhotoCoverRemapsProtectedCopiesAndRetainsLocalOrderOnMerge() throws {
        let source = try library(), destination = try library()
        let ids = try (0..<4).map { try item(source, data: "photo \($0)").id }
        let local = try item(destination, data: "already in album")
        let duplicate = try item(destination, data: "photo 3")
        try destination.organize(ids: [local.id], albums: ["A"], tags: [], mode: .add)
        try destination.organize(ids: [duplicate.id], albums: ["Local"], tags: [], mode: .add)
        try source.organize(ids: [ids[3]], albums: ["A"], tags: [], mode: .add)
        try source.organize(ids: Set(ids), albums: ["A"], tags: [], mode: .add)
        try source.setPreviewHidden(ids: [ids[3]], enabled: true)
        try source.setDeletionProtection(ids: [ids[3]], enabled: true)
        let custom = AlbumPreference(pinned: true, collageIDs: [ids[2], ids[3], ids[1], ids[0]])
        try source.setAlbumPreference(custom, name: "A")
        let copy = try restored(source)
        XCTAssertEqual(try copy.albumPreferences()["A"], custom)
        let result = try destination.importBackup(copy, selected: Set(ids))
        XCTAssertEqual(result.skipped, 1)
        let members = result.items.filter { $0.albumNames.contains("A") }
        let automatic = AlbumPreference().coverItems(in: members, album: "A")
        XCTAssertEqual(automatic.prefix(2).map(\.id), [local.id, duplicate.id])
        let remapped = try XCTUnwrap(destination.albumPreferences()["A"])
        let ordered = remapped.coverItems(in: members, album: "A")
        XCTAssertEqual(try ordered.map { try destination.contents(of: $0.id) },
                       [2, 3, 1, 0].map { Data("photo \($0)".utf8) })
        XCTAssertEqual(ordered[1].id, duplicate.id)
        XCTAssertTrue(ordered[1].isPreviewHidden && ordered[1].isDeletionProtected)
        XCTAssertEqual(ordered[1].albumNames, ["Local", "A"])
        try destination.organize(ids: [duplicate.id], albums: ["A"], tags: [], mode: .remove)
        XCTAssertEqual(try destination.albumPreferences()["A"], .init(pinned: true))
        XCTAssertTrue(try destination.contents(of: duplicate.id) == Data("photo 3".utf8))
    }

    func testPartialBackupsDropUnavailableCollagesWithoutLeakingCoverIDs() throws {
        let repo = try library()
        let ids = try (0..<4).map { try item(repo, data: "tile \($0)").id }
        try repo.organize(ids: Set(ids), albums: ["A"], tags: [], mode: .add)
        for invalid in [Array(ids.prefix(3)), [ids[0], ids[0], ids[1], ids[2]], Array(ids.prefix(3)) + [UUID()]] {
            XCTAssertThrowsError(try repo.setAlbumPreference(.init(collageIDs: invalid), name: "A"))
        }
        XCTAssertThrowsError(try repo.setAlbumPreference(.init(coverID: ids[0], collageIDs: ids), name: "A"))
        try repo.setAlbumPreference(.init(pinned: true, collageIDs: ids), name: "A")
        let allowed = Set(ids.prefix(3))
        let partial = try library()
        _ = try partial.importBackup(repo, selected: allowed)
        XCTAssertEqual(try partial.albumPreferences()["A"], .init(pinned: true))
        try repo.setCloudPolicy(.init(selected: allowed, blocked: [ids[3]]), provider: .mega)
        let plan = try repo.cloudPlan(provider: .mega)
        let file = directory.appendingPathComponent("collage.c84backup")
        try CloudBackup.assemble(plan.snapshot, objects: plan.sources, to: file)
        let copy = VaultRepository(root: directory.appendingPathComponent("collage"))
        try copy.restore(from: file, password: secret)
        XCTAssertEqual(Set(copy.items.map(\.id)), allowed)
        XCTAssertEqual(try copy.albumPreferences()["A"], .init(pinned: true))
    }

    func testCustomAlbumOrderPreservesPinsCoversAndEmptyAlbumsThroughRestore() throws {
        let repo = try library(), photo = try item(repo)
        try repo.organize(ids: [photo.id], albums: ["Zoo", "Alpine", "Garden"], tags: [], mode: .add)
        try repo.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "Garden")
        try repo.setAlbumPreference(.init(), name: "Empty", createOnly: true)
        let order = ["Garden", "Zoo", "Empty", "Alpine"]
        try repo.setAlbumOrder(order)
        let copy = try restored(repo)
        let saved = try copy.albumPreferences()
        XCTAssertEqual(LibraryOrganization.orderedAlbums([], preferences: saved), order)
        XCTAssertEqual(LibraryOrganization.orderedAlbums([], preferences: saved, sort: .name),
                       ["Garden", "Alpine", "Empty", "Zoo"])
        XCTAssertEqual(saved["Garden"]?.coverID, photo.id)
        XCTAssertEqual(saved["Garden"]?.pinned, true)
        XCTAssertEqual(saved["Empty"]?.rank, 2)
        try copy.setAlbumPreference(.init(pinned: true), name: "Alpine")
        let edited = try copy.albumPreferences()
        XCTAssertEqual(edited["Alpine"]?.rank, 3)
        XCTAssertEqual(LibraryOrganization.orderedAlbums(["New"], preferences: edited),
                       ["Garden", "Alpine", "Zoo", "Empty", "New"])
        let destination = try library()
        _ = try destination.importBackup(copy, selected: [photo.id])
        let imported = try destination.albumPreferences()
        XCTAssertEqual(imported["Garden"]?.coverID, destination.items.first?.id)
        XCTAssertEqual(imported["Zoo"]?.rank, 1)
        XCTAssertNil(imported["Empty"])
    }

    func testAlbumOrderRejectsStaleOrDuplicateNamesWithoutPartialWrites() throws {
        let repo = try library(), photo = try item(repo)
        try repo.organize(ids: [photo.id], albums: ["Travel", "Garden"], tags: [], mode: .add)
        try repo.setAlbumOrder(["Travel", "Garden"])
        let saved = try repo.albumPreferences()
        let file = repo.root.appendingPathComponent("index.enc")
        let index = try Data(contentsOf: file)
        for invalid in [["Garden"], ["Garden", "Garden"], ["Garden", "Other"]] {
            XCTAssertThrowsError(try repo.setAlbumOrder(invalid))
        }
        XCTAssertEqual(try repo.albumPreferences(), saved)
        XCTAssertEqual(try Data(contentsOf: file), index)
        repo.lock()
        XCTAssertThrowsError(try repo.setAlbumOrder(["Garden", "Travel"]))
    }

    func testEncryptedFoldersRenameMoveOutDeleteAndRestoreWithoutChangingContents() throws {
        let repo = try library(), photo = try item(repo)
        try repo.organize(ids: [photo.id], albums: ["Garden", "Coast"], tags: [], mode: .add)
        try repo.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "Garden")
        try repo.setPreviewHidden(ids: [photo.id], enabled: true)
        let original = repo.items
        try repo.changeFolder(.create("Trips"))
        let id = try XCTUnwrap(repo.albumDirectory().folders.first?.id)
        try repo.changeFolder(.move(["Garden", "Coast"], to: id))
        try repo.changeFolder(.rename(id, "Private Summer Trips"))
        try repo.changeFolder(.move(["Coast"], to: nil))
        let copy = try restored(repo)
        let directory = try copy.albumDirectory()
        XCTAssertEqual(directory.folders.first?.name, "Private Summer Trips")
        XCTAssertEqual(directory.folderID(for: "Garden"), id)
        XCTAssertNil(directory.folderID(for: "Coast"))
        let encrypted = try Data(contentsOf: copy.root.appendingPathComponent("index.enc"))
        XCTAssertNil(encrypted.range(of: Data("Private Summer Trips".utf8)))
        XCTAssertThrowsError(try copy.changeFolder(.create("  private summer trips  ")))
        XCTAssertThrowsError(try copy.changeFolder(.move(["Coast", "Gone"], to: id)))
        XCTAssertThrowsError(try copy.changeFolder(.move(["Coast"], to: UUID())))
        XCTAssertEqual(try copy.albumDirectory(), directory)
        try copy.changeFolder(.delete(id))
        XCTAssertTrue(try copy.albumDirectory().folders.isEmpty)
        XCTAssertNil(try copy.albumDirectory().folderID(for: "Garden"))
        XCTAssertEqual(copy.items, original)
        XCTAssertEqual(try copy.albumPreferences()["Garden"], .init(pinned: true, coverID: photo.id))
    }

    func testFreshSetupKeepsEmptyFoldersAndRemapsNestedAlbumCovers() throws {
        let source = try library(), photo = try item(source)
        try source.organize(ids: [photo.id], albums: ["Garden"], tags: [], mode: .add)
        try source.setAlbumPreference(.init(coverID: photo.id), name: "Garden")
        try source.setAlbumPreference(.init(), name: "Future", createOnly: true)
        try source.changeFolder(.create("Family"))
        try source.changeFolder(.create("Empty"))
        let id = try XCTUnwrap(source.albumDirectory().folders.first?.id)
        try source.changeFolder(.move(["Garden", "Future"], to: id))
        let file = directory.appendingPathComponent("folders.c84backup")
        try source.exportBackup(to: file)
        let destination = VaultRepository(root: directory.appendingPathComponent("fresh"))
        try destination.initializeFromBackups([.init(url: file, recovery: secret)], recovery: VaultCode.generateRecovery())
        let restored = try destination.albumDirectory()
        XCTAssertEqual(restored, try source.albumDirectory())
        XCTAssertEqual(restored.folderID(for: "Future"), id)
        XCTAssertNotEqual(destination.items.first?.id, photo.id)
        XCTAssertEqual(try destination.albumPreferences()["Garden"]?.coverID, destination.items.first?.id)
    }

    func testFolderProjectionOmitsUnselectedAndEmptyFoldersAndMergesMatchingNames() throws {
        let source = try library(), allowed = try item(source, data: "shown"), denied = try item(source, data: "denied")
        try source.organize(ids: [allowed.id], albums: ["Travel"], tags: [], mode: .add)
        try source.organize(ids: [denied.id], albums: ["Private"], tags: [], mode: .add)
        for name in ["Family", "Private Folder", "Empty Folder"] { try source.changeFolder(.create(name)) }
        let folders = try source.albumDirectory().folders
        try source.changeFolder(.move(["Travel"], to: folders[0].id))
        try source.changeFolder(.move(["Private"], to: folders[1].id))
        let destination = try library()
        try destination.changeFolder(.create("Family"))
        let local = try XCTUnwrap(destination.albumDirectory().folders.first)
        _ = try destination.importBackup(source, selected: [allowed.id])
        XCTAssertEqual(try destination.albumDirectory().folders, [local])
        XCTAssertEqual(try destination.albumDirectory().folderID(for: "Travel"), local.id)
        try source.setCloudPolicy(.init(selected: [allowed.id], blocked: [denied.id]), provider: .mega)
        let plan = try source.cloudPlan(provider: .mega)
        let file = directory.appendingPathComponent("folder-subset.c84backup")
        try CloudBackup.assemble(plan.snapshot, objects: plan.sources, to: file)
        let copy = VaultRepository(root: directory.appendingPathComponent("subset-folder"))
        try copy.restore(from: file, password: secret)
        let projected = try copy.albumDirectory()
        XCTAssertEqual(projected.folders.map(\.name), ["Family"])
        XCTAssertEqual(Set(projected.entries.keys), ["Travel"])
        XCTAssertEqual(projected.folderID(for: "Travel"), folders[0].id)
    }

    func testDateSortingSeparatesCreationAndModificationAndPinsStayFirst() throws {
        var directory = AlbumDirectory()
        directory.touch(["Z"], now: Date(timeIntervalSinceReferenceDate: 1))
        directory.touch(["A"], now: Date(timeIntervalSinceReferenceDate: 2))
        directory.touch(["Z"], now: Date(timeIntervalSinceReferenceDate: 3))
        let preferences = ["Pinned": AlbumPreference(pinned: true)]
        XCTAssertEqual(LibraryOrganization.orderedAlbums(["A", "Z"], preferences: preferences, sort: .created,
                                                         directory: directory), ["Pinned", "A", "Z"])
        XCTAssertEqual(LibraryOrganization.orderedAlbums(["A", "Z"], preferences: preferences, sort: .modified,
                                                         directory: directory), ["Pinned", "Z", "A"])
    }

    func testMembershipChangesNeverDuplicateOrRewriteMedia() throws {
        let repo = try library(), photo = try item(repo)
        let original = try Data(contentsOf: repo.root.appendingPathComponent(photo.id.uuidString + ".enc"))
        try repo.organize(ids: [photo.id], albums: ["Travel", "Favorites", " Travel "], tags: ["receipt", "été"], mode: .add)
        let credential = try repo.credential(); repo.lock(); try repo.unlock(credential: credential)
        let updated = try XCTUnwrap(repo.items.first)
        XCTAssertEqual(updated.albumNames, ["Travel", "Favorites"]); XCTAssertEqual(updated.album, "Travel")
        XCTAssertEqual(updated.tags, ["receipt", "été"]); XCTAssertEqual(repo.items.count, 1)
        XCTAssertEqual(try Data(contentsOf: repo.root.appendingPathComponent(photo.id.uuidString + ".enc")), original)
        XCTAssertTrue(LibraryOrganization.matches(updated, query: "receipt travel"))
        XCTAssertTrue(LibraryOrganization.matches(updated, query: "ETE receipt"))
        XCTAssertTrue(LibraryOrganization.matches(updated, query: "total 14", recognizedText: "Total $14"))
        XCTAssertFalse(LibraryOrganization.matches(updated, query: "missing"))
    }
    func testRemovingMembershipClearsOnlyItsCoverAndEnforcesLimitsAtomically() throws {
        let repo = try library(), photo = try item(repo)
        try repo.organize(ids: [photo.id], albums: ["A", "B"], tags: ["keep"], mode: .add)
        try repo.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "A")
        try repo.organize(ids: [photo.id], albums: ["A"], tags: [], mode: .remove)
        XCTAssertEqual(repo.items[0].albumNames, ["B"]); XCTAssertEqual(repo.items[0].album, "B")
        XCTAssertNil(try repo.albumPreferences()["A"]?.coverID)
        XCTAssertEqual(try repo.albumPreferences()["A"]?.pinned, true)
        XCTAssertThrowsError(try repo.organize(ids: [photo.id], albums: (0..<25).map { "Album\($0)" }, tags: [], mode: .add))
        XCTAssertEqual(repo.items[0].albumNames, ["B"]); XCTAssertEqual(repo.items[0].tags, ["keep"])
    }
    func testOrganizationRoundTripAndSearchIndexStaysLocal() throws {
        let repo = try library(), photo = try item(repo)
        try repo.organize(ids: [photo.id], albums: ["Travel", "2026"], tags: ["ticket"], mode: .add)
        try repo.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "Travel")
        try repo.setAlbumPreference(.init(), name: " Garden ", createOnly: true)
        let saved = try repo.albumPreferences()
        XCTAssertEqual(saved["Garden"], AlbumPreference())
        for name in ["Garden", " Travel ", "2026", "  ", String(repeating: "x", count: 101)] {
            XCTAssertThrowsError(try repo.setAlbumPreference(.init(), name: name, createOnly: true))
        }
        XCTAssertEqual(try repo.albumPreferences(), saved)
        var index = PrivateSearchIndex(); index.enabled = true; index.entries[photo.id] = "CONFIDENTIAL OCR SENTENCE"
        try repo.saveSearchIndex(index)
        XCTAssertEqual(try repo.searchIndex(), index)
        let ciphertext = try Data(contentsOf: repo.root.appendingPathComponent("search.enc"))
        XCTAssertNil(ciphertext.range(of: Data("CONFIDENTIAL OCR SENTENCE".utf8)))
        let copy = try restored(repo)
        XCTAssertEqual(copy.items[0].albumNames, ["Travel", "2026"])
        XCTAssertEqual(copy.items[0].tags, ["ticket"])
        XCTAssertEqual(try copy.albumPreferences()["Travel"], .init(pinned: true, coverID: photo.id))
        XCTAssertEqual(try copy.albumPreferences()["Garden"], AlbumPreference())
        XCTAssertFalse(try copy.searchIndex().enabled)
    }
    func testImportRemapsCoversAndMergesDuplicateOrganization() throws {
        let source = try library(), destination = try library()
        let original = try item(source), existing = try item(destination)
        try source.organize(ids: [original.id], albums: ["Trip", "Receipts"], tags: ["source"], mode: .add)
        try source.setAlbumPreference(.init(pinned: true, coverID: original.id), name: "Trip")
        try source.setAlbumPreference(.init(), name: "Empty", createOnly: true)
        try destination.organize(ids: [existing.id], albums: ["Local"], tags: ["destination"], mode: .add)
        let result = try destination.importBackup(source, selected: [original.id])
        XCTAssertEqual(result.skipped, 1); XCTAssertEqual(result.added, 0)
        XCTAssertEqual(result.items[0].albumNames, ["Local", "Trip", "Receipts"])
        XCTAssertEqual(result.items[0].tags, ["destination", "source"])
        XCTAssertEqual(try destination.albumPreferences()["Trip"]?.coverID, existing.id)
        XCTAssertNil(try destination.albumPreferences()["Empty"])
        XCTAssertEqual(try restored(destination).items.count, 1)
    }
    func testNewImportedItemKeepsMembershipsAndCoverUsesNewID() throws {
        let source = try library(), destination = try library(), original = try item(source)
        try source.organize(ids: [original.id], albums: ["A", "B"], tags: ["tag"], mode: .add)
        try source.setAlbumPreference(.init(pinned: true, coverID: original.id), name: "B")
        let withheld = try item(source, data: "withheld")
        try source.organize(ids: [withheld.id], albums: ["Withheld"], tags: [], mode: .add)
        try source.setAlbumPreference(.init(pinned: true), name: "Withheld")
        try source.setAlbumPreference(.init(), name: "Empty", createOnly: true)
        let result = try destination.importBackup(source, selected: [original.id])
        XCTAssertEqual(result.items.count, 1)
        XCTAssertNotEqual(result.items[0].id, original.id)
        XCTAssertEqual(result.items[0].albumNames, ["A", "B"])
        XCTAssertEqual(try destination.albumPreferences()["B"]?.coverID, result.items[0].id)
        XCTAssertEqual(Set(try destination.albumPreferences().keys), ["B"])
    }
    func testCloudProjectionDoesNotLeakExcludedAlbumOrCoverOrSearch() throws {
        let repo = try library(), allowed = try item(repo, data: "allowed"), denied = try item(repo, data: "denied")
        try repo.organize(ids: [allowed.id, denied.id], albums: ["Shared"], tags: [], mode: .add)
        try repo.organize(ids: [denied.id], albums: ["Secret"], tags: ["secret tag"], mode: .add)
        try repo.setAlbumPreference(.init(pinned: true, coverID: denied.id), name: "Shared")
        try repo.setAlbumPreference(.init(pinned: true, coverID: denied.id), name: "Secret")
        try repo.setAlbumPreference(.init(), name: "Empty", createOnly: true)
        try repo.setCloudPolicy(.init(selected: [allowed.id], blocked: [denied.id]), provider: .mega)
        let plan = try repo.cloudPlan(provider: .mega)
        let file = directory.appendingPathComponent("subset.c84backup")
        try CloudBackup.assemble(plan.snapshot, objects: plan.sources, to: file)
        let copy = VaultRepository(root: directory.appendingPathComponent("subset"))
        try copy.restore(from: file, password: secret)
        XCTAssertEqual(copy.items.map(\.id), [allowed.id])
        XCTAssertEqual(Set(try copy.albumPreferences().keys), ["Shared"])
        XCTAssertNil(try copy.albumPreferences()["Shared"]?.coverID)
        XCTAssertTrue(try copy.searchIndex().entries.isEmpty)
    }
    func testSearchIndexAuthenticationBoundsPruningAndDisable() throws {
        let repo = try library(), photo = try item(repo)
        var index = PrivateSearchIndex(); index.enabled = true; index.entries[photo.id] = "hello"
        index.entries[UUID()] = "not a library item"
        try repo.saveSearchIndex(index)
        XCTAssertEqual(try repo.searchIndex().entries.count, 1)
        try repo.update(id: photo.id, deleted: true)
        XCTAssertTrue(try repo.searchIndex().entries.isEmpty)
        try repo.update(id: photo.id, deleted: false)
        index.entries[photo.id] = String(repeating: "x", count: 4097)
        XCTAssertThrowsError(try repo.saveSearchIndex(index))
        let url = repo.root.appendingPathComponent("search.enc")
        var data = try Data(contentsOf: url); data[data.count - 1] ^= 1; try data.write(to: url)
        XCTAssertThrowsError(try repo.searchIndex())
        try repo.saveSearchIndex(.init())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(try repo.searchIndex().enabled)
        XCTAssertLessThanOrEqual(PrivateSearchIndex.bounded(String(repeating: "📷", count: 4000)).utf8.count, 4096)
    }
    func testBackupReviewDistinguishesLiveMotionAndExcludesDeletedSourceItems() throws {
        let repo = try library()
        let a = try item(repo), b = try item(repo), deleted = try item(repo)
        try repo.update(id: deleted.id, deleted: true)
        let liveA = try item(repo), liveB = try item(repo)
        let motionA = try repo.add(data: Data("motion one".utf8), name: "one.mov", contentType: "com.apple.quicktime-movie")
        let motionB = try repo.add(data: Data("motion two".utf8), name: "two.mov", contentType: "com.apple.quicktime-movie")
        try repo.associate(primary: liveA.id, companion: motionA.id, thumbnail: nil)
        try repo.associate(primary: liveB.id, companion: motionB.id, thumbnail: nil)
        let destination = try library()
        let input = ReviewSource(id: UUID(), root: repo.root, credential: try repo.credential())
        let result = try destination.review([input])
        XCTAssertEqual(result.matches.count, 3)
        XCTAssertEqual(Set(result.incoming.map(\.item)), [a.id, b.id, liveA.id, liveB.id])
        let pair = try XCTUnwrap(result.matches.first { $0.copies.count == 2 })
        XCTAssertEqual(Set(pair.copies.map(\.item.id)), [a.id, b.id])
        XCTAssertEqual(result.suggested.count, 3)
        XCTAssertTrue(destination.items.isEmpty)
        XCTAssertEqual(repo.items.count, 7)
    }
    func testSearchCiphertextCannotBeOpenedByAnotherLibrary() throws {
        let source = try library(), destination = try library(), photo = try item(source)
        var index = PrivateSearchIndex(); index.enabled = true; index.entries[photo.id] = "private words"
        try source.saveSearchIndex(index)
        try FileManager.default.copyItem(at: source.root.appendingPathComponent("search.enc"), to: destination.root.appendingPathComponent("search.enc"))
        XCTAssertThrowsError(try destination.searchIndex())
        source.lock(); XCTAssertThrowsError(try source.searchIndex())
    }
    func testCoverMustBelongToAlbumAndDeletingItKeepsAlbumPinned() throws {
        let repo = try library(), photo = try item(repo)
        XCTAssertThrowsError(try repo.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "Other"))
        XCTAssertTrue(try repo.albumPreferences().isEmpty)
        try repo.organize(ids: [photo.id], albums: ["A"], tags: [], mode: .add)
        try repo.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "A")
        try repo.remove(id: photo.id)
        XCTAssertEqual(try repo.albumPreferences()["A"], .init(pinned: true, coverID: nil))
        XCTAssertEqual(try restored(repo).albumPreferences()["A"]?.pinned, true)
    }
    func testStagedPhotoBudgetCountsOnlyPendingWritesIncludingMotionAndPreview() throws {
        let movie = 4_302_307_451
        let margin = Int64(2 * VaultLimits.manifestBytes + PhotoImportQueue.maximumBytes)
        let videoBytes = try StorageBudget.stagedPhoto(primary: movie)
        XCTAssertEqual(videoBytes, Int64(VaultStream.encryptedSize(movie)) + margin)
        let live = try StorageBudget.stagedPhoto(primary: 7_213, motion: movie, thumbnail: 18_324)
        XCTAssertEqual(live - videoBytes, Int64(VaultStream.encryptedSize(7_213) + VaultStream.encryptedSize(18_324)))
        let required = StorageBudget.required(sourceBytes: live, copies: 1)
        XCTAssertEqual(required, live + StorageBudget.reserve)
        XCTAssertLessThan(required, Int64(movie) + 80 * 1024 * 1024)
        XCTAssertThrowsError(try StorageBudget.stagedPhoto(primary: 0))
        XCTAssertThrowsError(try StorageBudget.stagedPhoto(primary: Int.max))
        XCTAssertThrowsError(try StorageBudget.stagedPhoto(primary: 1, motion: 0))
        XCTAssertThrowsError(try StorageBudget.stagedPhoto(primary: 1, motion: Int.max))
        XCTAssertThrowsError(try StorageBudget.stagedPhoto(primary: 1, thumbnail: Int.max))
    }

    func testStorageCountsResourcesOnceAndDetectsIndexSize() throws {
        let repo = try library(), photo = try item(repo)
        let motion = try repo.add(data: Data(repeating: 4, count: 250), name: "motion", contentType: "public.movie")
        try repo.associate(primary: photo.id, companion: motion.id, thumbnail: nil)
        let report = try repo.storageReport()
        let forecast = CloudStorageForecast(items: repo.items, report: report, policy: .init(mode: .automatic),
                                            receipt: nil, libraryID: UUID())
        let originalBytes = try XCTUnwrap(report.resourceBytes[photo.id])
        let motionBytes = try XCTUnwrap(report.resourceBytes[motion.id])
        XCTAssertEqual(forecast.eligibleCount, 1)
        XCTAssertEqual(forecast.pendingBytes, originalBytes + motionBytes)
        XCTAssertGreaterThan(report.encryptedBytes, forecast.pendingBytes)
        XCTAssertEqual(report.searchBytes, 0)
        XCTAssertEqual(StorageBudget.required(sourceBytes: Int64.max, copies: 3), Int64.max)
        XCTAssertEqual(StorageBudget.required(sourceBytes: -1, copies: 3), StorageBudget.reserve)
    }
    func testRecoveryEvidenceOnlyMatchesTheExactSourceAndSnapshot() {
        let record = RecoveryCheck(source: "Files", snapshotID: "digest-a", items: 42)
        XCTAssertTrue(record.matchesFiles(digest: "digest-a"))
        XCTAssertFalse(record.matchesFiles(digest: "digest-b"))
        XCTAssertFalse(RecoveryCheck(source: "MEGA", snapshotID: "digest-a", items: 42).matchesFiles(digest: "digest-a"))
        XCTAssertFalse(record.matchesFiles(digest: ""))
        let a = UUID(), b = UUID()
        XCTAssertEqual(BackupCoverage.pending(eligible: [a, b], saved: [a], changed: false, sameLibrary: true), 1)
        XCTAssertEqual(BackupCoverage.pending(eligible: [a, b], saved: [a, b], changed: true, sameLibrary: true), 2)
        XCTAssertEqual(BackupCoverage.pending(eligible: [a, b], saved: [a, b], changed: false, sameLibrary: false), 2)
    }
    func testCloudRecoveryEvidenceRequiresProviderSnapshotAndCatalogDigest() throws {
        let snapshotID = UUID()
        let original = CloudBackup.catalogSHA256(Data("catalog-a".utf8))
        let other = CloudBackup.catalogSHA256(Data("catalog-b".utf8))
        let record = RecoveryCheck(source: "MEGA", snapshotID: snapshotID.uuidString, catalogSHA256: original, items: 42)
        let legacyData = try JSONSerialization.data(withJSONObject: [
            ["source": "MEGA", "snapshotID": snapshotID.uuidString, "checked": 0, "items": 42],
            ["source": "Files", "snapshotID": "files-digest", "checked": 0, "items": 42]
        ])
        let legacy = try JSONDecoder().decode([RecoveryCheck].self, from: legacyData)
        var receipt = CloudReceipt()
        receipt.snapshotID = snapshotID
        XCTAssertFalse(record.matchesCloud(provider: .mega, receipt: receipt))
        XCTAssertFalse(legacy[0].matchesCloud(provider: .mega, receipt: receipt))
        XCTAssertTrue(legacy[1].matchesFiles(digest: "files-digest"))

        receipt.catalogSHA256 = original
        XCTAssertTrue(record.matchesCloud(provider: .mega, receipt: receipt))
        XCTAssertFalse(legacy[0].matchesCloud(provider: .mega, receipt: receipt))
        XCTAssertFalse(record.matchesCloud(provider: .koofr, receipt: receipt))
        let historical = RecoveryCheck(source: "Retired", snapshotID: snapshotID.uuidString, catalogSHA256: original, items: 42)
        for provider in CloudProvider.allCases {
            XCTAssertFalse(historical.matchesCloud(provider: provider, receipt: receipt))
        }
        receipt.catalogSHA256 = other
        XCTAssertFalse(record.matchesCloud(provider: .mega, receipt: receipt))
        receipt.catalogSHA256 = original
        receipt.snapshotID = UUID()
        XCTAssertFalse(record.matchesCloud(provider: .mega, receipt: receipt))
    }
    func testWallpaperEditClampsInvalidValuesAndSourceBoundaries() throws {
        var edit = WallpaperEdit(); edit.start = 100; edit.duration = 100; edit.still = 60
        let bounded = try XCTUnwrap(edit.normalized(sourceDuration: 12))
        XCTAssertEqual(bounded.start, 11.5); XCTAssertEqual(bounded.duration, 0.5); XCTAssertLessThan(bounded.still, bounded.duration)
        edit.start = .nan; edit.duration = .infinity; edit.still = -.infinity; edit.horizontal = 4; edit.vertical = -2
        let clean = try XCTUnwrap(edit.normalized(sourceDuration: 60))
        XCTAssertEqual(clean.start, 0); XCTAssertEqual(clean.duration, 30); XCTAssertEqual(clean.still, 0)
        XCTAssertEqual(clean.horizontal, 1); XCTAssertEqual(clean.vertical, 0)
        XCTAssertNil(edit.normalized(sourceDuration: .nan)); XCTAssertNil(edit.normalized(sourceDuration: 0))
    }
    func testWallpaperCropAnchorsNeverRevealBlankEdges() {
        var edit = WallpaperEdit()
        for x in [0.0, 0.5, 1.0] {
            for y in [0.0, 0.5, 1.0] {
                edit.horizontal = x; edit.vertical = y
                for dimensions in [(1920.0, 1080.0), (1080.0, 1920.0)] {
                    let crop = WallpaperCrop.layout(sourceWidth: dimensions.0, sourceHeight: dimensions.1, width: 390, height: 844, edit: edit)
                    XCTAssertLessThanOrEqual(crop.x, 0); XCTAssertLessThanOrEqual(crop.y, 0)
                    XCTAssertGreaterThanOrEqual(crop.width + crop.x, 390 - 0.001)
                    XCTAssertGreaterThanOrEqual(crop.height + crop.y, 844 - 0.001)
                }
            }
        }
    }
}
