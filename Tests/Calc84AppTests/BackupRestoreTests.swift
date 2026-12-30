#if os(iOS)
import XCTest
import CalcCore
@testable import Calc84

@MainActor
final class BackupRestoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    private func library(_ name: String) async throws -> VaultEngine {
        if !FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            addTeardownBlock { [root] in try? FileManager.default.removeItem(at: root) }
        }
        let engine = VaultEngine(root: root.appendingPathComponent(name))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        return engine
    }

    private func photo(_ number: UInt8, in engine: VaultEngine) async throws -> UUID {
        let name = "\(number).png"
        let items = try await engine.add(data: Data([number]), name: name, contentType: "public.png")
        return try XCTUnwrap(items.first { $0.name == name }?.id)
    }

    private func stage(_ name: String, _ engine: VaultEngine) async throws -> VerifiedBackup {
        let file = root.appendingPathComponent(name + ".calc84backup")
        try await engine.export(to: file)
        return VerifiedBackup(root: root.appendingPathComponent(name), access: try await engine.credential(),
                              engine: engine, file: BackupSelection(file), partial: false, spare: false,
                              backupCreatedAt: await engine.restoredBackupCreatedAt())
    }

    func testOnePhotoRequiresExplicitApprovalAndStopsOfferingAfterRestore() async throws {
        let local = try await library("local"), source = try await library("source")
        let beach = try await photo(1, in: local), mountain = try await photo(2, in: local)
        let copy = try await photo(1, in: source)
        _ = try await local.organize(ids: [mountain], albums: ["Vacation"], tags: [], mode: .add)
        _ = try await source.organize(ids: [copy], albums: ["Vacation"], tags: [], mode: .add)
        let batch = BackupBatch()
        try await batch.append(stage("source", source), to: local)
        let details = try XCTUnwrap(batch.missingDetails)
        let preview = BackupRestorePreview(details)
        XCTAssertEqual(preview.title, "Add this photo to Vacation.")
        XCTAssertEqual(preview.subtitle, "You’ll still have one copy.")
        XCTAssertEqual(preview.action, "Add to Album")
        XCTAssertEqual(preview.previewIDs, [beach])
        XCTAssertTrue(preview.changes.isEmpty)
        XCTAssertEqual(details.restoredSummary, "1 photo updated. No extra copies.")

        let plan = try XCTUnwrap(batch.plan)
        let vault = VaultModel(engine: local, privacyNotifications: NotificationCenter())
        vault.unlocked = true
        vault.addReviewed(plan, selected: [], skip: true, action: .items) { _ in XCTFail() }
        vault.addReviewed(plan, selected: [], skip: false, action: .restoreDetails) { _ in XCTFail() }
        vault.addReviewed(plan, selected: plan.incoming, skip: true, action: .restoreDetails) { _ in XCTFail() }
        XCTAssertFalse(vault.busy)
        batch.setSkipping(false)
        XCTAssertNil(batch.missingDetails)
        batch.setSkipping(true)
        XCTAssertEqual(batch.missingDetails, details)
        let result = try await local.restoreMissingDetails(plan)
        XCTAssertEqual(result.added, 0)
        XCTAssertEqual(Set(result.items.map(\.id)), [mountain, beach])
        XCTAssertTrue(result.items.allSatisfy { $0.albumNames == ["Vacation"] })
        let next = try await local.reviewBackups(batch.files.map(\.source))
        XCTAssertNil(next.missingDetails)
        batch.clear()
        XCTAssertNil(batch.missingDetails)
    }

    func testConcealedChangesUseCountsAndNeverExposePrivateNamesOrThumbnails() async throws {
        let local = try await library("local"), source = try await library("source")
        let visible = try await photo(1, in: local)
        _ = try await photo(2, in: local)
        let first = try await photo(1, in: source), second = try await photo(2, in: source)
        _ = try await source.organize(ids: [first], albums: ["Vacation"], tags: ["sunset"], mode: .add)
        _ = try await source.organize(ids: [second], albums: ["Private"], tags: ["secret"], mode: .add)
        _ = try await source.setPreviewHidden(ids: [second], enabled: true)
        _ = try await source.setDeletionProtection(ids: [first], enabled: true)
        _ = try await source.setCloudLock(ids: [second], enabled: true)
        let batch = BackupBatch()
        try await batch.append(stage("source", source), to: local)
        let details = try XCTUnwrap(batch.missingDetails)
        let preview = BackupRestorePreview(details)
        XCTAssertEqual(preview.previewIDs, [visible])
        XCTAssertEqual(preview.title, "2 items already in your Library")
        XCTAssertEqual(preview.action, "Restore Details")
        XCTAssertEqual(preview.changes.map(\.title), [
            "Create Vacation and add 1 item.", "Restore albums for 1 item.",
            "Tag 1 item with “sunset”.", "Restore tags for 1 item.",
            "Turn on Photo Lock for 1 item.", "Turn on Hide Preview for 1 item.",
            "Block new uploads to MEGA for 1 item.", "Block new uploads to Koofr for 1 item."
        ])
        XCTAssertEqual(preview.changes.compactMap(\.note), ["Blocks deletion and new cloud uploads."])
        XCTAssertEqual(details.restoredSummary, "2 items updated. No extra copies.")
    }

    func testDeselectingNewFilesDoesNotAuthorizeRestoringMatchedDetails() async throws {
        let local = try await library("local"), first = try await library("first"), second = try await library("second")
        _ = try await photo(1, in: local)
        let copy = try await photo(1, in: first)
        _ = try await first.organize(ids: [copy], albums: ["Garden"], tags: [], mode: .add)
        _ = try await photo(2, in: second)
        let batch = BackupBatch()
        try await batch.append(stage("first", first), to: local)
        XCTAssertNotNil(batch.missingDetails)
        try await batch.append(stage("second", second), to: local)
        XCTAssertNil(batch.missingDetails)
        let new = try XCTUnwrap(batch.plan?.matches.first { !$0.hasLocal })
        batch.toggle(try XCTUnwrap(new.copies.first), in: new)
        XCTAssertTrue(batch.selected.isEmpty && batch.skip)
        XCTAssertNil(batch.missingDetails)
    }
}
#endif
