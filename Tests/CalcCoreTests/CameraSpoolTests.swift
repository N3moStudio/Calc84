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
                _ = try await queue.transfer(shot.id, into: wrong) { _, _ in
                    XCTFail("A locked or unrelated destination must not generate a preview")
                    return nil
                }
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
        let thumbnail = Data("movie thumbnail".utf8)
        _ = try await engine.acceptCapture(receipt, file: copy, thumbnail: thumbnail)
        _ = try await engine.setPreviewHidden(ids: [shot.id], enabled: false)
        _ = try await engine.update(id: shot.id, favorite: true, deleted: true)
        await engine.lock()
        let prior = try await engine.unlock(credential: credential)
        let replay = try await next.transfer(shot.id, into: engine) { _, _ in
            XCTFail("A lost reply must not create a second preview")
            return nil
        }
        XCTAssertEqual(replay, .alreadyPresent)
        XCTAssertTrue(try next.pending().isEmpty)
        let local = try await engine.contents(id: shot.id)
        XCTAssertEqual(local, movie)
        await engine.lock()
        let restored = try await engine.unlock(credential: credential)
        XCTAssertEqual(restored, prior)
        XCTAssertEqual(restored.count, 2)
        let primary = try XCTUnwrap(restored.first(where: { $0.id == shot.id }))
        XCTAssertFalse(primary.isPreviewHidden)
        XCTAssertNotNil(primary.deletedAt)
        XCTAssertEqual(primary.duration, 15)
        let preview = try await engine.contents(id: XCTUnwrap(primary.thumbnailID))
        XCTAssertEqual(preview, thumbnail)
    }

    func testAuthenticatedPreviewsStayHiddenAndOutOfCloudUntilOwnersChangeTheirChoices() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("vault"))
        let password = VaultCode.generateRecovery()
        _ = try await engine.create(password: password)
        let credential = try await engine.credential()
        let queue = try spool(credential.id)
        for provider in CloudProvider.backupProviders {
            try await engine.setCloudPolicy(.init(mode: .automatic), provider: provider)
        }
        var ids = Set<UUID>()
        let thumb = Data("synthetic preview".utf8)
        for movie in [true, false] {
            let shot = try queue.reserve(movie: movie, captured: Date())
            ids.insert(shot.id)
            if movie { try Data(repeating: 29, count: 3200).write(to: shot.source) }
            else { try queue.stageJPEG(jpeg, id: shot.id) }
            try queue.seal(shot.id, duration: movie ? 1.5 : nil)
            let accepted = try await queue.transfer(shot.id, into: engine) { source, type in
                XCTAssertEqual(source.pathExtension, movie ? "mov" : "jpg")
                XCTAssertEqual(type, movie ? "com.apple.quicktime-movie" : "public.jpeg")
                return thumb
            }
            XCTAssertEqual(accepted, .imported)
        }
        let items = try await engine.currentItems()
        XCTAssertEqual(items.count, 4)
        let originals = items.filter(\.visible)
        XCTAssertEqual(Set(originals.map(\.id)), ids)
        for item in originals {
            XCTAssertTrue(item.isPreviewHidden)
            let id = try XCTUnwrap(item.thumbnailID)
            XCTAssertTrue(items.contains { $0.id == id && $0.isThumbnail == true && !$0.visible })
            let stored = try await engine.contents(id: id)
            XCTAssertEqual(stored, thumb)
        }
        try await engine.verifyImportedCopies(Array(ids))
        let file = root.appendingPathComponent("archive.calc84backup")
        try await engine.export(to: file)
        let second = VaultEngine(root: root.appendingPathComponent("restored"))
        let restored = try await second.restore(from: file, password: password)
        XCTAssertEqual(restored, items)
        let nowVisible = try await engine.setPreviewHidden(ids: ids, enabled: false)
        XCTAssertTrue(nowVisible.filter(\.visible).allSatisfy { !$0.isPreviewHidden && $0.thumbnailID != nil })
        for provider in CloudProvider.backupProviders {
            let plan = try await engine.cloudPlan(provider: provider)
            XCTAssertTrue(plan.itemIDs.isEmpty && plan.snapshot.records.isEmpty && plan.sources.isEmpty)
        }
    }

    func testLockDuringThumbnailKeepsShotAndFailedPreviewNeverBlocksOriginal() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("vault"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        let queue = try spool(credential.id)
        let shot = try queue.reserve(movie: false, captured: Date())
        try queue.stageJPEG(jpeg, id: shot.id)
        try queue.seal(shot.id)
        do {
            _ = try await queue.transfer(shot.id, into: engine) { _, _ in
                await engine.lock()
                return Data([1])
            }
            XCTFail("Losing access while preparing a preview must stop publication")
        } catch VaultError.locked {}
        XCTAssertEqual(try queue.pending(), [shot.id])
        let prior = try await engine.unlock(credential: credential)
        XCTAssertTrue(prior.isEmpty)
        let result = try await queue.transfer(shot.id, into: engine) { _, _ in nil }
        XCTAssertEqual(result, .imported)
        let items = try await engine.currentItems()
        XCTAssertEqual(items.map(\.id), [shot.id])
        XCTAssertNil(items.first?.thumbnailID)
        XCTAssertEqual(items.first?.isPreviewHidden, true)
        let data = try await engine.contents(id: shot.id)
        XCTAssertEqual(data, jpeg)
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
