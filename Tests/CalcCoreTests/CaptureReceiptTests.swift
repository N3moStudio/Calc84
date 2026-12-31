import XCTest
@testable import CalcCore

final class CaptureReceiptTests: XCTestCase {
    private var folder: URL!
    private var file: URL!
    private var db: VaultRepository!
    private let date = Date(timeIntervalSince1970: 1_680_000_000)
    private let still = Data([1, 2, 3, 4])

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        db = VaultRepository(root: folder.appendingPathComponent("library"))
        try db.create(password: VaultCode.generateRecovery())
        file = folder.appendingPathComponent("fixture")
        try still.write(to: file)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func receipt(id: UUID = UUID(), format: CaptureReceipt.Format = .jpeg,
                         duration: Double? = nil) throws -> CaptureReceipt {
        try CaptureReceipt(id: id, libraryID: db.identifier(), format: format, captured: date,
                           duration: duration, digest: BackupCopy.digest(file))
    }
    private func asset(_ id: UUID) -> URL { db.root.appendingPathComponent(id.uuidString + ".enc") }
    private var index: URL { db.root.appendingPathComponent("index.enc") }

    func testOnlyUnlockedDestinationCanReadOrAccept() throws {
        let capture = try receipt()
        let key = try db.credential()
        db.lock()
        let missing = folder.appendingPathComponent("absent")
        XCTAssertThrowsError(try db.acceptCapture(capture, file: missing)) {
            guard case VaultError.locked = $0 else { return XCTFail("The session must be checked before opening a file") }
        }
        XCTAssertThrowsError(try db.contents(of: capture.id))
        XCTAssertTrue(db.items.isEmpty)
        let other = VaultRepository(root: folder.appendingPathComponent("other"))
        try other.create(password: VaultCode.generateRecovery())
        XCTAssertThrowsError(try other.acceptCapture(capture, file: file))
        XCTAssertTrue(other.items.isEmpty)
        try db.unlock(credential: key)
        XCTAssertEqual(try db.acceptCapture(capture, file: file), .imported)
        db.lock()
        XCTAssertThrowsError(try db.acceptCapture(capture, file: file))
        XCTAssertThrowsError(try db.contents(of: capture.id))
        XCTAssertTrue(db.items.isEmpty)
    }

    func testAutomaticCloudPlansOmitCaptureAndPreserveOrdinaryImports() throws {
        let old = try db.add(data: still, name: "ordinary", contentType: "public.jpeg")
        for provider in CloudProvider.backupProviders {
            try db.setCloudPolicy(.init(mode: .automatic, selected: [old.id]), provider: provider)
        }
        let capture = try receipt()
        XCTAssertEqual(try db.acceptCapture(capture, file: file), .imported)
        let movie = Data(repeating: 31, count: VaultLimits.chunkBytes * 2 + 13)
        try movie.write(to: file)
        let video = try receipt(format: .movie, duration: 1.25)
        XCTAssertEqual(try db.acceptCapture(video, file: file), .imported)
        XCTAssertEqual(db.items.count, 3)
        XCTAssertNil(old.capturedByMe)
        for item in db.items where item.id != old.id {
            XCTAssertEqual(item.capturedByMe, true)
            XCTAssertTrue(item.visible && item.isPreviewHidden)
            XCTAssertEqual(item.captured, date)
            XCTAssertFalse(item.isDeletionProtected)
            XCTAssertNil(item.thumbnailID)
            XCTAssertNil(item.companionID)
        }
        XCTAssertEqual(db.items.first?.duration, 1.25)
        XCTAssertEqual(try db.contents(of: capture.id), still)
        XCTAssertEqual(try db.contents(of: video.id), movie)
        try db.verifyImportedCopies([capture.id, video.id])
        let key = try db.credential()
        db.lock()
        try db.unlock(credential: key)
        for provider in CloudProvider.backupProviders {
            let policy = try db.cloudPreferences()[provider]
            XCTAssertEqual(policy.mode, .automatic)
            XCTAssertEqual(policy.selected, [old.id])
            XCTAssertEqual(policy.blocked, [capture.id, video.id])
            let plan = try db.cloudPlan(provider: provider)
            XCTAssertEqual(plan.itemIDs, [old.id])
            XCTAssertEqual(Set(plan.sources.keys), [old.id])
        }
    }

    func testOnlyCameraReceiptsSupplyOriginAndItSurvivesFilesRestoreAndImport() throws {
        let password = VaultCode.generateRecovery()
        let camera = VaultRepository(root: folder.appendingPathComponent("shoot"))
        try camera.create(password: password)
        let shot = try CaptureReceipt(id: UUID(), libraryID: camera.identifier(), format: .jpeg,
                                      captured: date, digest: BackupCopy.digest(file))
        XCTAssertEqual(try camera.acceptCapture(shot, file: file, thumbnail: Data([9])), .imported)
        let other = try camera.add(data: Data([2, 3]), name: shot.format.name, contentType: "public.jpeg")
        let archive = folder.appendingPathComponent("test.c84backup")
        try camera.exportBackup(to: archive)
        let restored = VaultRepository(root: folder.appendingPathComponent("restore"))
        try restored.restore(from: archive, password: password)
        XCTAssertEqual(restored.items.filter { $0.capturedByMe == true }.map(\.id), [shot.id])
        XCTAssertTrue(restored.items.contains { $0.id == other.id && $0.capturedByMe == nil })
        _ = try db.importBackup(restored, selected: [shot.id, other.id])
        let imported = try XCTUnwrap(db.items.first { $0.capturedByMe == true })
        XCTAssertTrue(imported.visible && imported.isPreviewHidden)
        XCTAssertEqual(imported.added, restored.items.first { $0.id == shot.id }?.added)
        XCTAssertEqual(imported.captured, date)
        XCTAssertEqual(try db.contents(of: imported.id), still)
        XCTAssertEqual(db.items.filter { $0.capturedByMe == true }.count, 1)
    }

