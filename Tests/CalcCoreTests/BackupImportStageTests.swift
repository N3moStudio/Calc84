import XCTest
@testable import CalcCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

final class BackupImportStageTests: XCTestCase {
    private let fm = FileManager.default
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var root: URL { folder.appendingPathComponent("destination", isDirectory: true) }
    private var index: URL { root.appendingPathComponent("index.enc") }
    private var repo: VaultRepository!
    private var credential: VaultCredential!
    private var header: VaultHeader!
    private var key: SymmetricKey!
    private var original: UUID!
    private let bytes = Data("previous item".utf8)

    override func setUpWithError() throws {
        repo = VaultRepository(root: root)
        try repo.create(password: VaultCode.generateRecovery())
        credential = try repo.credential()
        header = try JSONDecoder().decode(VaultHeader.self, from: Data(contentsOf: root.appendingPathComponent("header.json")))
        key = SymmetricKey(data: credential.key)
        original = try repo.add(data: bytes, name: "protected.txt", contentType: "public.plain-text").id
        try repo.setDeletionProtection(ids: [original], enabled: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: folder) }

    private func url(_ id: UUID, in directory: URL? = nil) -> URL {
        (directory ?? root).appendingPathComponent(id.uuidString + ".enc")
    }

    private func reopen() throws {
        repo.lock()
        repo = VaultRepository(root: root)
        try repo.unlock(credential: credential)
        XCTAssertEqual(try repo.contents(of: original), bytes)
        XCTAssertTrue(repo.items.first { $0.id == original }?.isDeletionProtected == true)
    }

    private func staged() throws -> BackupImportStage {
        // A different process instance. No real personal data or source URLs.
        try BackupImportStage(root: root, library: (header, key), owner: UUID())
    }

    private func published(_ ids: [UUID]) throws -> BackupImportStage {
        var job = try staged()
        for id in ids {
            try Data(repeating: 0x33, count: 123).write(to: url(id, in: job.directory))
        }
        try job.publish(ids: ids, index: Data(contentsOf: index), header: header, key: key)
        return job
    }

    func testChangingPhotoLockOnDiskInvalidatesPendingMoveAndPermanentRemoval() throws {
        let item = try repo.add(data: bytes, name: "second.jpg", contentType: "public.jpeg")
        let stale = VaultRepository(root: root)
        try stale.unlock(credential: credential)
        try repo.setDeletionProtection(ids: [item.id], enabled: true)
        let protected = try Data(contentsOf: index)
        XCTAssertThrowsError(try stale.updateMany(ids: [item.id], deleted: true))
        XCTAssertThrowsError(try stale.remove(id: item.id))
        XCTAssertEqual(try Data(contentsOf: index), protected)
        try reopen()
        XCTAssertTrue(repo.items.first { $0.id == item.id }?.isDeletionProtected == true)
        XCTAssertEqual(try repo.contents(of: item.id), bytes)
    }

    func testPurgeCannotRemoveAnUnownedFileOrDetachAnotherPhotosPreview() throws {
        let photo = try repo.add(data: bytes, name: "second.jpg", contentType: "public.jpeg")
        let thumbnail = try repo.add(data: Data([1, 2, 3]), name: "thumb.jpg", contentType: "public.jpeg")
        try repo.associate(primary: photo.id, companion: nil, thumbnail: thumbnail.id)
        let unknown = UUID()
        try bytes.write(to: url(unknown))
        let saved = try Data(contentsOf: index)
        XCTAssertThrowsError(try repo.removeMany(ids: [unknown, photo.id]))
        XCTAssertThrowsError(try repo.remove(id: thumbnail.id))
        XCTAssertEqual(try Data(contentsOf: index), saved)
        XCTAssertEqual(try Data(contentsOf: url(unknown)), bytes)
        try reopen()
        XCTAssertEqual(try repo.contents(of: photo.id), bytes)
        XCTAssertEqual(try repo.contents(of: thumbnail.id), Data([1, 2, 3]))
    }

