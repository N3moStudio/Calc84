import XCTest
@testable import CalcCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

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

    func testRetryCacheOnlySkipsNonmatchesAndForgetsFailedReads() throws {
        var cache = PhotoRetryCache()
        let id = UUID()
        let digest = Data(SHA256.hash(data: bytes))
        var reads = 0
        func verify() -> Data { reads += 1; return digest }
        for i in 0..<250 {
            XCTAssertFalse(try cache.matches(Data([UInt8(i)]), id: id, file: source, read: verify))
        }
        XCTAssertEqual(reads, 1)
        for _ in 0..<2 {
            XCTAssertTrue(try cache.matches(digest, id: id, file: source, read: verify))
        }
        XCTAssertEqual(reads, 3, "Always verify a possible duplicate from disk")
        XCTAssertThrowsError(try cache.matches(digest, id: id, file: source) { throw VaultError.missing })
        XCTAssertFalse(try cache.matches(Data(), id: id, file: source, read: verify))
        XCTAssertEqual(reads, 4)
    }

    func testRetryCacheRechecksReplacementsAndRefusesChangesDuringARead() throws {
        var cache = PhotoRetryCache()
        let id = UUID()
        let changed = Data(bytes.reversed())
        XCTAssertFalse(try cache.matches(changed, id: id, file: source) { bytes })
        try changed.write(to: source, options: .atomic)
        XCTAssertTrue(try cache.matches(changed, id: id, file: source) { try Data(contentsOf: source) })
        let handle = try FileHandle(forWritingTo: source)
        try handle.write(contentsOf: bytes)
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 10)],
                                              ofItemAtPath: source.path)
        XCTAssertTrue(try cache.matches(bytes, id: id, file: source) { try Data(contentsOf: source) })
        XCTAssertThrowsError(try cache.matches(bytes, id: id, file: source) {
            try changed.write(to: source, options: .atomic)
            return bytes
        }) { error in
            guard case VaultError.changed = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertTrue(try cache.matches(changed, id: id, file: source) { try Data(contentsOf: source) })
    }

    func testRetryWithMatchingLivePhotoStillsRequiresMatchingMotion() async throws {
        _ = try await engine.create(password: password)
        let batch = try await engine.startPhotoImport([nil, nil, nil])
        let movie = folder.appendingPathComponent("motion.mov")
        let variants = [Data([10, 11]), Data([11, 10])]
        for i in variants.indices {
            try variants[i].write(to: movie)
            _ = try await engine.addPhoto(batch.remaining[i], batchID: batch.id, file: source,
                name: "still.jpg", contentType: "public.jpeg", companion: movie, reselected: i > 0)
        }
        for video in variants.reversed() {
            try video.write(to: movie)
            do {
                _ = try await engine.addPhoto(batch.remaining[2], batchID: batch.id, file: source,
                    name: "retry.jpg", contentType: "public.jpeg", companion: movie, reselected: true)
                XCTFail("Repeated Live Photo accepted")
            } catch PhotoReselectionError.alreadySaved {}
        }
        let current = try await engine.pendingPhotoImport()
        XCTAssertEqual(current?.remaining, [batch.remaining[2]])
        await engine.lock()
        let items = try await engine.unlock(password: password)
        XCTAssertEqual(items.filter(\.visible).count, 2)
        for i in variants.indices {
            let link = items.first { $0.id == batch.remaining[i].id }?.companionID
            let stored = try await engine.contents(id: XCTUnwrap(link))
            XCTAssertEqual(stored, variants[i])
        }
    }

    func testPickerOnlyRejectsShortGrownEmptyAndOversizedTransfersWithoutReplacingFiles() throws {
        let copy = folder.appendingPathComponent("transfer.jpg")
        let fm = FileManager.default
        for size in [bytes.count + 1, bytes.count - 1, 0, -1, VaultLimits.fileBytes + 1] {
            XCTAssertThrowsError(try PhotoSourceDigests.stagePickerFile(source, to: copy, expectedBytes: size))
            XCTAssertFalse(fm.fileExists(atPath: copy.path))
            XCTAssertEqual(try Data(contentsOf: source), bytes)
        }
        try Data().write(to: source)
        XCTAssertThrowsError(try PhotoSourceDigests.stagePickerFile(source, to: copy, expectedBytes: 1))
        XCTAssertFalse(fm.fileExists(atPath: copy.path))
        try bytes.write(to: source)
        let existing = Data([2, 4])
        try existing.write(to: copy)
        XCTAssertThrowsError(try PhotoSourceDigests.stagePickerFile(source, to: copy, expectedBytes: bytes.count))
        XCTAssertEqual(try Data(contentsOf: copy), existing)
    }

    func testPickerOnlyStreamDigestProtectsAnonymousSlotAcrossRestartAndRetry() async throws {
        _ = try await engine.create(password: password)
        let queue = try await engine.startPhotoImport([nil])
        let slot = queue.remaining[0]
        let movie = Data(repeating: 251, count: 2 * VaultLimits.chunkBytes) + bytes
        let copy = folder.appendingPathComponent("transfer.mov")
        try movie.write(to: source)
        let original = try PhotoSourceDigests.stagePickerFile(source, to: copy, expectedBytes: movie.count)
        XCTAssertEqual(original.primary, Data(SHA256.hash(data: movie)))
        XCTAssertNil(original.motion)
        var damaged = movie
        damaged[VaultLimits.chunkBytes] = 1
        try damaged.write(to: copy)
        do {
            _ = try await engine.addPhoto(slot, batchID: queue.id, file: copy, name: "clip.mov",
                contentType: "public.movie", sourceDigests: original)
            XCTFail("Accepted a damaged transfer")
        } catch CocoaError.fileReadCorruptFile { }
        await engine.lock()
        engine = VaultEngine(root: vault)
        let prior = try await engine.unlock(password: password)
        XCTAssertTrue(prior.isEmpty)
        let pending = try await engine.pendingPhotoImport()
        XCTAssertEqual(pending, queue)
        try FileManager.default.removeItem(at: copy)
        let replacement = try PhotoSourceDigests.stagePickerFile(source, to: copy, expectedBytes: movie.count)
        _ = try await engine.addPhoto(slot, batchID: queue.id, file: copy, name: "clip.mov",
            contentType: "public.movie", reselected: true, sourceDigests: replacement)
        let saved = try await engine.contents(id: slot.id)
        XCTAssertEqual(saved, movie)
        let finished = try await engine.pendingPhotoImport()
        XCTAssertEqual(finished?.completed, 1)
        XCTAssertEqual(finished?.remaining, [])
    }

    func testMixedRetryKeepsDistinctKnownPhotosWithIdenticalBytes() async throws {
        _ = try await engine.create(password: password)
        let queue = try await engine.startPhotoImport([nil, "B", "C"])
        let other = folder.appendingPathComponent("unidentified.jpg")
        try Data(bytes.reversed()).write(to: other)
        for (index, file) in [other, try XCTUnwrap(source)].enumerated() {
            _ = try await engine.addPhoto(queue.remaining[index], batchID: queue.id,
                file: file, name: "same.jpg", contentType: "public.jpeg")
        }
        await engine.lock()
        engine = VaultEngine(root: vault)
        let previous = try await engine.unlock(password: password)
        XCTAssertEqual(previous.count, 2)
        let pending = try await engine.pendingPhotoImport()
        let slot = try XCTUnwrap(pending?.remaining.first)
        XCTAssertEqual(slot.assetID, "C")
        XCTAssertEqual(pending?.possibleReplays(of: slot), [queue.remaining[0].id])
        let result = try await engine.addPhoto(slot, batchID: queue.id, file: source,
            name: "same.jpg", contentType: "public.jpeg", reselected: true)
        XCTAssertEqual(Set(result.map(\.id)), Set(queue.remaining.map(\.id)))
        let completed = try await engine.pendingPhotoImport()
        XCTAssertEqual(completed?.completed, 3)
        XCTAssertEqual(completed?.remaining, [])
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

    private func setAsideFiles(in root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "saved" }
    }

    private func recoveryForTruncatedRecord() async throws -> PhotoImportRecovery {
        let original = try Data(contentsOf: journal)
        try Data(original.dropLast()).write(to: journal, options: .atomic)
        let candidate = try await engine.unreadablePhotoImport()
        return try XCTUnwrap(candidate)
    }

    func testSettingAsideAConfirmedSelectionKeepsUnacknowledgedCopiesAndRemainsLocal() async throws {
        _ = try await engine.create(password: password)
        let library = try await engine.identifier()
        let missing = try await engine.unreadablePhotoImport()
        XCTAssertNil(missing)
        let queue = try await engine.startPhotoImport(["first", "second"])
        let slot = queue.remaining[0]
        _ = try await engine.addPhoto(slot, batchID: queue.id, file: source, name: "A.jpg", contentType: "public.jpeg")
        let pendingBytes = try Data(contentsOf: journal)
        let readable = try await engine.unreadablePhotoImport()
        XCTAssertNil(readable)
        XCTAssertEqual(try Data(contentsOf: journal), pendingBytes)

        let damaged = Data(pendingBytes.dropLast())
        try damaged.write(to: journal, options: .atomic)
        let index = vault.appendingPathComponent("index.enc")
        let before = try Data(contentsOf: index)
        await engine.lock()
        _ = try await engine.unlock(password: password)
        let candidate = try await engine.unreadablePhotoImport()
        let recovery = try XCTUnwrap(candidate)
        XCTAssertEqual(try Data(contentsOf: journal), damaged)
        XCTAssertTrue(try setAsideFiles(in: vault).isEmpty)
        try await engine.setAsidePhotoImport(recovery)
        await expectFailure { try await self.engine.setAsidePhotoImport(recovery) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        let copy = try XCTUnwrap(setAsideFiles(in: vault).first)
        XCTAssertEqual(try Data(contentsOf: copy), damaged)
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        #if os(iOS)
        XCTAssertEqual(try copy.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let attributes = try FileManager.default.attributesOfItem(atPath: copy.path)
        XCTAssertEqual(attributes[.protectionKey] as? FileProtectionType, .complete)
        #else
        let attributes = try FileManager.default.attributesOfItem(atPath: copy.path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        #endif

        _ = try await engine.startPhotoImport(["unrelated"])
        let second = try await recoveryForTruncatedRecord()
        try await engine.setAsidePhotoImport(second)
        XCTAssertEqual(try setAsideFiles(in: vault).count, 2)
        XCTAssertEqual(try Data(contentsOf: copy), damaged)
        try await engine.setCloudPolicy(.init(mode: .automatic), provider: .koofr)
        let plan = try await engine.cloudPlan(provider: .koofr)
        XCTAssertEqual(Set(plan.sources.keys), [slot.id])
        let backup = folder.appendingPathComponent("local-only.calc84backup")
        try await engine.export(to: backup)
        try await engine.erase(expectedID: library)
        XCTAssertFalse(FileManager.default.fileExists(atPath: vault.path))
        let restored = try await engine.restore(from: backup, password: password)
        XCTAssertEqual(restored.map(\.id), [slot.id])
        let restoredBytes = try await engine.contents(id: slot.id)
        XCTAssertEqual(restoredBytes, bytes)
        XCTAssertTrue(try setAsideFiles(in: vault).isEmpty)
        let restoredQueue = try await engine.pendingPhotoImport()
        XCTAssertNil(restoredQueue)
    }

    func testRecoveryConfirmationExpiresOnLockReplacementOrCancellation() async throws {
        _ = try await engine.create(password: password)
        let queue = try await engine.startPhotoImport(["remain"])
        let original = try Data(contentsOf: journal)
        let prior = try await recoveryForTruncatedRecord()
        await engine.lock()
        await expectFailure { _ = try await self.engine.unreadablePhotoImport() }
        await expectFailure { try await self.engine.setAsidePhotoImport(prior) }
        _ = try await engine.unlock(password: password)
        await expectFailure { try await self.engine.setAsidePhotoImport(prior) }

        let current = try await engine.unreadablePhotoImport()
        let token = try XCTUnwrap(current)
        let damage = try Data(contentsOf: journal)
        try Data(damage.dropLast()).write(to: journal)
        await expectFailure { try await self.engine.setAsidePhotoImport(token) }
        XCTAssertEqual(try Data(contentsOf: journal), Data(damage.dropLast()))
        try damage.write(to: journal, options: .atomic)
        await expectFailure { try await self.engine.setAsidePhotoImport(token) }
        let replaced = try await engine.unreadablePhotoImport()
        let next = try XCTUnwrap(replaced)
        let active = try XCTUnwrap(engine)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await active.setAsidePhotoImport(next)
        }
        do { try await cancelled.value; XCTFail("Confirmed despite cancellation") }
        catch is CancellationError {}
        try original.write(to: journal, options: .atomic)
        await expectFailure { try await self.engine.setAsidePhotoImport(next) }
        let pending = try await engine.pendingPhotoImport()
        XCTAssertEqual(pending, queue)
        XCTAssertTrue(try setAsideFiles(in: vault).isEmpty)
    }

    func testDiscoveryLeavesLinkedAndOversizedRecordsAlone() async throws {
        _ = try await engine.create(password: password)
        _ = try await engine.startPhotoImport(["sample"])
        let stale = try await recoveryForTruncatedRecord()
        let other = folder.appendingPathComponent("other")
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: journal.path)
        if !fm.isReadableFile(atPath: journal.path) {
            await expectFailure { _ = try await self.engine.unreadablePhotoImport() }
            await expectFailure { try await self.engine.setAsidePhotoImport(stale) }
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journal.path)
        try fm.moveItem(at: journal, to: other)
        let expected = try Data(contentsOf: other)
        for destination in [other, folder.appendingPathComponent("absent")] {
            try fm.createSymbolicLink(at: journal, withDestinationURL: destination)
            let probe = try await engine.unreadablePhotoImport()
            XCTAssertNil(probe)
            await expectFailure { _ = try await self.engine.startPhotoImport(["new"]) }
            await expectFailure { try await self.engine.setAsidePhotoImport(stale) }
            XCTAssertEqual(try Data(contentsOf: other), expected)
            try fm.removeItem(at: journal)
        }
        let oversized = Data(repeating: 0, count: PhotoImportQueue.maximumBytes + 1)
        try oversized.write(to: journal)
        let large = try await engine.unreadablePhotoImport()
        XCTAssertNil(large)
        await expectFailure { try await self.engine.setAsidePhotoImport(stale) }
        XCTAssertEqual(try Data(contentsOf: journal), oversized)
        XCTAssertTrue(try setAsideFiles(in: vault).isEmpty)
    }

    func testSelectionConfirmationCannotFollowAReplacedLibrary() async throws {
        _ = try await engine.create(password: password)
        _ = try await engine.startPhotoImport(["first"])
        let recovery = try await recoveryForTruncatedRecord()
        let damaged = try Data(contentsOf: journal)
        let original = folder.appendingPathComponent("original")
        try FileManager.default.moveItem(at: vault, to: original)
        let replacement = VaultEngine(root: vault)
        _ = try await replacement.create(password: password)
        // The same record and file identity at the same path, but another vault.
        try FileManager.default.moveItem(at: original.appendingPathComponent("photo-import.enc"), to: journal)
        await expectFailure { try await self.engine.setAsidePhotoImport(recovery) }
        XCTAssertEqual(try Data(contentsOf: journal), damaged)
        XCTAssertTrue(try setAsideFiles(in: vault).isEmpty)
    }

    func testLegacyProgressCanResumeButFutureProgressCannotBeRewrittenOrMoved() async throws {
        _ = try await engine.create(password: password)
        let queue = try await engine.startPhotoImport(["before", "pending"])
        let recovery = try await recoveryForTruncatedRecord()
        let credential = try await engine.credential()
        let header = try JSONDecoder().decode(VaultHeader.self, from: Data(contentsOf: vault.appendingPathComponent("header.json")))
        let context = VaultRepository.context(header, "photo-import-v1")
        let key = SymmetricKey(data: credential.key)
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(queue)) as? [String: Any])
        record.removeValue(forKey: "version")
        let legacy = try VaultCrypto.seal(JSONSerialization.data(withJSONObject: record), key: key, context: context)
        try legacy.write(to: journal, options: .atomic)
        let resumed = try await engine.pendingPhotoImport()
        XCTAssertEqual(resumed?.id, queue.id)
        XCTAssertEqual(resumed?.remaining, queue.remaining)
        record["version"] = 2
        let newer = try VaultCrypto.seal(JSONSerialization.data(withJSONObject: record), key: key, context: context)
        try newer.write(to: journal, options: .atomic)
        let probe = try await engine.unreadablePhotoImport()
        XCTAssertNil(probe)
        await expectFailure { _ = try await self.engine.pendingPhotoImport() }
        await expectFailure { _ = try await self.engine.startPhotoImport(["new"]) }
        await expectFailure { try await self.engine.finishPhotoImport(queue.id) }
        await expectFailure { try await self.engine.setAsidePhotoImport(recovery) }
        XCTAssertEqual(try Data(contentsOf: journal), newer)
        XCTAssertTrue(try setAsideFiles(in: vault).isEmpty)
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
        XCTAssertTrue(current?.alreadySaved(assetID: "one") == true)
        for asset in ["two", "other", "", nil] {
            XCTAssertFalse(try XCTUnwrap(current).alreadySaved(assetID: asset))
        }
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