    func testInterruptedReservationAndLostAcknowledgementDoNotDuplicateOrOverwrite() throws {
        // Recreate the persisted pending state. Unlock must clean this entry and its encrypted file.
        let pending = try db.add(data: still, name: "Photo.jpg", contentType: "public.jpeg", pending: true)
        let capture = try receipt(id: pending.id)
        XCTAssertFalse(pending.visible)
        XCTAssertThrowsError(try db.acceptCapture(capture, file: file))
        let key = try db.credential()
        db.lock()
        try db.unlock(credential: key)
        XCTAssertTrue(db.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: asset(capture.id).path))
        XCTAssertEqual(try db.acceptCapture(capture, file: file), .imported)
        db.lock()
        try db.unlock(credential: key)
        let before = try Data(contentsOf: index)
        let original = try Data(contentsOf: asset(capture.id))
        XCTAssertEqual(try db.acceptCapture(capture, file: file), .alreadyPresent)
        try Data([4, 3, 2, 1]).write(to: file)
        XCTAssertThrowsError(try db.acceptCapture(capture, file: file))
        let conflicting = try receipt(id: capture.id)
        XCTAssertThrowsError(try db.acceptCapture(conflicting, file: file))
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try Data(contentsOf: asset(capture.id)), original)
        XCTAssertEqual(db.items.map(\.id), [capture.id])
        XCTAssertEqual(try db.contents(of: capture.id), still)
    }

    func testReplayPreservesEditsAndDoesNotResurrectTrash() throws {
        let capture = try receipt()
        XCTAssertEqual(try db.acceptCapture(capture, file: file), .imported)
        try db.setPreviewHidden(ids: [capture.id], enabled: false)
        try db.setCloudLock(ids: [capture.id], enabled: false)
        try db.update(id: capture.id, favorite: true, album: "Edited", deleted: true)
        let before = try Data(contentsOf: index)
        XCTAssertEqual(try db.acceptCapture(capture, file: file), .alreadyPresent)
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertNotNil(db.items.first?.deletedAt)
        XCTAssertEqual(db.items.count, 1)
    }

    func testDigestMismatchRollsBackWithoutDeletingIncomingOrUnrelatedFiles() throws {
        let old = try db.add(data: still, name: "original", contentType: "public.jpeg")
        let capture = try receipt()
        try Data([9, 8, 7, 6]).write(to: file)
        XCTAssertThrowsError(try db.acceptCapture(capture, file: file))
        XCTAssertEqual(db.items, [old])
        XCTAssertFalse(FileManager.default.fileExists(atPath: asset(capture.id).path))
        XCTAssertEqual(try db.cloudPreferences(), CloudPreferences())
        XCTAssertEqual(try Data(contentsOf: file), Data([9, 8, 7, 6]))
        let matching = try receipt(id: capture.id)
        try still.write(to: asset(capture.id))
        XCTAssertThrowsError(try db.acceptCapture(matching, file: file))
        XCTAssertEqual(try Data(contentsOf: asset(capture.id)), still)
        XCTAssertEqual(try db.contents(of: old.id), still)
        XCTAssertEqual(db.items, [old])
    }

    func testStaleRepositoryCannotOverwriteOrAcknowledgeANewerIndex() throws {
        let capture = try receipt()
        XCTAssertEqual(try db.acceptCapture(capture, file: file), .imported)
        let stale = VaultRepository(root: db.root)
        try stale.unlock(credential: db.credential())
        let ordinary = try db.add(data: still, name: "ordinary", contentType: "public.jpeg")
        let committed = try Data(contentsOf: index)
        XCTAssertThrowsError(try stale.acceptCapture(capture, file: file))
        XCTAssertThrowsError(try stale.acceptCapture(receipt(), file: file))
        XCTAssertEqual(try Data(contentsOf: index), committed)
        XCTAssertEqual(try db.contents(of: ordinary.id), still)
        try Data().write(to: index)
        XCTAssertThrowsError(try db.acceptCapture(capture, file: file))
        XCTAssertThrowsError(try db.acceptCapture(receipt(), file: file))
        XCTAssertEqual(try Data(contentsOf: index), Data())
    }

    func testRejectsInvalidMetadataAndIndirectOrEmptyFiles() throws {
        let capture = try receipt()
        XCTAssertThrowsError(try db.acceptCapture(receipt(duration: 2), file: file))
        XCTAssertThrowsError(try db.acceptCapture(receipt(format: .movie, duration: .nan), file: file))
        XCTAssertThrowsError(try db.acceptCapture(capture, file: folder))
        let internalFile = try CaptureReceipt(id: UUID(), libraryID: db.identifier(), format: .jpeg,
                                              captured: date, digest: BackupCopy.digest(index))
        XCTAssertThrowsError(try db.acceptCapture(internalFile, file: index))
        let link = folder.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try db.acceptCapture(capture, file: link))
        try Data().write(to: file)
        XCTAssertThrowsError(try db.acceptCapture(receipt(), file: file))
        XCTAssertTrue(db.items.isEmpty)
    }
}