    func testInterruptedRemovalResumesOnlyAfterTheExactCommitAndUnlock() throws {
        // The valid earlier index contains only the protected original. Reuse
        // it to simulate an atomic commit that drops the entire second snap.
        let after = try Data(contentsOf: index)
        let photo = try repo.add(data: bytes, name: "second.jpg", contentType: "public.jpeg")
        let thumb = try repo.add(data: Data([4]), name: "thumb.jpg", contentType: "public.jpeg")
        let mov = try repo.add(data: Data([5]), name: "paired.mov", contentType: "com.apple.quicktime-movie")
        try repo.associate(primary: photo.id, companion: mov.id, thumbnail: thumb.id)
        try repo.update(id: photo.id, deleted: true)
        let ids: Set<UUID> = [photo.id, thumb.id, mov.id]
        let before = try Data(contentsOf: index)
        var early = try staged()
        try early.recordRemoval(ids: ids, after: after, header: header, key: key)
        try reopen()
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertFalse(fm.fileExists(atPath: early.directory.path))
        for id in ids { _ = try repo.contents(of: id) }

        var late = try staged()
        try late.recordRemoval(ids: ids, after: after, header: header, key: key)
        repo.lock()
        try VaultRepository.write(after, to: index)
        // Interrupted again, after just the preview was removed.
        try fm.removeItem(at: url(thumb.id))
        XCTAssertThrowsError(try repo.unlock(password: "unrelated disposable recovery"))
        XCTAssertTrue(fm.fileExists(atPath: url(mov.id).path))
        XCTAssertTrue(fm.fileExists(atPath: url(photo.id).path))
        try reopen()
        try reopen()
        XCTAssertEqual(try Data(contentsOf: index), after)
        for id in ids { XCTAssertFalse(fm.fileExists(atPath: url(id).path)) }
        XCTAssertFalse(fm.fileExists(atPath: late.directory.path))
    }

    func testInterruptedRemovalPreservesReplacementsAndUnrelatedFiles() throws {
        let after = try Data(contentsOf: index)
        let item = try repo.add(data: bytes, name: "second.jpg", contentType: "public.jpeg")
        var job = try staged()
        try job.recordRemoval(ids: [item.id], after: after, header: header, key: key)
        repo.lock()
        try VaultRepository.write(after, to: index)
        try fm.moveItem(at: url(item.id), to: folder.appendingPathComponent("held"))
        let replacement = Data(repeating: 0x25, count: bytes.count)
        let unrelated = url(UUID())
        try replacement.write(to: url(item.id))
        try bytes.write(to: unrelated)
        try reopen()
        XCTAssertEqual(try Data(contentsOf: url(item.id)), replacement)
        XCTAssertEqual(try Data(contentsOf: unrelated), bytes)
        XCTAssertFalse(fm.fileExists(atPath: job.directory.path))
    }

