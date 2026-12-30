import XCTest
@testable import CalcCore

final class BackupOrganizationTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func library(password: String = VaultCode.generateRecovery()) throws -> VaultRepository {
        let repo = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
        try repo.create(password: password)
        return repo
    }

    private func photo(_ number: UInt8, in repo: VaultRepository) throws -> UUID {
        try repo.add(data: Data([number]), name: "\(number).jpg", contentType: "public.jpeg").id
    }

    func testDuplicateCopiesAllResourcesAndPrivacyWithoutChangingTheSource() throws {
        let key = VaultCode.generateRecovery()
        let repo = try library(password: key)
        let image = directory.appendingPathComponent("test.jpg")
        let movie = directory.appendingPathComponent("test.mov")
        try Data([1, 2]).write(to: image)
        try Data(repeating: 3, count: VaultLimits.chunkBytes + 200).write(to: movie)
        let captured = Date(timeIntervalSince1970: 1_530_000_042)
        try repo.addMedia(file: image, name: "test.jpg", contentType: "public.jpeg",
                          details: .init(captured: captured, latitude: 40.29, longitude: -76.65),
                          companion: movie, companionType: "com.apple.quicktime-movie", thumbnail: Data([4, 5]))
        let id = try XCTUnwrap(repo.items.first { $0.visible }?.id)
        try repo.update(id: id, favorite: true)
        try repo.organize(ids: [id], albums: ["Trip", "Garden"], tags: ["Beach", "beach"], mode: .add)
        try repo.setPreviewHidden(ids: [id], enabled: true)
        try repo.setDeletionProtection(ids: [id], enabled: true)
        try repo.setCloudLock(ids: [id], enabled: true)
        let old = try XCTUnwrap(repo.items.first { $0.id == id })
        let newID = try repo.duplicate(old)
        XCTAssertNotEqual(newID, old.id)
        let new = try XCTUnwrap(repo.items.first { $0.id == newID })
        XCTAssertTrue(new.isPreviewHidden && new.isDeletionProtected)
        XCTAssertTrue(new.favorite == true)
        XCTAssertEqual(new.albumNames, old.albumNames)
        XCTAssertGreaterThan(new.order(in: "Trip"), old.order(in: "Trip"))
        XCTAssertEqual(new.tags, old.tags)
        XCTAssertEqual(new.captured, captured)
        XCTAssertEqual(new.latitude, old.latitude)
        XCTAssertEqual(new.longitude, old.longitude)
        XCTAssertGreaterThanOrEqual(new.added, old.added)
        XCTAssertEqual(repo.items.count, 6)
        XCTAssertEqual(repo.items.first { $0.id == id }, old)
        for (a, b) in [(id, newID), (try XCTUnwrap(old.companionID), try XCTUnwrap(new.companionID)),
                       (try XCTUnwrap(old.thumbnailID), try XCTUnwrap(new.thumbnailID))] {
            XCTAssertNotEqual(a, b)
            XCTAssertEqual(try repo.contents(of: a), try repo.contents(of: b))
            XCTAssertThrowsError(try repo.remove(id: b))
        }
        let file = directory.appendingPathComponent("duplicate.calc84backup")
        try repo.exportBackup(to: file)
        let restored = VaultRepository(root: directory.appendingPathComponent("restored"))
        try restored.restore(from: file, password: key)
        for store in [repo, restored] {
            store.lock()
            try store.unlock(password: key)
            let policy = try store.cloudPreferences()
            for provider in CloudProvider.backupProviders {
                XCTAssertEqual(policy[provider].blocked, [id, newID])
            }
            XCTAssertEqual(store.items.filter(\.visible).count, 2)
            XCTAssertTrue(store.items.filter(\.visible).allSatisfy { $0.isPreviewHidden && $0.isDeletionProtected })
        }
    }

    func testDuplicateKeepsPartialCloudBlockAndRejectsStaleOrDeletedSelection() throws {
        let repo = try library()
        let id = try photo(1, in: repo)
        let stale = try XCTUnwrap(repo.items.first)
        try repo.setCloudPolicy(.init(mode: .automatic, blocked: [id]), provider: .mega)
        try repo.setCloudPolicy(.init(mode: .manual, selected: [id]), provider: .koofr)
        try repo.update(id: id, favorite: true)
        XCTAssertThrowsError(try repo.duplicate(stale))
        let newID = try repo.duplicate(XCTUnwrap(repo.items.first))
        let prefs = try repo.cloudPreferences()
        XCTAssertEqual(prefs.mega.blocked, [id, newID])
        XCTAssertEqual(prefs.koofr.selected, [id])
        XCTAssertTrue(prefs.koofr.blocked.isEmpty)
        try repo.update(id: newID, deleted: true)
        let deleted = try XCTUnwrap(repo.items.first { $0.id == newID })
        XCTAssertThrowsError(try repo.duplicate(deleted))
        try repo.remove(id: newID)
        XCTAssertEqual(try repo.contents(of: id), Data([1]))
        repo.lock()
        XCTAssertThrowsError(try repo.duplicate(stale))
    }

    func testDuplicateFailureAfterStagingAnOriginalLeavesNoNewResources() throws {
        let repo = try library()
        let file = directory.appendingPathComponent("frame.jpg")
        try Data([1, 2]).write(to: file)
        try repo.addMedia(file: file, name: "test.jpg", contentType: "public.jpeg", details: .init(),
                          companion: nil, companionType: nil, thumbnail: Data([3]))
        let before = repo.items
        let original = try XCTUnwrap(before.first { $0.visible })
        let thumbnailID = try XCTUnwrap(original.thumbnailID)
        let thumbnailURL = repo.root.appendingPathComponent(thumbnailID.uuidString + ".enc")
        let saved = try Data(contentsOf: thumbnailURL)
        try FileManager.default.removeItem(at: thumbnailURL)
        XCTAssertThrowsError(try repo.duplicate(original))
        try saved.write(to: thumbnailURL)
        XCTAssertEqual(repo.items, before)
        let files = try FileManager.default.contentsOfDirectory(atPath: repo.root.path).filter { $0.hasSuffix(".enc") }
        XCTAssertEqual(Set(files), Set(["index.enc"] + before.map { $0.id.uuidString + ".enc" }))
        XCTAssertEqual(try repo.contents(of: original.id), Data([1, 2]))
    }

    func testDetailsTagEditCommitsOncePersistsAndRestoresWithoutChangingTheOriginal() throws {
        let key = VaultCode.generateRecovery()
        let repo = try library(password: key)
        let id = try photo(1, in: repo)
        try repo.organize(ids: [id], albums: ["Trip"], tags: ["old", "Beach"], mode: .add)
        try repo.setDeletionProtection(ids: [id], enabled: true)
        let before = try XCTUnwrap(repo.items.first)
        let expected = ["Beach", "beach", "coast"]
        XCTAssertTrue(try repo.replaceTags(id: id, expected: ["old", "Beach"], tags: [" Beach ", "beach", "coast", "coast"]))
        XCTAssertTrue(LibraryOrganization.matches(try XCTUnwrap(repo.items.first), query: "coast"))
        XCTAssertFalse(try repo.replaceTags(id: id, expected: expected, tags: expected))
        let url = directory.appendingPathComponent("review.calc84backup")
        try repo.exportBackup(to: url)
        repo.lock()
        XCTAssertThrowsError(try repo.replaceTags(id: id, expected: expected, tags: []))
        try repo.unlock(password: key)
        let restored = VaultRepository(root: directory.appendingPathComponent("restored"))
        try restored.restore(from: url, password: key)
        for library in [repo, restored] {
            let copy = try XCTUnwrap(library.items.first)
            XCTAssertEqual(copy.tags, expected)
            XCTAssertEqual(copy.albumNames, before.albumNames)
            XCTAssertEqual(copy.added, before.added)
            XCTAssertEqual(copy.captured, before.captured)
            XCTAssertTrue(copy.isDeletionProtected)
            XCTAssertEqual(try library.contents(of: copy.id), Data([1]))
            XCTAssertTrue(try library.replaceTags(id: copy.id, expected: expected, tags: []))
            XCTAssertEqual(library.items.first?.tags, [])
        }
    }

    func testDetailsTagEditRejectsStaleHiddenDeletedAndOversizedInputsWithoutPartialChanges() throws {
        let repo = try library()
        let id = try photo(2, in: repo)
        try repo.organize(ids: [id], albums: [], tags: ["original"], mode: .add)
        let before = try XCTUnwrap(repo.items.first)
        for invalid in [["   "], [String(repeating: "x", count: 65)], (0...32).map(String.init)] {
            XCTAssertThrowsError(try repo.replaceTags(id: id, expected: ["original"], tags: invalid))
            XCTAssertEqual(repo.items.first, before)
        }
        XCTAssertThrowsError(try repo.replaceTags(id: id, expected: [], tags: ["stale"]))
        try repo.setPreviewHidden(ids: [id], enabled: true)
        XCTAssertThrowsError(try repo.replaceTags(id: id, expected: ["original"], tags: ["hidden"]))
        try repo.setPreviewHidden(ids: [id], enabled: false)
        try repo.update(id: id, deleted: true)
        XCTAssertThrowsError(try repo.replaceTags(id: id, expected: ["original"], tags: []))
        XCTAssertEqual(repo.items.first?.tags, ["original"])
    }

    private func source(_ repo: VaultRepository) throws -> ReviewSource {
        try ReviewSource(id: UUID(), root: repo.root, credential: repo.credential())
    }

    func testRepeatedAlbumAndTagEditsKeepIndexAndExistingBackupCurrent() throws {
        let vault = try library()
        let left = try photo(1, in: vault), right = try photo(2, in: vault)
        let index = vault.root.appendingPathComponent("index.enc")
        XCTAssertTrue(try vault.organize(ids: [left], albums: ["Coast"], tags: ["winter"], mode: .add))
        try vault.setPreviewHidden(ids: [left], enabled: true)
        let before = try Data(contentsOf: index)
        XCTAssertFalse(try vault.organize(ids: [left], albums: [" Coast "], tags: ["winter"], mode: .add))
        XCTAssertFalse(try vault.organize(ids: [left, right], albums: ["New"], tags: ["spring"], mode: .remove))
        XCTAssertThrowsError(try vault.organize(ids: [left, UUID()], albums: ["Coast"], tags: [], mode: .add))
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertTrue(try vault.organize(ids: [left, right], albums: ["Coast"], tags: ["winter"], mode: .add))
        XCTAssertNotEqual(try Data(contentsOf: index), before)
        for item in vault.items {
            XCTAssertEqual(item.albumNames, ["Coast"])
            XCTAssertEqual(item.tags, ["winter"])
        }
        XCTAssertTrue(try vault.organize(ids: [left, right], albums: [], tags: ["winter"], mode: .remove))
        XCTAssertTrue(vault.items.first { $0.id == left }?.isPreviewHidden == true)
    }

    func testReviewCombinesIncomingFavoritesAndRespectsLocalChoices() throws {
        let incoming = try library(), local = try library()
        let starred = try photo(1, in: incoming)
        try incoming.update(id: starred, favorite: true)
        let plain = try photo(1, in: incoming)
        let alsoStarred = try photo(2, in: incoming)
        try incoming.update(id: alsoStarred, favorite: true)
        let existing = try photo(2, in: local)
        try local.update(id: existing, favorite: false)

        let input = try source(incoming)
        let plan = try local.review([input])
        let chosen = ReviewItemID(source: input.id, item: plain)
        let applied = try local.applyReview(plan, selected: [chosen], skipDuplicates: true)
        XCTAssertEqual(applied.added, 1)
        let credential = try local.credential()
        local.lock()
        try local.unlock(credential: credential)
        XCTAssertEqual(local.items.first { $0.id == existing }?.favorite, false)
        XCTAssertEqual(local.items.first { $0.id != existing }?.favorite, true)

        // Selecting the unstarred copy alone must not import an unselected star.
        let separate = try library()
        let manual = try separate.review([input])
        _ = try separate.applyReview(manual, selected: [chosen], skipDuplicates: false)
        XCTAssertEqual(separate.items.count, 1)
        XCTAssertFalse(separate.items.contains { $0.favorite == true })
    }

    func testFreshSetupPreservesFavoritesAcrossBackupOrderAndCredentials() throws {
        let key = VaultCode.generateRecovery()
        let plain = try library(password: key), starred = try library()
        _ = try photo(1, in: plain)
        let id = try photo(1, in: starred)
        try starred.update(id: id, favorite: true)
        let password = UUID().uuidString
        let first = SetupBackupSource(url: directory.appendingPathComponent("one"), recovery: key)
        let second = SetupBackupSource(url: directory.appendingPathComponent("two"), recovery: password)
        try plain.backupExport().write(to: first.url)
        try starred.backupExport(password: password).write(to: second.url)
        for inputs in [[first, second], [second, first]] {
            let fresh = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
            try fresh.initializeFromBackups(inputs, recovery: VaultCode.generateRecovery())
            XCTAssertEqual(fresh.items.count, 1)
            XCTAssertEqual(fresh.items.first?.favorite, true)
            XCTAssertEqual(try fresh.contents(of: XCTUnwrap(fresh.items.first?.id)), Data([1]))
        }
    }

    func testReviewMapsSingleCoverToLocalMatchAndPreservesProtections() throws {
        let incoming = try library(), local = try library()
        let match = try photo(1, in: incoming), fresh = try photo(2, in: incoming)
        let existing = try photo(1, in: local)
        try local.organize(ids: [existing], albums: ["Local"], tags: ["Mine"], mode: .add)
        try local.setDeletionProtection(ids: [existing], enabled: true)
        try incoming.organize(ids: [match, fresh], albums: ["Garden"], tags: ["coastal"], mode: .add)
        try incoming.setAlbumPreference(.init(pinned: true, coverID: match), name: "Garden")
        try incoming.setPreviewHidden(ids: [match], enabled: true)
        try incoming.setCloudLock(ids: [match], enabled: true)

        let plan = try local.review([source(incoming)])
        let applied = try local.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
        XCTAssertEqual(applied.added, 1)
        XCTAssertEqual(applied.skipped, 1)
        let credential = try local.credential()
        local.lock()
        try local.unlock(credential: credential)
        XCTAssertEqual(try local.albumPreferences()["Garden"], .init(pinned: true, coverID: existing))
        let merged = try XCTUnwrap(local.items.first { $0.id == existing })
        XCTAssertEqual(merged.albumNames, ["Local", "Garden"])
        XCTAssertEqual(merged.tags, ["Mine", "coastal"])
        XCTAssertTrue(merged.isDeletionProtected && merged.isPreviewHidden)
        let policies = try local.cloudPreferences()
        for provider in CloudProvider.backupProviders {
            XCTAssertEqual(policies[provider].blocked, [existing])
            XCTAssertTrue(policies[provider].selected.isEmpty)
        }
    }

    func testReviewRemapsMixedCollageAndAppendsMembershipsInSourceOrder() throws {
        let incoming = try library(), local = try library()
        let ids = try (1...4).map { try photo(UInt8($0), in: incoming) }
        let first = try photo(0, in: local), duplicate = try photo(4, in: local)
        try local.organize(ids: [first], albums: ["Garden"], tags: [], mode: .add)
        // The matched snap was added to Garden before all the new ones.
        try incoming.organize(ids: [ids[3]], albums: ["Garden"], tags: [], mode: .add)
        try incoming.organize(ids: Set(ids), albums: ["Garden"], tags: [], mode: .add)
        let collage = [ids[2], ids[3], ids[1], ids[0]]
        try incoming.setAlbumPreference(.init(pinned: true, collageIDs: collage), name: "Garden")

        let plan = try local.review([source(incoming)])
        let applied = try local.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
        XCTAssertEqual(applied.added, 3)
        XCTAssertEqual(applied.skipped, 1)
        let preference = try XCTUnwrap(local.albumPreferences()["Garden"])
        let mapped = try XCTUnwrap(preference.collageIDs)
        XCTAssertEqual(try mapped.map { try local.contents(of: $0) }, [Data([3]), Data([4]), Data([2]), Data([1])])
        XCTAssertEqual(mapped[1], duplicate)
        XCTAssertTrue(preference.pinned)
        let automatic = AlbumPreference().coverItems(in: local.items, album: "Garden")
        XCTAssertEqual(automatic.prefix(2).map(\.id), [first, duplicate])
    }

    func testReviewKeepsLocalFolderPinCoverAndRankForSameNamedAlbum() throws {
        let incoming = try library(), local = try library()
        let existing = try photo(1, in: local), match = try photo(1, in: incoming)
        let fresh = try photo(2, in: incoming)
        try local.organize(ids: [existing], albums: ["Garden", "Trip"], tags: [], mode: .add)
        try local.setAlbumPreference(.init(pinned: true, coverID: existing), name: "Garden")
        try local.setAlbumOrder(["Trip", "Garden"])
        try local.changeFolder(.create("Home"))
        let folder = try XCTUnwrap(local.albumDirectory().folders.first?.id)
        try local.changeFolder(.move(["Garden"], to: folder))
        let preferences = try local.albumPreferences()
        try incoming.organize(ids: [match, fresh], albums: ["Garden"], tags: ["shared"], mode: .add)
        try incoming.setAlbumPreference(.init(coverID: fresh), name: "Garden")
        try incoming.setAlbumOrder(["Garden"])

        let plan = try local.review([source(incoming)])
        _ = try local.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
        XCTAssertEqual(try local.albumPreferences(), preferences)
        XCTAssertEqual(try local.albumDirectory().folderID(for: "Garden"), folder)
        XCTAssertEqual(local.items.filter { $0.albumNames.contains("Garden") }.count, 2)
        XCTAssertTrue(local.items.allSatisfy { $0.tags == ["shared"] })
    }

    func testReviewDoesNotResolveWithheldCoverFromAnotherArchiveWithSameIDs() throws {
        let password = VaultCode.generateRecovery()
        let original = try library(password: password), local = try library()
        let chosen = try photo(1, in: original), withheld = try photo(2, in: original)
        try original.organize(ids: [chosen, withheld], albums: ["Garden"], tags: [], mode: .add)
        try original.organize(ids: [withheld], albums: ["Private"], tags: ["unselected"], mode: .add)
        try original.setAlbumPreference(.init(pinned: true, coverID: withheld), name: "Garden")
        try original.setAlbumPreference(.init(coverID: withheld), name: "Private")
        try original.changeFolder(.create("Private folder"))
        let folder = try XCTUnwrap(original.albumDirectory().folders.first?.id)
        try original.changeFolder(.move(["Private"], to: folder))
        // A second snapshot has the same UUIDs but no private membership.
        let file = directory.appendingPathComponent("second.c84backup")
        try original.exportBackup(to: file)
        let second = VaultRepository(root: directory.appendingPathComponent("second"))
        try second.restore(from: file, password: password)
        try second.organize(ids: [withheld], albums: ["Private"], tags: ["unselected"], mode: .remove)
        let a = try source(original), b = try source(second)
        let plan = try local.review([a, b])
        let selected: Set<ReviewItemID> = [.init(source: a.id, item: chosen), .init(source: b.id, item: withheld)]
        _ = try local.applyReview(plan, selected: selected, skipDuplicates: false)
        XCTAssertEqual(try local.albumPreferences(), ["Garden": .init(pinned: true)])
        XCTAssertTrue(try local.albumDirectory().folders.isEmpty)
        XCTAssertTrue(local.items.allSatisfy { $0.albumNames == ["Garden"] && ($0.tags ?? []).isEmpty })
    }

    func testEncryptedFilesRoundTripCollisionsAndEmptyFolderScope() throws {
        let recovery = VaultCode.generateRecovery()
        let incoming = try library(password: recovery)
        let ids = try (1...4).map { try photo(UInt8($0), in: incoming) }
        try incoming.organize(ids: Set(ids), albums: [" Garden ", "Coast"], tags: ["beach", "Beach"], mode: .add)
        try incoming.setAlbumPreference(.init(coverID: ids[1]), name: "Garden")
        try incoming.setAlbumPreference(.init(collageIDs: Array(ids.reversed())), name: "Coast")
        try incoming.setAlbumPreference(.init(), name: "Empty", createOnly: true)
        for folder in ["Trip", "Distant", "Unused"] { try incoming.changeFolder(.create(folder)) }
        let folders = try incoming.albumDirectory().folders
        try incoming.changeFolder(.move(["Coast"], to: folders[0].id))
        try incoming.changeFolder(.move(["Garden"], to: folders[1].id))
        try incoming.setCloudLock(ids: [ids[0]], enabled: true)
        try incoming.setDeletionProtection(ids: [ids[0]], enabled: true)
        try incoming.setPreviewHidden(ids: [ids[0]], enabled: true)
        let password = "Only for this file " + UUID().uuidString
        for secret in [recovery, password] {
            let url = directory.appendingPathComponent(UUID().uuidString + ".calc84backup")
            try incoming.backupExport(password: secret == password ? secret : nil).write(to: url)
            let bytes = try Data(contentsOf: url)
            for name in ["Garden", "Coast", "beach", "Distant", "Unused"] {
                XCTAssertNil(bytes.range(of: Data(name.utf8)))
            }
            let staged = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
            try staged.restore(from: url, password: secret)
            XCTAssertEqual(try staged.albumDirectory(), try incoming.albumDirectory())
            XCTAssertEqual(try staged.albumPreferences(), try incoming.albumPreferences())
            XCTAssertEqual(staged.items, incoming.items)
            let target = try library()
            let old = try photo(1, in: target)
            try target.organize(ids: [old], albums: ["Garden", "garden"], tags: [" beach ", "home"], mode: .add)
            try target.setAlbumPreference(.init(pinned: true, coverID: old), name: "Garden")
            try target.changeFolder(.create("Personal"))
            try target.changeFolder(.create("trip"))
            let existing = try target.albumDirectory().folders
            try target.changeFolder(.move(["Garden"], to: existing[0].id))
            let review = try target.review([source(staged)])
            let result = try target.applyReview(review, selected: review.suggested, skipDuplicates: true)
            XCTAssertEqual(result.added, 3)
            XCTAssertEqual(result.skipped, 1)
            let credential = try target.credential()
            target.lock()
            try target.unlock(credential: credential)
            XCTAssertEqual(target.items.count, 4)
            let match = try XCTUnwrap(target.items.first { $0.id == old })
            XCTAssertEqual(match.tags, ["beach", "home", "Beach"])
            XCTAssertEqual(match.albumNames, ["Garden", "garden", "Coast"])
            XCTAssertTrue(match.isPreviewHidden && match.isDeletionProtected)
            for provider in CloudProvider.backupProviders {
                XCTAssertTrue(try target.cloudPreferences()[provider].blocked.contains(old))
            }
            let directoryAfter = try target.albumDirectory()
            XCTAssertEqual(directoryAfter.folders.map(\.name), ["Personal", "trip"])
            XCTAssertEqual(directoryAfter.folderID(for: "Garden"), existing[0].id)
            XCTAssertEqual(directoryAfter.folderID(for: "Coast"), existing[1].id)
            let after = try target.albumPreferences()
            XCTAssertNil(after["Empty"])
            XCTAssertEqual(after["Garden"], .init(pinned: true, coverID: old))
            let collage = try XCTUnwrap(after["Coast"]?.collageIDs)
            XCTAssertEqual(try collage.map { try target.contents(of: $0) }, [Data([4]), Data([3]), Data([2]), Data([1])])
            let again = try target.review([source(staged)])
            XCTAssertTrue(again.suggested.isEmpty)
            XCTAssertEqual(try Data(contentsOf: url), bytes)
        }
    }

    func testStaleSourceOrganizationRequiresReviewAgain() throws {
        let incoming = try library(), local = try library()
        let snap = try photo(1, in: incoming)
        let plan = try local.review([source(incoming)])
        try incoming.organize(ids: [snap], albums: ["Changed"], tags: ["edited"], mode: .add)
        XCTAssertThrowsError(try local.applyReview(plan, selected: plan.suggested, skipDuplicates: true)) {
            XCTAssertEqual($0 as? VaultError, .changed)
        }
        XCTAssertTrue(local.items.isEmpty)
        let retry = try local.review([source(incoming)])
        let applied = try local.applyReview(retry, selected: retry.suggested, skipDuplicates: true)
        XCTAssertEqual(applied.items.first?.albumNames, ["Changed"])
        XCTAssertEqual(applied.items.first?.tags, ["edited"])
    }

    func testRenamedFolderIdentityBeatsAnotherFolderReusingTheOldName() throws {
        var local = AlbumDirectory()
        try local.apply(.create("Other"), albums: [])
        try local.apply(.create("Trip"), albums: [])
        let id = local.folders[1].id
        var source = local
        try source.apply(.move(["Coast"], to: id), albums: ["Coast"])
        try local.apply(.rename(id, "Vacation"), albums: [])
        try local.apply(.rename(local.folders[0].id, "trip"), albums: [])
        try local.merge(source.subset(["Coast"]))
        XCTAssertEqual(local.folderID(for: "Coast"), id)
        XCTAssertEqual(local.folders.map(\.name), ["trip", "Vacation"])
    }
}
