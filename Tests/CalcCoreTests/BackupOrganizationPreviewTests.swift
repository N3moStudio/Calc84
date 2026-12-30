import XCTest
@testable import CalcCore

final class BackupOrganizationPreviewTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func library() throws -> VaultRepository {
        let repo = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
        try repo.create(password: VaultCode.generateRecovery())
        return repo
    }

    private func source(_ repo: VaultRepository) throws -> ReviewSource {
        try ReviewSource(id: UUID(), root: repo.root, credential: repo.credential())
    }

    @discardableResult
    private func photo(_ number: UInt8, in repo: VaultRepository, albums: [String] = [],
                       tags: [String] = [], hidden: Bool = false) throws -> UUID {
        let id = try repo.add(data: Data([number]), name: "\(number).jpg", contentType: "public.jpeg").id
        if !albums.isEmpty || !tags.isEmpty {
            try repo.organize(ids: [id], albums: albums, tags: tags, mode: .add)
        }
        if hidden { try repo.setPreviewHidden(ids: [id], enabled: true) }
        return id
    }

    private func place(_ album: String, in folder: String, at repo: VaultRepository) throws {
        try repo.changeFolder(.create(folder))
        let id = try XCTUnwrap(repo.albumDirectory().folders.first { $0.name == folder }?.id)
        try repo.changeFolder(.move([album], to: id))
    }

    func testTwoBackupPreviewMatchesImportAndKeepsDestinationFolders() throws {
        let local = try library(), first = try library(), second = try library()
        try photo(1, in: local, albums: ["Garden"], tags: ["local only"])
        try place("Garden", in: "Personal", at: local)
        try local.changeFolder(.create("trip"))
        let before = try local.albumDirectory()
        try photo(1, in: first, albums: ["Garden"])
        try photo(2, in: first, albums: ["Garden"], tags: ["beach"])
        try photo(3, in: first, albums: ["Garden"], tags: ["beach"])
        try place("Garden", in: "Other", at: first)
        try photo(3, in: second, albums: ["Garden"], tags: ["Beach"])
        try photo(4, in: second, albums: ["Coast"])
        try photo(5, in: second, albums: ["Coast"])
        try place("Coast", in: "Trip", at: second)

        let plan = try local.review([source(first), source(second)])
        let preview = try XCTUnwrap(plan.organizationPreview(selected: plan.suggested, skipDuplicates: true))
        XCTAssertEqual(preview.added, 4)
        XCTAssertTrue(preview.photosOnly)
        XCTAssertEqual(preview.skipped, 2)
        XCTAssertEqual(plan.skippedDuplicateCount(for: plan.suggested), preview.skipped)
        let repeated = try XCTUnwrap(plan.matches.first { !$0.hasLocal && $0.copies.count > 1 })
        let reduced = plan.suggested.subtracting(repeated.copies.map(\.id))
        let changed = try XCTUnwrap(plan.organizationPreview(selected: reduced, skipDuplicates: true))
        XCTAssertEqual(changed.skipped, 1, "Only the copy already in Library still counts")
        XCTAssertEqual(plan.skippedDuplicateCount(for: reduced), changed.skipped)
        XCTAssertEqual(plan.skippedDuplicateCount(for: []), 1)
        XCTAssertEqual(plan.skippedDuplicateCount(for: plan.incoming), 0)
        XCTAssertEqual(preview.albums.count, 2)
        let garden = try XCTUnwrap(preview.albums.first { $0.name == "Garden" })
        XCTAssertEqual(garden.folder, "Personal")
        XCTAssertFalse(garden.isNew)
        XCTAssertEqual(garden.additions, 2)
        let coast = try XCTUnwrap(preview.albums.first { $0.name == "Coast" })
        XCTAssertEqual(coast.folder, "trip")
        XCTAssertTrue(coast.isNew)
        XCTAssertEqual(coast.additions, 2)
        XCTAssertEqual(preview.tags.sorted(), ["Beach", "beach"])
        XCTAssertTrue(preview.hasCaseVariants)
        XCTAssertEqual(local.items.count, 1)
        XCTAssertEqual(try local.albumDirectory(), before)

        let result = try local.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
        XCTAssertEqual(result.added, preview.added)
        XCTAssertEqual(result.skipped, preview.skipped)
        XCTAssertEqual(result.items.filter { $0.albumNames.contains("Garden") }.count, 1 + garden.additions)
        XCTAssertEqual(result.items.filter { $0.albumNames.contains("Coast") }.count, coast.additions)
        let after = try local.albumDirectory()
        XCTAssertEqual(after.folders.map(\.id), before.folders.map(\.id))
        XCTAssertEqual(after.folderID(for: "Garden"), before.folderID(for: "Garden"))
        XCTAssertEqual(after.folderID(for: "Coast"), before.folders.first { $0.name == "trip" }?.id)
    }

    func testPartialSelectionCountsNewMembershipsAndOnlyRelevantDuplicates() throws {
        let local = try library(), first = try library(), second = try library()
        try photo(1, in: local, albums: ["Existing"])
        try local.setAlbumPreference(.init(), name: "Shared", createOnly: true)
        try photo(1, in: first, albums: ["Existing", "Extra"], tags: ["merged"])
        let chosen = try photo(2, in: first, albums: ["Shared"], tags: ["first"])
        let copy = try photo(2, in: second, albums: ["Shared"], tags: ["second"])
        try photo(3, in: first, albums: ["Excluded"], tags: ["ignored"])
        try photo(3, in: second, albums: ["Excluded"], tags: ["ignored"])
        let a = try source(first), b = try source(second)
        let plan = try local.review([a, b])
        let one = ReviewItemID(source: a.id, item: chosen)
        let both: Set<ReviewItemID> = [one, .init(source: b.id, item: copy)]

        let merged = try XCTUnwrap(plan.organizationPreview(selected: [one], skipDuplicates: true))
        XCTAssertEqual(merged.added, 1)
        XCTAssertEqual(merged.skipped, 2)
        XCTAssertEqual(merged.albums.map(\.name).sorted(), ["Extra", "Shared"])
        XCTAssertTrue(merged.albums.allSatisfy { $0.additions == 1 && $0.folder == nil })
        XCTAssertEqual(merged.albums.filter(\.isNew).map(\.name), ["Extra"])
        XCTAssertEqual(merged.tags.sorted(), ["first", "merged", "second"])
        XCTAssertFalse(merged.hasCaseVariants)

        let single = try XCTUnwrap(plan.organizationPreview(selected: [one], skipDuplicates: false))
        XCTAssertEqual(single.tags, ["first"])
        XCTAssertEqual(single.albums.map(\.name), ["Shared"])
        XCTAssertEqual(single.skipped, 0)
        let manual = try XCTUnwrap(plan.organizationPreview(selected: both, skipDuplicates: false))
        XCTAssertEqual(manual.added, 2)
        XCTAssertEqual(manual.skipped, 0)
        XCTAssertEqual(manual.tags.sorted(), ["first", "second"])
        XCTAssertEqual(manual.albums.map(\.name), ["Shared"])
        XCTAssertEqual(manual.albums.first?.additions, 2)
        XCTAssertNil(plan.organizationPreview(selected: both, skipDuplicates: true))
        XCTAssertNil(plan.organizationPreview(selected: [], skipDuplicates: true))
        XCTAssertNil(plan.organizationPreview(selected: [one, .init(source: b.id, item: chosen)], skipDuplicates: false))
    }

    func testConcealedGroupsAndDeletedMatchesNeverDiscloseOrganization() throws {
        let local = try library(), first = try library(), second = try library()
        try photo(1, in: local, hidden: true)
        let deleted = try photo(2, in: local)
        try local.update(id: deleted, deleted: true)
        try photo(1, in: first, albums: ["Local hidden"], tags: ["local"])
        try photo(2, in: first, albums: ["Deleted"], tags: ["trash"])
        let visibleCopy = try photo(3, in: first, albums: ["Linked"], tags: ["linked"])
        try photo(3, in: second, albums: ["Concealed"], tags: ["hidden"], hidden: true)
        try photo(4, in: first, albums: ["Private", "Visible"], tags: ["PUBLIC"], hidden: true)
        try place("Private", in: "Secret", at: first)
        try photo(5, in: first, albums: ["Visible"], tags: ["public"])

        let a = try source(first)
        let plan = try local.review([a, source(second)])
        let preview = try XCTUnwrap(plan.organizationPreview(selected: plan.suggested, skipDuplicates: true))
        XCTAssertEqual(preview.added, 3)
        XCTAssertEqual(preview.skipped, 3)
        XCTAssertFalse(preview.photosOnly)
        XCTAssertEqual(preview.albums.map(\.name), ["Visible"])
        XCTAssertEqual(preview.albums.first?.additions, 1)
        XCTAssertNil(preview.albums.first?.folder)
        XCTAssertEqual(preview.tags, ["public"])
        XCTAssertFalse(preview.hasCaseVariants)
        let linked = ReviewItemID(source: a.id, item: visibleCopy)
        XCTAssertNil(plan.organizationPreview(selected: [linked], skipDuplicates: true))
        XCTAssertNil(plan.organizationPreview(selected: [linked], skipDuplicates: false))
    }

    func testTagOnlyVideoAndEmptyOrganization() throws {
        let local = try library(), input = try library()
        let plain = try photo(1, in: input)
        let movie = try input.add(data: Data([2]), name: "clip.mp4", contentType: "public.mpeg-4")
        try input.organize(ids: [movie.id], albums: [], tags: ["clip"], mode: .add)
        let backup = try source(input)
        let plan = try local.review([backup])
        let unfiled = ReviewItemID(source: backup.id, item: plain)
        XCTAssertNil(plan.organizationPreview(selected: [unfiled], skipDuplicates: true))
        let preview = try XCTUnwrap(plan.organizationPreview(selected: plan.suggested, skipDuplicates: true))
        XCTAssertEqual(preview.added, 2)
        XCTAssertFalse(preview.photosOnly)
        XCTAssertTrue(preview.albums.isEmpty)
        XCTAssertEqual(preview.tags, ["clip"])
    }

    func testPrivateFolderWinningAConflictDoesNotRevealItsNameOrPromiseTheWrongFolder() throws {
        let local = try library(), hidden = try library(), visible = try library()
        try photo(1, in: hidden, albums: ["Shared"], hidden: true)
        try place("Shared", in: "Private", at: hidden)
        try photo(2, in: visible, albums: ["Shared"], tags: ["visible"])
        try place("Shared", in: "Other", at: visible)
        let plan = try local.review([source(hidden), source(visible)])
        let preview = try XCTUnwrap(plan.organizationPreview(selected: plan.suggested, skipDuplicates: true))
        XCTAssertEqual(preview.tags, ["visible"])
        XCTAssertTrue(preview.albums.isEmpty)
        _ = try local.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
        XCTAssertEqual(try local.albumDirectory().folders.map(\.name), ["Private"])
    }
}
