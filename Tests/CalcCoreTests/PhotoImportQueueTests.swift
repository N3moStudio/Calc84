import XCTest
@testable import CalcCore

final class PhotoImportQueueTests: XCTestCase {
    private var folder: URL!
    private var source: URL!
    private var vault: URL!
    private var engine: VaultEngine!
    private let password = "disposable library recovery"
    private let bytes = Data("unmodified photo bytes".utf8)
    private var journal: URL { vault.appendingPathComponent("photo-import.enc") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        vault = folder.appendingPathComponent("library")
        source = folder.appendingPathComponent("source.jpg")
        try bytes.write(to: source)
        engine = VaultEngine(root: vault)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func expectFailure(_ block: () async throws -> Void, line: UInt = #line) async {
        do { try await block(); XCTFail("Unexpectedly accepted a stale or invalid request", line: line) }
        catch { }
    }

    func testAddingAnotherSelectionKeepsUnavailableItemsAndRejectsStaleOrOverfullPicks() async throws {
        _ = try await engine.create(password: password)
        let original = try await engine.startPhotoImport(["saved", "pending"] + Array(repeating: nil, count: 248))
        _ = try await engine.addPhoto(original.remaining[0], batchID: original.id, file: source,
                                      name: "A.jpg", contentType: "public.jpeg")
        let expanded = try await engine.extendPhotoImport(original.id, with: ["pending", "new", "new", "saved"])
        XCTAssertEqual(expanded.total, 251)
        XCTAssertEqual(expanded.completed, 1)
        XCTAssertEqual(Array(expanded.remaining.dropLast()), Array(original.remaining.dropFirst()))
        let new = try XCTUnwrap(expanded.remaining.last)
        XCTAssertEqual(new.assetID, "new")
        await expectFailure { _ = try await self.engine.extendPhotoImport(UUID(), with: ["stale"]) }
        await expectFailure { _ = try await self.engine.extendPhotoImport(original.id, with: Array(repeating: nil, count: 251)) }
        await expectFailure {
            let tooLarge = (0..<250).map { String($0) + String(repeating: "\u{0001}", count: 500) }
            _ = try await self.engine.extendPhotoImport(original.id, with: tooLarge)
        }
        let stillPending = try await engine.pendingPhotoImport()
        XCTAssertEqual(stillPending, expanded)
        _ = try await engine.addPhoto(new, batchID: original.id, file: source, name: "B.jpg", contentType: "public.jpeg",
                                      reselected: true, originalPickerToken: true)
        await engine.lock()
        engine = VaultEngine(root: vault)
        let saved = try await engine.unlock(password: password)
        XCTAssertEqual(Set(saved.map(\.id)), [original.remaining[0].id, new.id])
        let after = try await engine.pendingPhotoImport()
        XCTAssertEqual(after?.remaining, Array(original.remaining.dropFirst()))
    }

    func testAnonymousDuplicateAddedThroughPlusDoesNotCreatePhantomProgress() async throws {
        _ = try await engine.create(password: password)
        let original = try await engine.startPhotoImport([nil, nil])
        _ = try await engine.addPhoto(original.remaining[0], batchID: original.id, file: source,
                                      name: "A.jpg", contentType: "public.jpeg")
        let expanded = try await engine.extendPhotoImport(original.id, with: [nil])
        let extra = try XCTUnwrap(expanded.remaining.last)
        XCTAssertNotEqual(extra, original.remaining[1])
        do {
            _ = try await engine.addPhoto(extra, batchID: original.id, file: source, name: "new-picker.jpg",
                                          contentType: "public.jpeg", reselected: true)
            XCTFail("Repeated photo was accepted on a fresh pick")
        } catch PhotoReselectionError.alreadySaved {}
        let unknown = try await engine.pendingPhotoImport()
        XCTAssertEqual(unknown, expanded, "An anonymous re-selection cannot identify the new slot")
        do {
            _ = try await engine.addPhoto(extra, batchID: original.id, file: source, name: "C.jpg",
                                          contentType: "public.jpeg", reselected: true, originalPickerToken: true)
            XCTFail("Repeated photo was accepted")
        } catch PhotoReselectionError.alreadySaved {}
        let after = try await engine.pendingPhotoImport()
        XCTAssertEqual(after?.total, 2)
        XCTAssertEqual(after?.remaining, [original.remaining[1]])

        let known = try await engine.extendPhotoImport(original.id, with: ["same-id-after-reopen"])
        await engine.lock()
        engine = VaultEngine(root: vault)
        _ = try await engine.unlock(password: password)
        do {
            _ = try await engine.addPhoto(XCTUnwrap(known.remaining.last), batchID: original.id,
                file: source, name: "A-again.jpg", contentType: "public.jpeg", reselected: true)
            XCTFail("Repeated photo was accepted after reopening")
        } catch PhotoReselectionError.alreadySaved {}
        let reopened = try await engine.pendingPhotoImport()
        XCTAssertEqual(reopened, after)
    }

    func testReopenAfterLastWriteBeforeAcknowledgementDoesNotRepeatIt() async throws {
        _ = try await engine.create(password: password)
        let queue = try await engine.startPhotoImport(["before", "second", "after"])
        let slots = queue.remaining
        let pendingBeforeCommit = try Data(contentsOf: journal)
        for slot in [slots[0], slots[2]] {
            _ = try await engine.addPhoto(slot, batchID: queue.id, file: source, name: "photo", contentType: "public.jpeg")
        }
        await engine.lock()
        // Even the original queue can be reconciled solely from the committed IDs.
        try pendingBeforeCommit.write(to: journal, options: .atomic)
        engine = VaultEngine(root: vault)
        let prior = try await engine.unlock(password: password)
        XCTAssertEqual(Set(prior.map(\.id)), [slots[0].id, slots[2].id])
        let interrupted = try await engine.photoImportStatus(acknowledge: false)
        XCTAssertEqual(interrupted?.recoveredCommit, true)
        await engine.lock()
        _ = try await engine.unlock(password: password)
        let recovered = try await engine.photoImportStatus()
        XCTAssertEqual(recovered?.recoveredCommit, true)
        let reread = try await engine.photoImportStatus()
        XCTAssertEqual(reread?.recoveredCommit, false, "An already acknowledged batch must not age a later backup")
        let progress = recovered?.queue
        XCTAssertEqual(progress?.completed, 2)
        XCTAssertEqual(progress?.remaining, [slots[1]])
        await expectFailure {
            _ = try await self.engine.addPhoto(slots[0], batchID: queue.id, file: self.source,
                                               name: "again", contentType: "public.jpeg")
        }
        let all = try await engine.addPhoto(slots[1], batchID: queue.id, file: source, name: "photo",
                                            contentType: "public.jpeg", thumbnail: Data([2]))
        XCTAssertEqual(all.filter(\.visible).count, 3)
        await engine.lock()
        _ = try await engine.unlock(password: password)
        let finished = try await engine.pendingPhotoImport()
        XCTAssertEqual(finished?.remaining, [])
        XCTAssertEqual(finished?.completed, 3)
        try await engine.finishPhotoImport(queue.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testCanceledQueueRetainsSavedItemsAndCannotFinishTheNextBatch() async throws {
        _ = try await engine.create(password: password)
        let first = try await engine.startPhotoImport(["first", "second"])
        let slot = first.remaining[0]
        _ = try await engine.addPhoto(slot, batchID: first.id, file: source, name: "saved", contentType: "public.jpeg")
        await expectFailure { _ = try await self.engine.startPhotoImport(["replacement"]) }
        try await engine.finishPhotoImport(first.id)
        let next = try await engine.startPhotoImport(["second"])
        await expectFailure { try await self.engine.finishPhotoImport(first.id) }
        await expectFailure {
            _ = try await self.engine.addPhoto(first.remaining[1], batchID: next.id, file: self.source,
                                               name: "stale", contentType: "public.jpeg")
        }
        let pending = try await engine.pendingPhotoImport()
        XCTAssertEqual(pending, next)
        let saved = try await engine.contents(id: slot.id)
        XCTAssertEqual(saved, bytes)
    }

    func testPhotoIdentifiersAreLocalProtectedAndDoNotTravelInBackups() async throws {
        _ = try await engine.create(password: password)
        let identifier = "synthetic-exclusive-photo-asset"
        let queue = try await engine.startPhotoImport([identifier, nil])
        XCTAssertNil(try Data(contentsOf: journal).range(of: Data(identifier.utf8)))
        let backup = folder.appendingPathComponent("transfer.calc84backup")
        try await engine.export(to: backup)
        let destination = VaultEngine(root: folder.appendingPathComponent("another"))
        _ = try await destination.restore(from: backup, password: password)
        let absent = try await destination.pendingPhotoImport()
        XCTAssertNil(absent)
        await engine.lock()
        await expectFailure { _ = try await self.engine.pendingPhotoImport() }
        await expectFailure { try await self.engine.finishPhotoImport(queue.id) }
        _ = try await engine.unlock(password: password)
        let resumed = try await engine.pendingPhotoImport()
        XCTAssertEqual(resumed, queue)
        XCTAssertEqual(resumed?.remaining.map(\.assetID), [identifier, nil])
    }

    func testUnreadableQueueNeverReplacesExistingLibraryOrProgress() async throws {
        _ = try await engine.create(password: password)
        let prior = try await engine.add(data: bytes, name: "before", contentType: "public.jpeg")
        _ = try await engine.startPhotoImport(["first"])
        let good = try Data(contentsOf: journal)
        try Data(good.dropLast()).write(to: journal, options: .atomic)
        await engine.lock()
        let after = try await engine.unlock(password: password)
        XCTAssertEqual(after, prior)
        await expectFailure { _ = try await self.engine.pendingPhotoImport() }
        await expectFailure { _ = try await self.engine.startPhotoImport(["new"]) }
        XCTAssertEqual(try Data(contentsOf: journal), Data(good.dropLast()))
        try good.write(to: journal, options: .atomic)
        let pending = try await engine.pendingPhotoImport()
        XCTAssertEqual(pending?.remaining.first?.assetID, "first")
    }

    func testDamagedStagingCopyThatLooksLikeADuplicateKeepsTheNewSlot() async throws {
        _ = try await engine.create(password: password)
        let base = try await engine.startPhotoImport([nil, "pending"])
        _ = try await engine.addPhoto(base.remaining[0], batchID: base.id, file: source, name: "first",
            contentType: "public.jpeg", companion: source)
        let expanded = try await engine.extendPhotoImport(base.id, with: ["added"])
        let slot = try XCTUnwrap(expanded.remaining.last)
        let digest = try BackupCopy.digest(source)
        let other = Data(digest.map { $0 ^ 1 })
        for expected in [PhotoSourceDigests(primary: other, motion: digest),
                         PhotoSourceDigests(primary: digest, motion: other),
                         PhotoSourceDigests(primary: digest, motion: nil)] {
            do {
                _ = try await engine.addPhoto(slot, batchID: base.id, file: source, name: "second",
                    contentType: "public.jpeg", companion: source, reselected: true, sourceDigests: expected)
                XCTFail("Accepted bytes that differ from the Photos delivery")
            } catch CocoaError.fileReadCorruptFile {}
            let current = try await engine.pendingPhotoImport()
            XCTAssertEqual(current, expanded)
        }
        do {
            _ = try await engine.addPhoto(slot, batchID: base.id, file: source, name: "exact duplicate",
                contentType: "public.jpeg", companion: source, reselected: true,
                sourceDigests: .init(primary: digest, motion: digest))
            XCTFail("Repeated photo was added")
        } catch PhotoReselectionError.alreadySaved {}
        let remaining = try await engine.pendingPhotoImport()
        XCTAssertEqual(remaining?.remaining, [base.remaining[1]])
    }

    func testChangedStagingBytesCannotBecomeACommittedPhotoOrMotion() async throws {
        _ = try await engine.create(password: password)
        let motion = folder.appendingPathComponent("motion.mov")
        let movie = Data(repeating: 37, count: VaultLimits.chunkBytes + 1)
        try movie.write(to: motion)
        let expected = PhotoSourceDigests(primary: try BackupCopy.digest(source), motion: try BackupCopy.digest(motion))
        let queue = try await engine.startPhotoImport(["pair"])
        let first = queue.remaining[0]
        func save(_ companion: URL?) async throws -> [VaultItem] {
            try await engine.addPhoto(first, batchID: queue.id, file: source, name: "test",
                contentType: "public.jpeg", companion: companion, thumbnail: Data([1]), sourceDigests: expected)
        }
        for change in 0..<3 {
            try (change == 0 ? Data(repeating: 0, count: bytes.count) : bytes).write(to: source)
            try (change == 1 ? Data(repeating: 1, count: movie.count) : movie).write(to: motion)
            do {
                _ = try await save(change == 2 ? nil : motion)
                XCTFail("Accepted changed or missing media")
            } catch CocoaError.fileReadCorruptFile {}
            await engine.lock()
            engine = VaultEngine(root: vault)
            let prior = try await engine.unlock(password: password)
            XCTAssertTrue(prior.isEmpty)
            let current = try await engine.pendingPhotoImport()
            XCTAssertEqual(current, queue)
        }
        let committed = try await save(motion)
        XCTAssertEqual(committed.count, 3)
        try await engine.verifyImportedCopies([first.id])
        let primary = try await engine.contents(id: first.id)
        let companion = try await engine.contents(id: XCTUnwrap(committed.first(where: { $0.isCompanion == true })).id)
        XCTAssertEqual(primary, bytes)
        XCTAssertEqual(companion, movie)
    }

    func testEmptyStillVideoAndLiveMotionStayPendingAndCanBeRetried() async throws {
        _ = try await engine.create(password: password)
        let empty = folder.appendingPathComponent("empty")
        try Data().write(to: empty)
        let batch = try await engine.startPhotoImport(["still", "movie", "live", "other"])
        let slots = batch.remaining
        for index in 0..<3 {
            do {
                _ = try await engine.addPhoto(slots[index], batchID: batch.id, file: index == 2 ? source : empty,
                                              name: "test", contentType: index == 1 ? "public.movie" : "public.jpeg",
                                              companion: index == 2 ? empty : nil, thumbnail: Data([1]))
                XCTFail("Accepted an empty resource")
            } catch CocoaError.fileReadCorruptFile {}
        }
        let items = try await engine.addPhoto(slots[3], batchID: batch.id, file: source, name: "other", contentType: "public.jpeg")
        XCTAssertEqual(items.map(\.id), [slots[3].id])
        await engine.lock()
        engine = VaultEngine(root: vault)
        _ = try await engine.unlock(password: password)
        let current = try await engine.pendingPhotoImport()
        XCTAssertEqual(current?.remaining, Array(slots.prefix(3)))
        for slot in slots.prefix(3) {
            _ = try await engine.addPhoto(slot, batchID: batch.id, file: source, name: "retry",
                contentType: "public.jpeg", companion: slot == slots[2] ? source : nil, reselected: true)
        }
        try await engine.verifyImportedCopies(slots.map(\.id))
    }

    func testFinishedPhotoIsNeverRestoredFromTrashWhenResuming() async throws {
        _ = try await engine.create(password: password)
        let request = try await engine.startPhotoImport(["first", "second"])
        let slot = request.remaining[0]
        _ = try await engine.addPhoto(slot, batchID: request.id, file: source, name: "saved", contentType: "public.jpeg")
        _ = try await engine.update(id: slot.id, deleted: true)
        let afterDeletion = try await engine.pendingPhotoImport()
        XCTAssertEqual(afterDeletion?.remaining, [request.remaining[1]])
        let inTrash = try await engine.extendPhotoImport(request.id, with: ["first"])
        XCTAssertEqual(inTrash, afterDeletion)
        _ = try await engine.updateMany(ids: [slot.id], deleted: true, permanently: true)
        await engine.lock()
        _ = try await engine.unlock(password: password)
        let reopened = try await engine.pendingPhotoImport()
        XCTAssertEqual(reopened, afterDeletion)
        let explicit = try await engine.extendPhotoImport(request.id, with: ["first"])
        XCTAssertEqual(explicit.remaining.map(\.assetID), ["second", "first"])
        let selected = try XCTUnwrap(explicit.remaining.last)
        XCTAssertNotEqual(slot.id, selected.id)
        let added = try await engine.addPhoto(selected, batchID: request.id, file: source,
                                              name: "saved", contentType: "public.jpeg", reselected: true)
        XCTAssertEqual(added.map(\.id), [selected.id])
        let pending = try await engine.pendingPhotoImport()
        XCTAssertEqual(pending?.remaining, [request.remaining[1]])
    }

    func testPickerBoundsAndUnavailableLivePhotoKeepTheRightSlotPending() async throws {
        _ = try await engine.create(password: password)
        await expectFailure { _ = try await self.engine.startPhotoImport([]) }
        await expectFailure { _ = try await self.engine.startPhotoImport(Array(repeating: nil, count: 251)) }
        let queue = try await engine.startPhotoImport(Array(repeating: nil, count: 250))
        let slot = queue.remaining[0]
        await expectFailure {
            _ = try await self.engine.addPhoto(slot, batchID: queue.id, file: self.source, name: "live",
                                               contentType: "public.jpeg", companion: self.folder.appendingPathComponent("missing.mov"))
        }
        let before = try await engine.pendingPhotoImport()
        XCTAssertEqual(before, queue)
        let all = try await engine.addPhoto(slot, batchID: queue.id, file: source, name: "live",
                                            contentType: "public.jpeg", companion: source, thumbnail: Data([1]))
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all.filter(\.visible).map(\.id), [slot.id])
        XCTAssertFalse(all.contains { $0.pendingImport == true })
        let after = try await engine.pendingPhotoImport()
        XCTAssertEqual(after?.remaining.count, 249)
    }

    func testReselectingAllSkipsSavedAndDoesNotConfuseIdenticalNames() async throws {
        _ = try await engine.create(password: password)
        let queue = try await engine.startPhotoImport(["one", "two", "three", nil])
        let first = queue.remaining[0]
        _ = try await engine.addPhoto(first, batchID: queue.id, file: source, name: "same.jpg", contentType: "public.jpeg")
        let current = try await engine.pendingPhotoImport()
        let slots = try XCTUnwrap(current).match(["three", "one", "two", "two", nil])
        XCTAssertEqual(slots.map { $0?.id }, [queue.remaining[2].id, nil, queue.remaining[1].id, nil, queue.remaining[3].id])
        let unknown = queue.remaining[3]
        await expectFailure {
            _ = try await self.engine.addPhoto(unknown, batchID: queue.id, file: self.source, name: "different.jpg",
                                               contentType: "public.jpeg", reselected: true)
        }
        let other = folder.appendingPathComponent("another.jpg")
        try Data(bytes.reversed()).write(to: other)
        let all = try await engine.addPhoto(unknown, batchID: queue.id, file: other, name: "same.jpg",
                                            contentType: "public.jpeg", reselected: true)
        XCTAssertEqual(all.filter(\.visible).count, 2)
    }
}