    func testRemovalRefusesAmbiguousOwnershipAndReceiptFailure() throws {
        let first = try repo.add(data: bytes, name: "a.jpg", contentType: "public.jpeg")
        let second = try repo.add(data: bytes, name: "b.jpg", contentType: "public.jpeg")
        let thumb = try repo.add(data: Data([1]), name: "thumb.jpg", contentType: "public.jpeg")
        try repo.associate(primary: first.id, companion: nil, thumbnail: thumb.id)
        try repo.associate(primary: second.id, companion: nil, thumbnail: thumb.id)
        let before = try Data(contentsOf: index)
        XCTAssertThrowsError(try repo.remove(id: first.id))
        let blocked = root.appendingPathComponent(".calc84-imports")
        try bytes.write(to: blocked)
        XCTAssertThrowsError(try repo.removeMany(ids: [first.id, second.id]))
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try Data(contentsOf: blocked), bytes)
        try reopen()
        XCTAssertEqual(try repo.contents(of: thumb.id), Data([1]))
        XCTAssertEqual(try repo.contents(of: first.id), bytes)
        XCTAssertEqual(try repo.contents(of: second.id), bytes)
    }

    func testRemovalNeverTreatsAnUnselectedOriginalAsAnAttachment() throws {
        let first = try repo.add(data: bytes, name: "one.jpg", contentType: "public.jpeg")
        let second = try repo.add(data: bytes, name: "two.jpg", contentType: "public.jpeg")
        let valid = repo.items
        for motion in [false, true] {
            var linked = VaultManifest(items: valid)
            let i = try XCTUnwrap(linked.items.firstIndex { $0.id == first.id })
            if motion { linked.items[i].companionID = second.id }
            else { linked.items[i].thumbnailID = second.id }
            let fixture = try VaultCrypto.seal(JSONEncoder().encode(linked), key: key,
                                               context: VaultRepository.context(header, "manifest"))
            try VaultRepository.write(fixture, to: index)
            try reopen()
            XCTAssertThrowsError(try repo.remove(id: first.id))
            XCTAssertEqual(try Data(contentsOf: index), fixture)
            XCTAssertEqual(try repo.contents(of: first.id), bytes)
            XCTAssertEqual(try repo.contents(of: second.id), bytes)
        }
    }

    func testOnlyAuthenticatedUnlockReclaimsUnpublishedAndPartlyMovedImports() throws {
        let before = try Data(contentsOf: index)
        let early = try staged()
        try bytes.write(to: url(UUID(), in: early.directory))
        let ids = [UUID(), UUID(), UUID()]
        let late = try published(ids)
        // The process stopped between same-volume moves.
        try fm.moveItem(at: url(ids[2]), to: url(ids[2], in: late.directory))
        let unrelated = url(UUID())
        try bytes.write(to: unrelated)
        let legacy = folder.appendingPathComponent("stage-" + UUID().uuidString)
        try fm.createDirectory(at: legacy, withIntermediateDirectories: false)
        let other = legacy.appendingPathComponent("other")
        try bytes.write(to: other)
        let active = try BackupImportStage(root: root, library: (header, key))
        defer { active.finish(committed: false) }

        repo.lock()
        XCTAssertThrowsError(try repo.unlock(password: "wrong disposable recovery"))
        XCTAssertTrue(fm.fileExists(atPath: early.directory.path))
        XCTAssertTrue(fm.fileExists(atPath: url(ids[0]).path))
        try reopen()
        try reopen()
        XCTAssertFalse(fm.fileExists(atPath: early.directory.path))
        XCTAssertFalse(fm.fileExists(atPath: late.directory.path))
        XCTAssertTrue(fm.fileExists(atPath: active.directory.path))
        for id in ids { XCTAssertFalse(fm.fileExists(atPath: url(id).path)) }
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try Data(contentsOf: unrelated), bytes)
        XCTAssertEqual(try Data(contentsOf: other), bytes)
    }

    func testCommittedResourcesAndSourceSurviveDeathBeforeCleanup() throws {
        let before = try Data(contentsOf: index)
        let item = try repo.add(data: Data([12, 34]), name: "added", contentType: "public.data")
        var job = try staged()
        // Replay publication with the already committed index and its real ciphertext.
        try fm.moveItem(at: url(item.id), to: url(item.id, in: job.directory))
        try job.publish(ids: [item.id], index: before, header: header, key: key)
        let after = try Data(contentsOf: index)
        try reopen()
        XCTAssertFalse(fm.fileExists(atPath: job.directory.path))
        XCTAssertEqual(try repo.contents(of: item.id), Data([12, 34]))
        XCTAssertEqual(try Data(contentsOf: index), after)
    }

    func testUnknownOrReplacedPathsCannotBeReclaimedAsImportData() throws {
        let replaced = UUID(), linked = UUID(), damaged = UUID()
        _ = try published([replaced])
        try Data("replacement".utf8).write(to: url(replaced), options: .atomic)
        let linkJob = try published([linked])
        try fm.removeItem(at: url(linked))
        try fm.createSymbolicLink(at: url(linked), withDestinationURL: url(original))
        let damagedJob = try published([damaged])
        let marker = damagedJob.directory.deletingLastPathComponent().appendingPathComponent("receipt")
        let sealed = try Data(contentsOf: marker)
        XCTAssertNil(sealed.range(of: Data(damaged.uuidString.utf8)))
        try Data(sealed.dropLast()).write(to: marker, options: .atomic)
        try reopen()
        XCTAssertEqual(try Data(contentsOf: url(replaced)), Data("replacement".utf8))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: url(linked).path), url(original).path)
        XCTAssertTrue(fm.fileExists(atPath: url(damaged).path))
        XCTAssertTrue(fm.fileExists(atPath: damagedJob.directory.path))
        // Retry cleanup after a transient obstacle. No work is replayed.
        try fm.removeItem(at: url(linked))
        try sealed.write(to: marker, options: .atomic)
        try reopen()
        XCTAssertFalse(fm.fileExists(atPath: linkJob.directory.path))
        XCTAssertFalse(fm.fileExists(atPath: url(damaged).path))
    }

    func testChangedDestinationIndexDoesNotAuthorizeAnAmbiguousRollback() throws {
        let orphan = UUID()
        let job = try published([orphan])
        let new = try repo.add(data: Data([9]), name: "new", contentType: "public.data")
        try reopen()
        XCTAssertTrue(fm.fileExists(atPath: job.directory.path))
        XCTAssertTrue(fm.fileExists(atPath: url(orphan).path))
        XCTAssertEqual(try repo.contents(of: new.id), Data([9]))
    }

    func testReplacedWorkFolderIsPreservedAndCleanupRetriesInSameLaunch() throws {
        for setup in [false, true] {
            let target = setup ? folder.appendingPathComponent("fresh") : root
            let job = try BackupImportStage(root: target, library: setup ? nil : (header, key))
            let old = folder.appendingPathComponent(UUID().uuidString)
            try fm.moveItem(at: job.directory, to: old)
            try fm.createDirectory(at: job.directory, withIntermediateDirectories: false)
            let unrelated = job.directory.appendingPathComponent("keep")
            try bytes.write(to: unrelated)
            job.finish(committed: false)
            if setup { BackupImportStage.cleanSetup(at: target) } else { try reopen() }
            XCTAssertEqual(try Data(contentsOf: unrelated), bytes)
            try fm.moveItem(at: job.directory, to: folder.appendingPathComponent(UUID().uuidString))
            try fm.moveItem(at: old, to: job.directory)
            if setup { BackupImportStage.cleanSetup(at: target) } else { try reopen() }
            XCTAssertFalse(fm.fileExists(atPath: job.directory.deletingLastPathComponent().path))
        }
    }

    func testFailureAfterFirstMoveRollsBackOnlyOwnResources() throws {
        let ids = [UUID(), UUID()]
        let previous = try Data(contentsOf: index)
        let active = try BackupImportStage(root: root, library: (header, key))
        defer { active.finish(committed: false) }
        var job = try BackupImportStage(root: root, library: (header, key))
        for id in ids { try bytes.write(to: url(id, in: job.directory)) }
        try Data([9, 8]).write(to: url(ids[1]))
        XCTAssertThrowsError(try job.publish(ids: ids, index: previous, header: header, key: key))
        XCTAssertTrue(fm.fileExists(atPath: url(ids[0]).path))
        let old = folder.appendingPathComponent("preserved")
        try fm.moveItem(at: url(ids[0]), to: old)
        try fm.createSymbolicLink(at: url(ids[0]), withDestinationURL: url(original))
        job.finish(committed: false)
        XCTAssertTrue(fm.fileExists(atPath: job.directory.path))
        try fm.removeItem(at: url(ids[0]))
        try fm.moveItem(at: old, to: url(ids[0]))
        try reopen()
        XCTAssertFalse(fm.fileExists(atPath: url(ids[0]).path))
        XCTAssertEqual(try Data(contentsOf: url(ids[1])), Data([9, 8]))
        XCTAssertTrue(fm.fileExists(atPath: active.directory.path))
        XCTAssertFalse(fm.fileExists(atPath: job.directory.path))
        XCTAssertEqual(try Data(contentsOf: index), previous)
    }

    func testSetupReclaimsOnlyOwnedUnpublishedWorkForThisDestination() throws {
        let target = folder.appendingPathComponent("new")
        let other = folder.appendingPathComponent("other")
        let interrupted = try BackupImportStage(root: target, owner: UUID())
        let active = try BackupImportStage(root: target)
        defer { active.finish(committed: true) }
        let separate = try BackupImportStage(root: other, owner: UUID())
        defer { separate.finish(committed: true) }
        let caller = folder.appendingPathComponent("caller")
        try bytes.write(to: caller)
        try bytes.write(to: interrupted.directory.appendingPathComponent("staged"))
        try fm.createSymbolicLink(at: interrupted.directory.appendingPathComponent("link"), withDestinationURL: caller)
        BackupImportStage.cleanSetup(at: target)
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        XCTAssertFalse(fm.fileExists(atPath: interrupted.directory.path))
        XCTAssertTrue(fm.fileExists(atPath: active.directory.path))
        XCTAssertTrue(fm.fileExists(atPath: separate.directory.path))
        XCTAssertEqual(try Data(contentsOf: caller), bytes)
    }
}
