import XCTest
@testable import CalcCore

final class BackupMissingDetailsTests: XCTestCase {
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

    private func source(_ repo: VaultRepository) throws -> ReviewSource {
        try ReviewSource(id: UUID(), root: repo.root, credential: repo.credential())
    }

    private func snapshot(_ repo: VaultRepository) throws -> [String: Data] {
        let files = try FileManager.default.contentsOfDirectory(at: repo.root, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    private func photo(_ value: UInt8, in repo: VaultRepository, details: MediaDetails = .init()) throws -> UUID {
        try repo.add(data: Data([value]), name: "\(value).jpg", contentType: "public.jpeg", details: details).id
    }

    private func place(_ album: String, in folder: String, at repo: VaultRepository) throws {
        try repo.changeFolder(.create(folder))
        let id = try XCTUnwrap(repo.albumDirectory().folders.first { $0.name == folder }?.id)
        try repo.changeFolder(.move([album], to: id))
    }

    func testRestoreVacationMembershipOnceWithoutRewritingOriginals() throws {
        let password = VaultCode.generateRecovery()
        let local = try library(password: password)
        let photoID = try photo(1, in: local), unchanged = try photo(2, in: local)
        try local.organize(ids: [photoID], albums: ["Vacation"], tags: [], mode: .add)
        try place("Vacation", in: "Trips", at: local)
        let file = directory.appendingPathComponent("Vacation.calc84backup")
        try local.exportBackup(to: file)
        let backup = VaultRepository(root: directory.appendingPathComponent("backup"))
        try backup.restore(from: file, password: password)
        try local.organize(ids: [photoID], albums: ["Vacation"], tags: [], mode: .remove)

        let input = try source(backup), before = try snapshot(local)
        let review = try local.review([input])
        XCTAssertTrue(review.suggested.isEmpty)
        let changes = try XCTUnwrap(review.missingDetails)
        XCTAssertEqual(changes.total, 2)
        XCTAssertEqual(changes.updating, 1)
        XCTAssertEqual(changes.albums.map(\.name), ["Vacation"])
        XCTAssertEqual(changes.albums.first?.isNew, true)
        XCTAssertEqual(changes.albums.first?.folder, "Trips")
        XCTAssertEqual(changes.albums.first?.additions, 1)
        XCTAssertThrowsError(try local.applyReview(review, selected: [], skipDuplicates: true))
        XCTAssertEqual(try snapshot(local), before)

        let credential = try local.credential()
        let result = try local.applyMissingDetails(review)
        XCTAssertEqual(result.added, 0)
        local.lock()
        try local.unlock(credential: credential)
        XCTAssertEqual(Set(local.items.map(\.id)), [photoID, unchanged])
        XCTAssertEqual(local.items.first { $0.id == photoID }?.albumNames, ["Vacation"])
        XCTAssertEqual(local.items.first { $0.id == unchanged }?.albumNames, [])
        let folders = try local.albumDirectory()
        XCTAssertEqual(folders.folders.map(\.name), ["Trips"])
        XCTAssertEqual(folders.folderID(for: "Vacation"), folders.folders.first?.id)
        let after = try snapshot(local)
        XCTAssertEqual(after.filter { $0.key != "index.enc" }, before.filter { $0.key != "index.enc" })
        let repeatReview = try local.review([input])
        XCTAssertNil(repeatReview.missingDetails)
        XCTAssertThrowsError(try local.applyMissingDetails(repeatReview))
        XCTAssertEqual(try snapshot(local), after)
    }

    func testNewOrDeletedOnlyMatchesCannotBeBypassedWithAnEmptySelection() throws {
        let local = try library(), backup = try library()
        let active = try photo(1, in: local)
        let first = try photo(1, in: backup), second = try photo(2, in: backup)
        try backup.organize(ids: [first, second], albums: ["Vacation"], tags: [], mode: .add)
        let input = try source(backup)
        func rejectReview(expectedNew: Int) throws {
            let before = try snapshot(local)
            let review = try local.review([input])
            XCTAssertEqual(review.suggested.count, expectedNew)
            XCTAssertNil(review.missingDetails)
            XCTAssertThrowsError(try local.applyMissingDetails(review))
            for skip in [true, false] {
                XCTAssertThrowsError(try local.applyReview(review, selected: [], skipDuplicates: skip))
            }
            XCTAssertEqual(try snapshot(local), before)
        }
        try rejectReview(expectedNew: 1)
        let deleted = try photo(2, in: local)
        try local.update(id: deleted, deleted: true)
        try rejectReview(expectedNew: 0)
        try local.update(id: active, deleted: true)
        try rejectReview(expectedNew: 0)
        XCTAssertTrue(local.items.allSatisfy { $0.deletedAt != nil && $0.albumNames.isEmpty })
    }

    func testOverlappingBackupsCountChangesOnceAndKeepLocalChoices() throws {
        let local = try library(), first = try library(), second = try library()
        let adjusted = Date(timeIntervalSince1970: 1_700_000_000)
        let id = try photo(1, in: local, details: .init(captured: adjusted, latitude: 35, longitude: -118))
        let cover = try photo(2, in: local)
        try local.update(id: id, favorite: false)
        try local.organize(ids: [id], albums: ["Home"], tags: ["beach"], mode: .add)
        try local.organize(ids: [cover], albums: ["Garden"], tags: [], mode: .add)
        try local.setAlbumPreference(.init(pinned: true, coverID: cover), name: "Garden")
        try place("Garden", in: "Personal", at: local)
        try local.setCloudPolicy(.init(blocked: [id]), provider: .mega)
        try local.setCloudPolicy(.init(selected: [id]), provider: .koofr)
        for backup in [first, second] {
            let match = try photo(1, in: backup, details: .init(captured: adjusted.addingTimeInterval(-60),
                                                                latitude: 50, longitude: 5))
            try backup.update(id: match, favorite: true)
            try backup.organize(ids: [match], albums: ["Home", "Garden"], tags: ["beach", "Beach"], mode: .add)
            try backup.setAlbumPreference(.init(coverID: match), name: "Garden")
            try place("Garden", in: "Elsewhere", at: backup)
            try backup.setDeletionProtection(ids: [match], enabled: true)
            try backup.setCloudPolicy(.init(blocked: [match]), provider: .koofr)
        }
        let inputs = try [source(first), source(second)]
        let review = try local.review(inputs)
        let changes = try XCTUnwrap(review.missingDetails)
        XCTAssertEqual(changes.total, 1)
        XCTAssertEqual(changes.updating, 1)
        XCTAssertEqual(changes.albums.map(\.name), ["Garden"])
        XCTAssertEqual(changes.albums.first?.folder, "Personal")
        XCTAssertEqual(changes.albums.first?.isNew, false)
        XCTAssertEqual(changes.albums.first?.additions, 1)
        XCTAssertEqual(changes.tags, ["Beach": 1])
        XCTAssertEqual(changes.photoLock, 1)
        XCTAssertEqual(changes.neverUpload[.koofr], 1)
        XCTAssertEqual(changes.neverUpload[.mega, default: 0], 0)
        let result = try local.applyMissingDetails(review)
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(result.items.count, 2)
        let item = try XCTUnwrap(result.items.first { $0.id == id })
        XCTAssertEqual(item.albumNames, ["Home", "Garden"])
        XCTAssertEqual(item.tags, ["beach", "Beach"])
        XCTAssertTrue(item.isDeletionProtected)
        XCTAssertEqual(item.favorite, false)
        XCTAssertEqual(item.captured, adjusted)
        XCTAssertEqual(item.latitude, 35)
        XCTAssertEqual(item.longitude, -118)
        XCTAssertEqual(try local.albumDirectory().folders.map(\.name), ["Personal"])
        XCTAssertEqual(try local.albumPreferences()["Garden"], .init(pinned: true, coverID: cover))
        for provider in CloudProvider.backupProviders {
            let policy = try local.cloudPreferences()[provider]
            XCTAssertEqual(policy.blocked, [id])
            XCTAssertTrue(policy.selected.isEmpty)
        }
        XCTAssertNil(try local.review(inputs).missingDetails)
    }

    func testConcealedGroupsReportOnlyCountsIncludingVisibleCopiesOfTheSamePhoto() throws {
        let local = try library(), first = try library(), second = try library()
        let hidden = try photo(1, in: local), visible = try photo(2, in: local)
        try local.setPreviewHidden(ids: [hidden], enabled: true)
        try local.setDeletionProtection(ids: [hidden], enabled: true)
        try local.setCloudLock(ids: [hidden], enabled: true)
        let a = try photo(1, in: first), b = try photo(2, in: first)
        let albums = ["Private", "Secret", "Restricted"], tags = ["one", "two", "three"]
        try first.organize(ids: [a, b], albums: albums, tags: tags, mode: .add)
        try place("Private", in: "Private folder", at: first)
        let other = try photo(2, in: second)
        try second.setPreviewHidden(ids: [other], enabled: true)

        let inputs = try [source(first), source(second)]
        let review = try local.review(inputs)
        let changes = try XCTUnwrap(review.missingDetails)
        XCTAssertEqual(changes.updating, 2)
        XCTAssertTrue(changes.albums.isEmpty)
        XCTAssertTrue(changes.tags.isEmpty)
        XCTAssertEqual(changes.privateAlbums, 2)
        XCTAssertEqual(changes.privateTags, 2)
        XCTAssertEqual(changes.hidePreview, 1)
        XCTAssertEqual(changes.photoLock, 0)
        let result = try local.applyMissingDetails(review)
        XCTAssertEqual(Set(result.items.map(\.id)), [hidden, visible])
        XCTAssertTrue(result.items.allSatisfy { $0.isPreviewHidden && $0.albumNames == albums })
        XCTAssertTrue(result.items.allSatisfy { $0.tags == tags })
        XCTAssertTrue(try XCTUnwrap(result.items.first { $0.id == hidden }).isDeletionProtected)
        for provider in CloudProvider.backupProviders {
            XCTAssertEqual(try local.cloudPreferences()[provider].blocked, [hidden])
        }
        XCTAssertNil(try local.review(inputs).missingDetails)
    }

    func testNewAlbumRemapsCollageButExistingAlbumKeepsAutomaticCover() throws {
        let local = try library(), backup = try library()
        let existing = try photo(5, in: local)
        try local.organize(ids: [existing], albums: ["Garden"], tags: [], mode: .add)
        let originals = try (1...4).map { try photo(UInt8($0), in: local) }
        let matches = try (1...4).map { try photo(UInt8($0), in: backup) }
        let order = [3, 0, 2, 1]
        try backup.organize(ids: Set(matches), albums: ["Garden", "Trip"], tags: [], mode: .add)
        try backup.setAlbumPreference(.init(pinned: true, coverID: matches[0]), name: "Garden")
        try backup.setAlbumPreference(.init(collageIDs: order.map { matches[$0] }), name: "Trip")
        try place("Garden", in: "Other", at: backup)
        try place("Trip", in: "Vacation", at: backup)

        let input = try source(backup)
        let review = try local.review([input])
        let changes = try XCTUnwrap(review.missingDetails)
        XCTAssertEqual(changes.updating, 4)
        XCTAssertEqual(changes.albums.filter(\.isNew).map(\.name), ["Trip"])
        XCTAssertEqual(changes.albums.first { $0.name == "Trip" }?.folder, "Vacation")
        XCTAssertNil(try XCTUnwrap(changes.albums.first { $0.name == "Garden" }).folder)
        _ = try local.applyMissingDetails(review)
        let preferences = try local.albumPreferences()
        XCTAssertNil(preferences["Garden"])
        XCTAssertEqual(preferences["Trip"]?.collageIDs, order.map { originals[$0] })
        XCTAssertEqual(try local.albumDirectory().folders.map(\.name), ["Vacation"])
        XCTAssertNil(try local.review([input]).missingDetails)
    }

    func testConcealedFolderConflictWithholdsNamesAndOnlyShowsVisibleThumbnail() throws {
        let local = try library(), first = try library(), second = try library()
        let hidden = try photo(1, in: local), visible = try photo(2, in: local)
        try local.setPreviewHidden(ids: [hidden], enabled: true)
        let a = try photo(1, in: first), b = try photo(2, in: second)
        try first.organize(ids: [a], albums: ["Shared"], tags: ["private"], mode: .add)
        try second.organize(ids: [b], albums: ["Shared"], tags: ["public"], mode: .add)
        try place("Shared", in: "Private", at: first)
        try place("Shared", in: "Public", at: second)
        let visibleFirst = try local.review([source(second), source(first)])
        let visibleChanges = try XCTUnwrap(visibleFirst.missingDetails)
        XCTAssertEqual(visibleChanges.albums.first?.folder, "Public")
        XCTAssertEqual(visibleChanges.albums.first?.additions, 1)
        XCTAssertEqual(visibleChanges.privateAlbums, 1)

        let hiddenFirst = try local.review([source(first), source(second)])
        let changes = try XCTUnwrap(hiddenFirst.missingDetails)
        XCTAssertTrue(changes.albums.isEmpty)
        XCTAssertEqual(changes.privateAlbums, 2)
        XCTAssertEqual(changes.tags, ["public": 1])
        XCTAssertEqual(changes.privateTags, 1)
        XCTAssertEqual(changes.previewIDs, [visible])
        _ = try local.applyMissingDetails(hiddenFirst)
        XCTAssertEqual(try local.albumDirectory().folders.map(\.name), ["Private"])
    }

    func testStaleReviewsAndCancellationCannotCommitLockOnlyChanges() async throws {
        let local = try library(), backup = try library()
        let original = try photo(1, in: local)
        try local.setCloudPolicy(.init(selected: [original]), provider: .koofr)
        let policy = try local.setCloudLock(ids: [original], enabled: true)
        let details = MediaDetails(captured: Date(timeIntervalSince1970: 1_700_000_000),
                                   latitude: 35, longitude: -118, isScreenshot: true)
        let match = try photo(1, in: backup, details: details)
        try backup.setDeletionProtection(ids: [match], enabled: true)
        let input = try source(backup)
        let staleSource = try local.review([input])
        XCTAssertEqual(staleSource.missingDetails?.photoLock, 1)
        let before = try snapshot(local)
        try backup.setPreviewHidden(ids: [match], enabled: true)
        XCTAssertThrowsError(try local.applyMissingDetails(staleSource))
        XCTAssertEqual(try snapshot(local), before)

        let staleDestination = try local.review([input])
        try local.update(id: original, favorite: true)
        let updated = try snapshot(local)
        XCTAssertThrowsError(try local.applyMissingDetails(staleDestination))
        let current = try local.review([input])
        XCTAssertEqual(current.missingDetails?.hidePreview, 1)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try local.applyMissingDetails(current)
        }
        do {
            _ = try await cancelled.value
            XCTFail("Cancelled details update committed")
        } catch is CancellationError {}
        XCTAssertEqual(try snapshot(local), updated)

        // A matching catalog cannot establish that the original still matches.
        let url = backup.root.appendingPathComponent(match.uuidString + ".enc")
        let bytes = try Data(contentsOf: url)
        try Data(bytes.dropLast()).write(to: url)
        XCTAssertThrowsError(try local.applyMissingDetails(current))
        XCTAssertEqual(try snapshot(local), updated)
        try bytes.write(to: url)
        let result = try local.applyMissingDetails(current)
        XCTAssertEqual(result.added, 0)
        let item = try XCTUnwrap(result.items.first)
        XCTAssertTrue(item.isPreviewHidden && item.isDeletionProtected)
        XCTAssertEqual(item.favorite, true)
        XCTAssertNil(item.captured)
        XCTAssertNil(item.latitude)
        XCTAssertNil(item.longitude)
        XCTAssertNil(item.isScreenshot)
        XCTAssertEqual(try local.cloudPreferences(), policy)
    }

    func testFullTagListKeepsManualCopyAvailableWithoutPromisingImpossibleMerge() throws {
        let local = try library(), backup = try library()
        let original = try photo(8, in: local), incoming = try photo(8, in: backup)
        let tags = (1...32).map { String($0) }
        try local.organize(ids: [original], albums: [], tags: tags, mode: .add)
        try backup.organize(ids: [incoming], albums: [], tags: ["new"], mode: .add)
        let plan = try local.review([source(backup)])
        XCTAssertNil(plan.missingDetails)
        XCTAssertThrowsError(try local.applyMissingDetails(plan))
        let result = try local.applyReview(plan, selected: plan.incoming, skipDuplicates: false)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.items.first { $0.id == original }?.tags, tags)
        XCTAssertEqual(result.items.first { $0.id != original }?.tags, ["new"])
    }
}
