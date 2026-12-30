import XCTest
import UIKit
import CryptoKit
import CalcCore
@testable import Calc84

/// Exercises the production review model with real encryption and disposable
/// archives. No authentication bypass or fixture path is installed in the app.
@MainActor
final class BackupReviewTests: XCTestCase {
    private var root: URL!
    private let secret = "disposable review recovery password"
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func archive(damaged: Bool, organized: Bool = false) throws -> URL {
        let source = VaultRepository(root: root.appendingPathComponent(UUID().uuidString))
        try source.create(password: secret)
        let first = try source.add(data: Data("intact original".utf8), name: "intact.txt", contentType: "public.plain-text")
        let bad = try source.add(data: Data("second original".utf8), name: "second.txt", contentType: "public.plain-text")
        if organized { try source.organize(ids: [first.id, bad.id], albums: ["Garden"], tags: ["beach"], mode: .add) }
        let url = root.appendingPathComponent(UUID().uuidString + ".calc84backup")
        try source.exportBackup(to: url)
        if damaged {
            let key = SymmetricKey(data: try source.credential().key)
            let opened = try Calc84BackupArchive.read(url) { _ in key }
            let index = try XCTUnwrap(opened.records.firstIndex { $0.id == bad.id })
            let offset = Int(opened.bodyStart) + opened.records.prefix(index).reduce(0) { $0 + $1.bytes }
            var bytes = try Data(contentsOf: url)
            bytes[offset + opened.records[index].bytes / 2] ^= 1
            try bytes.write(to: url)
        }
        return url
    }
    private func settle(_ review: BackupReviewModel) async throws {
        for _ in 0..<1200 {
            if !review.working { return }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTFail("Review operation did not finish")
        throw NSError(domain: "BackupReviewTests", code: 1)
    }
    private func clear(_ review: BackupReviewModel) async throws {
        review.clear(); try await settle(review)
        XCTAssertFalse(review.readyToImport)
        XCTAssertNil(review.backupCreatedAt)
        XCTAssertNil(review.credential)
        XCTAssertNil(review.recoveryReport)
        XCTAssertTrue(review.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: review.root.path))
    }
    func testBatchKeepsEarlierFileThroughCancellationWrongKeyAndAdditionalSelection() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("live"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let picker = BackupInputModel(), review = BackupReviewModel(), batch = BackupBatch()
        let first = BackupSelection(try archive(damaged: false, organized: true))
        let second = BackupSelection(try archive(damaged: false, organized: true))
        review.prepare(first, key: secret)
        try await settle(review)
        try await batch.append(XCTUnwrap(review.takeVerified(file: first)), to: engine)
        let saved = batch.selected
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(batch.organization?.tags, ["beach"])
        picker.choose(.file)
        picker.pickedCopies([], for: try XCTUnwrap(picker.request))
        XCTAssertEqual(batch.selected, saved)
        review.prepare(second, key: "unrelated test key")
        try await settle(review)
        XCTAssertFalse(review.readyToImport)
        XCTAssertEqual(batch.selected, saved)
        try await clear(review)
        review.prepare(second, key: secret)
        try await settle(review)
        try await batch.append(XCTUnwrap(review.takeVerified(file: second)), to: engine)
        let plan = try XCTUnwrap(batch.plan)
        XCTAssertEqual(plan.incoming.count, 4)
        XCTAssertEqual(batch.selected, saved)
        XCTAssertEqual(batch.organization?.skipped, 2)
        XCTAssertEqual(batch.organization?.albums.first?.additions, 2)
        let match = try XCTUnwrap(plan.matches.first)
        let copy = try XCTUnwrap(match.copies.last)
        batch.toggle(copy, in: match)
        XCTAssertEqual(batch.selected, saved)
        batch.setSkipping(false)
        XCTAssertEqual(batch.selected, saved)
        batch.toggle(copy, in: match)
        XCTAssertEqual(batch.selected.count, 3)
        for _ in 0..<200 where batch.refreshingOrganization { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(batch.refreshingOrganization)
        XCTAssertEqual(batch.organization?.skipped, 0)
        XCTAssertEqual(batch.organization?.albums.first?.additions, 3)
        batch.setSkipping(true)
        batch.setSkipping(false)
        batch.setSkipping(true)
        XCTAssertEqual(batch.selected, saved)
        for _ in 0..<200 where batch.refreshingOrganization { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(batch.refreshingOrganization)
        XCTAssertEqual(batch.organization, plan.organizationPreview(selected: saved, skipDuplicates: true))
        let result = try await engine.importReview(plan, selected: batch.selected, skipDuplicates: true)
        XCTAssertEqual(result.added, 2)
        batch.clear()
        XCTAssertNil(batch.plan)
        XCTAssertNil(batch.organization)
        XCTAssertTrue(batch.files.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.url.path))
    }

    func testMultiplePickerCopiesStayQueuedUntilIndividuallyProcessed() async throws {
        let picker = BackupInputModel()
        let first = BackupSelection(try archive(damaged: false))
        let second = BackupSelection(try archive(damaged: false))
        picker.choose(.file)
        picker.pickedCopies([first, second], for: try XCTUnwrap(picker.request))
        for _ in 0..<600 where picker.working { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(picker.backup?.sourceURL, first.url)
        XCTAssertEqual(picker.remaining.map(\.sourceURL), [second.url])
        let staged = try XCTUnwrap(picker.remaining.first)
        XCTAssertNotEqual(staged.url, second.url)
        XCTAssertEqual(try Data(contentsOf: staged.url), try Data(contentsOf: second.url))
        picker.nextCopy()
        for _ in 0..<600 where picker.working { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(picker.backup?.sourceURL, second.url)
        XCTAssertTrue(picker.remaining.isEmpty)
    }

    func testCloudExclusionsKeepEachProviderSeparateAndSurviveCellReuse() {
        let a = UUID()
        var status = BackupIndicators(enabled: true, approved: [.mega, .koofr], excluded: [.mega: [a]])
        XCTAssertEqual(status.exclusions(a), [.mega])
        XCTAssertEqual(status.status(a), .waiting)
        status.excluded[.koofr] = [a]
        XCTAssertEqual(status.status(a), .none)
        let cell = MemoryCell(frame: .init(x: 0, y: 0, width: 80, height: 80))
        cell.showBackup(status.status(a), excluded: status.exclusions(a))
        XCTAssertEqual(cell.accessibilityValue, "Cloud Lock, Never upload to MEGA or Koofr")
        cell.prepareForReuse()
        XCTAssertNil(cell.accessibilityValue)
        status.enabled = false
        XCTAssertEqual(status.exclusions(a), [.mega, .koofr])
        cell.showBackup(.transferring, excluded: [.mega])
        XCTAssertEqual(cell.accessibilityValue, "Never upload to MEGA, Backing up")
    }

    func testOnlyUnverifiedAndActivePhotosShowBackupIndicators() {
        let a = UUID(), b = UUID(), c = UUID()
        var status = BackupIndicators(enabled: true, verified: [a], transferring: b)
        XCTAssertEqual(status.status(a), .none)
        XCTAssertEqual(status.status(b), .transferring)
        XCTAssertEqual(status.status(c), .waiting)
        status.enabled = false
        XCTAssertEqual(status.status(b), .none)
        XCTAssertEqual(status.status(c), .none)
    }

    func testNormalVerifiedRestoreBecomesReady() async throws {
        let url = try archive(damaged: false), original = try Data(contentsOf: url)
        let review = BackupReviewModel(); defer { review.clear() }
        review.prepare(BackupSelection(url), key: secret)
        try await settle(review)
        XCTAssertNil(review.error)
        XCTAssertTrue(review.readyToImport)
        let created = try XCTUnwrap(review.backupCreatedAt)
        XCTAssertTrue(BackupCreationDate.label(created).hasPrefix("Backup created "))
        XCTAssertEqual(BackupCreationDate.label(nil), "Backup date unavailable")
        XCTAssertNotNil(review.credential)
        XCTAssertEqual(review.items.count, 2)
        XCTAssertNil(review.recoveryReport)
        XCTAssertFalse(review.partialRecovery)
        XCTAssertEqual(try Data(contentsOf: url), original)
        try await clear(review)
    }
    func testDamagedRestoreRequiresExplicitRecoveryAndConfirmation() async throws {
        let url = try archive(damaged: true), original = try Data(contentsOf: url)
        let review = BackupReviewModel(); defer { review.clear() }
        review.prepare(BackupSelection(url), key: secret)
        try await settle(review)
        XCTAssertNotNil(review.error)
        XCTAssertTrue(review.canRecover)
        XCTAssertNil(review.backupCreatedAt)
        XCTAssertFalse(review.readyToImport)
        XCTAssertNil(review.credential)
        review.prepare(BackupSelection(url), key: secret, recoverIntact: true)
        try await settle(review)
        let report = try XCTUnwrap(review.recoveryReport)
        XCTAssertNotNil(report.backupCreatedAt)
        XCTAssertEqual(review.backupCreatedAt, report.backupCreatedAt)
        XCTAssertEqual(report.skippedItemCount, 1)
        XCTAssertEqual(report.damagedResourceCount, 1)
        XCTAssertEqual(review.items.map(\.name), ["intact.txt"])
        XCTAssertFalse(review.readyToImport, "Scanning alone must never authorize partial import")
        XCTAssertNil(review.credential)
        XCTAssertTrue(review.partialRecovery)
        review.confirmRecovery()
        XCTAssertTrue(review.readyToImport)
        XCTAssertNotNil(review.credential)
        XCTAssertNil(review.recoveryReport)
        XCTAssertEqual(try Data(contentsOf: url), original)
        try await clear(review)
    }
    func testCancelStagedRecoveryClearsOnlyReviewAndCannotConfirmLater() async throws {
        let url = try archive(damaged: true), original = try Data(contentsOf: url)
        let review = BackupReviewModel(); defer { review.clear() }
        review.prepare(BackupSelection(url), key: secret, recoverIntact: true)
        try await settle(review)
        XCTAssertNotNil(review.recoveryReport)
        try await clear(review)
        review.confirmRecovery()
        XCTAssertFalse(review.readyToImport)
        XCTAssertNil(review.credential)
        XCTAssertEqual(try Data(contentsOf: url), original)
        // Cancellation is retryable; it must not invalidate the original archive.
        review.prepare(BackupSelection(url), key: secret, recoverIntact: true)
        try await settle(review)
        XCTAssertNotNil(review.recoveryReport)
        XCTAssertFalse(review.readyToImport)
        try await clear(review)
    }
    func testWrongKeyAndImmediateCancellationNeverAuthorizeRecovery() async throws {
        let url = try archive(damaged: true), original = try Data(contentsOf: url)
        let review = BackupReviewModel(); defer { review.clear() }
        review.prepare(BackupSelection(url), key: "incorrect recovery password", recoverIntact: true)
        try await settle(review)
        XCTAssertNotNil(review.error)
        XCTAssertNil(review.recoveryReport)
        review.confirmRecovery()
        XCTAssertNil(review.credential)
        XCTAssertFalse(review.readyToImport)
        review.prepare(BackupSelection(url), key: secret, recoverIntact: true)
        // Invalidate before the asynchronous restore can publish a credential.
        try await clear(review)
        XCTAssertFalse(review.readyToImport)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }
}
