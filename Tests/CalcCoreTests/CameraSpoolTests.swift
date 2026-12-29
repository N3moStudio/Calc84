import XCTest
@testable import CalcCore

final class CameraSpoolTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let key = Data(repeating: 27, count: 32)
    private let jpeg = Data("Synthetic camera payload only".utf8)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func spool(_ id: UUID) throws -> CameraSpool {
        try CameraSpool(root: root.appendingPathComponent("camera"), libraryID: id, key: key)
    }

    func testLockedDestinationAndOtherLibraryCannotOpenPendingShot() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        let queue = try spool(credential.id)
        let shot = try queue.reserve(movie: false, captured: Date())
        try queue.stageJPEG(jpeg, id: shot.id)
        try queue.seal(shot.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shot.source.path))
        let media = shot.source.deletingLastPathComponent().appendingPathComponent("media")
        XCTAssertNil(try Data(contentsOf: media).range(of: jpeg))
        let other = VaultEngine(root: root.appendingPathComponent("other"))
        _ = try await other.create(password: VaultCode.generateRecovery())
        await engine.lock()
        for wrong in [engine, other] {
            do {
                _ = try await queue.transfer(shot.id, into: wrong)
                XCTFail("A locked or unrelated library must not accept the shot")
            } catch VaultError.locked {}
        }
        let resumed = try spool(credential.id)
        XCTAssertEqual(try resumed.pending(), [shot.id])
        _ = try await engine.unlock(credential: credential)
        let accepted = try await resumed.transfer(shot.id, into: engine)
        XCTAssertEqual(accepted, .imported)
        let local = try await engine.contents(id: shot.id)
        XCTAssertEqual(local, jpeg)
        XCTAssertTrue(try resumed.pending().isEmpty)
        await engine.lock()
        let items = try await engine.unlock(credential: credential)
        XCTAssertEqual(items.count, 1)
        XCTAssertTrue(items[0].isPreviewHidden)
        let policies = try await engine.cloudPreferences()
        for provider in CloudProvider.backupProviders {
            XCTAssertEqual(policies[provider].blocked, [shot.id])
        }
    }

    func testMovieSurvivesHalfFinishedSealingAndLostAcceptanceReply() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("vault"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        let queue = try spool(credential.id)
        let movie = Data(repeating: 48, count: VaultLimits.chunkBytes * 3 + 37)
        let shot = try queue.reserve(movie: true, captured: Date())
        try movie.write(to: shot.source)
        try jpeg.write(to: shot.source.deletingLastPathComponent().appendingPathComponent("media"))
        let next = try spool(credential.id)
        XCTAssertFalse(try next.abandonIfEmpty(shot.id))
        XCTAssertFalse(next.isSealed(shot.id))
        let copy = root.appendingPathComponent("original")
        try movie.write(to: copy)
        try next.seal(shot.id, duration: 15)
        let receipt = try CaptureReceipt(id: shot.id, libraryID: credential.id, format: .movie,
                                         captured: shot.captured, duration: 15, digest: BackupCopy.digest(copy))
        _ = try await engine.acceptCapture(receipt, file: copy)
        await engine.lock()
        _ = try await engine.unlock(credential: credential)
        let replay = try await next.transfer(shot.id, into: engine)
        XCTAssertEqual(replay, .alreadyPresent)
        XCTAssertTrue(try next.pending().isEmpty)
        let local = try await engine.contents(id: shot.id)
        XCTAssertEqual(local, movie)
        await engine.lock()
        let restored = try await engine.unlock(credential: credential)
        XCTAssertEqual(restored.map(\.id), [shot.id])
        XCTAssertEqual(restored.first?.duration, 15)
    }

    func testInterruptedSealingKeepsSourceAndRetiredCopiesDoNotReappear() async throws {
        let account = UUID()
        let queue = try spool(account)
        let shot = try queue.reserve(movie: false, captured: Date())
        try queue.stageJPEG(jpeg, id: shot.id)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try queue.seal(shot.id)
        }
        do { try await task.value; XCTFail("A cancelled seal cannot report success") }
        catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: shot.source), jpeg)
        XCTAssertThrowsError(try queue.stageJPEG(Data([4]), id: shot.id))
        let noFile = try queue.reserve(movie: true, captured: Date())
        XCTAssertTrue(try queue.abandonIfEmpty(noFile.id))
        let noBytes = try queue.reserve(movie: true, captured: Date())
        try Data().write(to: noBytes.source)
        XCTAssertTrue(try queue.abandonIfEmpty(noBytes.id))
        CameraSpool.cleanWorkingCopies(in: root.appendingPathComponent("camera"))
        XCTAssertEqual(try queue.pending(), [shot.id])
        XCTAssertFalse(try queue.abandonIfEmpty(shot.id))
        try queue.seal(shot.id)
        XCTAssertTrue(queue.isSealed(shot.id))
    }

    func testBadCiphertextAndSwappedCommitKeepBothReceiptsForRetry() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("vault"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        let queue = try spool(credential.id)
        let first = try queue.reserve(movie: false, captured: Date())
        let second = try queue.reserve(movie: false, captured: Date())
        for shot in [first, second] {
            try queue.stageJPEG(jpeg, id: shot.id)
            try queue.seal(shot.id)
        }
        func file(_ entry: CameraSpool.Shot, _ name: String) -> URL {
            entry.source.deletingLastPathComponent().appendingPathComponent(name)
        }
        let other = try Data(contentsOf: file(first, "commit"))
        try other.write(to: file(second, "commit"))
        var altered = try Data(contentsOf: file(first, "media"))
        altered[altered.count - 1] ^= 1
        try altered.write(to: file(first, "media"))
        for entry in [first, second] {
            do {
                _ = try await queue.transfer(entry.id, into: engine)
                XCTFail("A changed payload or receipt must remain pending")
            } catch VaultError.wrongPasswordOrDamaged {}
        }
        XCTAssertEqual(Set(try queue.pending()), [first.id, second.id])
        await engine.lock()
        let items = try await engine.unlock(credential: credential)
        XCTAssertTrue(items.isEmpty)
        let work = root.appendingPathComponent("camera/Work")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.path), [])
    }
}
