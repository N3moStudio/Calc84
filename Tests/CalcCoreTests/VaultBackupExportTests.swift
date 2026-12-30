import XCTest
@testable import CalcCore

final class VaultBackupExportTests: XCTestCase {
    private var root: URL!
    private let password = "disposable detached export password"
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    private func source() throws -> VaultRepository {
        let source = VaultRepository(root: root.appendingPathComponent("source"))
        try source.create(password: password)
        _ = try source.add(data: Data(repeating: 17, count: VaultLimits.chunkBytes + 41), name: "private-name.bin", contentType: "public.data")
        return source
    }
    private func assertNoSnapshots(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix("snapshot-") }, file: file, line: line)
    }

    func testFilesRevisionBelongsToTheCapturedIndexAcrossUnlockAndLateMutation() async throws {
        let folder = root.appendingPathComponent("live")
        let engine = VaultEngine(root: folder)
        _ = try await engine.create(password: password)
        let items = try await engine.add(data: Data([1, 2]), name: "first.jpg", contentType: "public.jpeg")
        let first = try XCTUnwrap(items.first)
        let original = try await engine.backupRevision()
        XCTAssertEqual(original.count, 32)
        let prepared = try await engine.backupExport(password: "separate file password")
        XCTAssertEqual(prepared.sourceRevision, original)
        let passwordCopy = try prepared.filesReceipt()
        let folderCopy = try await engine.exportWithReceipt(to: root.appendingPathComponent("file.c84backup"))
        XCTAssertEqual(folderCopy.revision, original)
        XCTAssertEqual(passwordCopy.revision, original)
        for receipt in [passwordCopy, folderCopy] {
            XCTAssertNil(receipt.encryptedMembers.range(of: Data(first.id.uuidString.utf8)))
            let ids = try await engine.filesBackupMembers(receipt.encryptedMembers, revision: original)
            XCTAssertEqual(ids, [first.id])
        }
        await engine.lock()
        do {
            _ = try await engine.backupRevision()
            XCTFail("A locked library cannot attest to a backup")
        } catch VaultError.locked {}
        do {
            _ = try await engine.filesBackupMembers(folderCopy.encryptedMembers, revision: original)
            XCTFail("Revealed a member of a locked library")
        } catch VaultError.locked {}
        let next = VaultEngine(root: folder)
        _ = try await next.unlock(password: password)
        let unchanged = try await next.backupRevision()
        XCTAssertEqual(unchanged, original)
        _ = try await next.organize(ids: [first.id], albums: ["Garden"], tags: ["Spring"], mode: .add)
        let edited = try await next.backupRevision()
        XCTAssertNotEqual(edited, original)
        _ = try await next.add(data: Data([3, 4]), name: "next.jpg", contentType: "public.jpeg")
        let current = try await next.backupRevision()
        XCTAssertNotEqual(current, edited)
        let previousIDs = try await next.filesBackupMembers(passwordCopy.encryptedMembers, revision: original)
        XCTAssertEqual(previousIDs, [first.id])
        var damaged = passwordCopy.encryptedMembers
        damaged[0] ^= 1
        for (data, revision) in [(passwordCopy.encryptedMembers, current), (damaged, original)] {
            do {
                _ = try await next.filesBackupMembers(data, revision: revision)
                XCTFail("Accepted stale or damaged backup membership")
            } catch {}
        }
        XCTAssertEqual(prepared.sourceRevision, original)
        let latest = try await next.backupExport()
        XCTAssertEqual(latest.sourceRevision, current)
        let currentIDs = try await next.filesBackupMembers(latest.filesReceipt().encryptedMembers, revision: current)
        XCTAssertEqual(currentIDs.count, 2)
    }

    func testCapturedExportFinishesAfterEngineLockAndRestoresExactBytes() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("engine"))
        _ = try await engine.create(password: password)
        let bytes = Data(repeating: 39, count: VaultLimits.chunkBytes + 19)
        let items = try await engine.add(data: bytes, name: "original.bin", contentType: "public.data")
        let item = try XCTUnwrap(items.first)
        let authority = try await engine.backupExport()
        await engine.lock()
        do { _ = try await engine.contents(id: item.id); XCTFail("Main engine must be locked") }
        catch { XCTAssertEqual(error as? VaultError, .locked) }
        let destination = root.appendingPathComponent("detached.calc84backup")
        try await Task.detached { try authority.write(to: destination) }.value
        let restored = VaultRepository(root: root.appendingPathComponent("restored"))
        try restored.restore(from: destination, password: password)
        XCTAssertEqual(try restored.contents(of: item.id), bytes)
        XCTAssertNil(try Data(contentsOf: destination).range(of: Data(item.name.utf8)))
        _ = try await engine.unlock(password: password)
        let original = try await engine.contents(id: item.id)
        XCTAssertEqual(original, bytes)
        try assertNoSnapshots()
    }

    func testCancellationAtEveryExportStageCleansSnapshotAndPreservesOriginal() async throws {
        let repository = try source(), item = try XCTUnwrap(repository.items.first)
        let original = try repository.contents(of: item.id)
        let authority = try repository.backupExport()
        for stage in [BackupProgress.Stage.copyingSnapshot, .checkingItems, .preparingArchive, .writingArchive] {
            let destination = root.appendingPathComponent("cancel-\(stage.rawValue).calc84backup")
            let cancelled = await Task.detached {
                do {
                    try authority.write(to: destination) { value in
                        if value.stage == stage { withUnsafeCurrentTask { $0?.cancel() } }
                    }
                    return false
                } catch { return error is CancellationError }
            }.value
            XCTAssertTrue(cancelled, "Stage \(stage)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            XCTAssertEqual(try repository.contents(of: item.id), original)
            try assertNoSnapshots()
        }
    }

    func testAssemblyReleasesOnlyVerifiedSnapshotFilesAndReturnsEmittedDigest() throws {
        let repository = try source()
        for i in 1...4 {
            _ = try repository.add(data: Data(repeating: UInt8(i), count: 8192),
                                   name: "Clip \(i)", contentType: "public.data")
        }
        let originals = try repository.items.map { try repository.contents(of: $0.id) }
        let folder = try XCTUnwrap(root)
        let encrypted = try repository.items.map {
            try Data(contentsOf: repository.root.appendingPathComponent($0.id.uuidString + ".enc"))
        }
        for key in [nil, UUID().uuidString] as [String?] {
            let destination = root.appendingPathComponent(UUID().uuidString)
            let digest = try repository.backupExport(password: key).writeWithDigest(to: destination) { event in
                guard event.stage == .writingArchive, event.completed == event.total else { return }
                // At the last completed write only the current resource should
                // still be present. Its digest has yet to be checked.
                let fm = FileManager.default
                let all = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                let snapshot = all?.first { $0.lastPathComponent.hasPrefix("snapshot-") }
                let remaining = snapshot.flatMap { try? fm.contentsOfDirectory(atPath: $0.path) }
                XCTAssertEqual(remaining?.count, 1)
            }
            try BackupCopy.verify(destination, expected: digest)
            let restored = VaultRepository(root: root.appendingPathComponent(UUID().uuidString))
            try restored.restore(from: destination, password: key ?? password)
            XCTAssertEqual(try restored.items.map { try restored.contents(of: $0.id) }, originals)
            XCTAssertEqual(try repository.items.map {
                try Data(contentsOf: repository.root.appendingPathComponent($0.id.uuidString + ".enc"))
            }, encrypted)
            try assertNoSnapshots()
        }
    }

    func testPreparationSpaceUsesLargestResourceInsteadOfAnExtraLibrary() throws {
        let samples = (0..<50).map { i in
            VaultItem(id: UUID(), name: String(i), contentType: "public.movie", byteCount: 500_000_000, added: Date())
        }
        let estimate = try StorageBudget.archivePreparation(samples)
        XCTAssertGreaterThan(estimate, 25_500_000_000)
        XCTAssertLessThan(estimate, 25_600_000_000)
        let singleMovie = VaultItem(id: UUID(), name: "Single", contentType: "public.movie",
                                    byteCount: 25_000_000_000, added: Date())
        XCTAssertGreaterThan(try StorageBudget.archivePreparation([singleMovie]), 50_000_000_000)
    }

    func testDamagedResourceCannotProduceAReadyArchive() throws {
        let repository = try source(), item = try XCTUnwrap(repository.items.first)
        let authority = try repository.backupExport()
        let resource = repository.root.appendingPathComponent(item.id.uuidString + ".enc")
        var damaged = try Data(contentsOf: resource); damaged[damaged.count / 2] ^= 1
        try damaged.write(to: resource)
        let destination = root.appendingPathComponent("bad.calc84backup")
        XCTAssertThrowsError(try authority.write(to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try Data(contentsOf: resource), damaged)
        try assertNoSnapshots()
    }

    func testRecoveryKeyExportRejectsSameLengthSnapshotChangeAfterAuthentication() throws {
        try checkChangedSnapshot(filePassword: nil)
    }

    func testCustomPasswordExportRejectsSameLengthSnapshotChangeAfterAuthentication() throws {
        try checkChangedSnapshot(filePassword: UUID().uuidString)
    }

    private func checkChangedSnapshot(filePassword: String?) throws {
        let repository = try source(), item = try XCTUnwrap(repository.items.first)
        let original = try repository.contents(of: item.id)
        let destination = root.appendingPathComponent("changed.calc84backup")
        let directory = destination.deletingLastPathComponent()
        let resourceName = item.id.uuidString
        let authority = try repository.backupExport(password: filePassword)
        XCTAssertThrowsError(try authority.write(to: destination) { value in
            guard value.stage == .preparingArchive, value.completed == 0 else { return }
            do {
                let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                let stage = try XCTUnwrap(files.first { $0.lastPathComponent.hasPrefix("snapshot-") })
                let staged = stage.appendingPathComponent(resourceName)
                var data = try Data(contentsOf: staged)
                data[data.count / 2] ^= 1
                try data.write(to: staged)
            } catch { XCTFail("Could not modify the staged fixture: \(error)") }
        }) { XCTAssertEqual($0 as? VaultError, .wrongPasswordOrDamaged) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try repository.contents(of: item.id), original)
        try assertNoSnapshots()
    }

    func testRecoveryKeyExportRestoresManifestAndExactBytesAcrossChunkSizes() throws {
        try checkChunkSizes(filePassword: nil)
    }

    func testCustomPasswordExportRestoresManifestAndExactBytesAcrossChunkSizes() throws {
        try checkChunkSizes(filePassword: UUID().uuidString)
    }

    private func checkChunkSizes(filePassword: String?) throws {
        let repository = try source()
        _ = try repository.add(data: Data(), name: "empty.bin", contentType: "public.data")
        _ = try repository.add(data: Data(repeating: 53, count: 17), name: "short.bin", contentType: "public.data")
        _ = try repository.add(data: Data(repeating: 29, count: VaultLimits.chunkBytes), name: "exact.bin", contentType: "public.data")
        let destination = root.appendingPathComponent("several.calc84backup")
        try repository.backupExport(password: filePassword).write(to: destination)
        let restored = VaultRepository(root: root.appendingPathComponent("restored"))
        try restored.restore(from: destination, password: filePassword ?? password)
        XCTAssertEqual(restored.items, repository.items)
        for item in repository.items {
            XCTAssertEqual(try restored.contents(of: item.id), try repository.contents(of: item.id))
        }
        try assertNoSnapshots()
    }

    func testExistingDestinationIsNeverOverwrittenOrDeleted() throws {
        let repository = try source()
        let destination = root.appendingPathComponent("existing.calc84backup")
        let bytes = Data("keep an existing file".utf8)
        try bytes.write(to: destination)
        XCTAssertThrowsError(try repository.backupExport().write(to: destination))
        XCTAssertEqual(try Data(contentsOf: destination), bytes)
        try assertNoSnapshots()
    }

    func testLockedOrChangedCommittedIndexCannotIssueExportAuthority() throws {
        let repository = try source()
        let index = repository.root.appendingPathComponent("index.enc")
        try Data("damaged committed index".utf8).write(to: index)
        XCTAssertThrowsError(try repository.backupExport())
        repository.lock()
        XCTAssertThrowsError(try repository.backupExport()) { XCTAssertEqual($0 as? VaultError, .locked) }
    }

    func testProviderCopyCancellationDrainsAtWritingAndReadbackWithoutChangingSource() async throws {
        let source = root.appendingPathComponent("source-file")
        let bytes = Data(repeating: 25, count: VaultLimits.chunkBytes + 7)
        try bytes.write(to: source)
        let digest = try BackupCopy.digest(source)
        for stage in [BackupProgress.Stage.savingCopy, .checkingSavedCopy] {
            let target = root.appendingPathComponent("cancel-copy-\(stage.rawValue)")
            let cancelled = await Task.detached {
                do {
                    try BackupCopy.copyCancellable(source, to: target, expected: digest) { value in
                        if value.stage == stage { withUnsafeCurrentTask { $0?.cancel() } }
                    }
                    return false
                } catch { return error is CancellationError }
            }.value
            XCTAssertTrue(cancelled)
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            XCTAssertEqual(try Data(contentsOf: source), bytes)
        }
        let successful = root.appendingPathComponent("successful-copy")
        try BackupCopy.copyCancellable(source, to: successful, expected: digest)
        XCTAssertEqual(try Data(contentsOf: successful), bytes)
    }

    func testProviderCopyPreservesExistingFileAndRejectsUnexpectedSourceDigest() throws {
        let source = root.appendingPathComponent("source-file")
        let bytes = Data("unchanged source".utf8)
        try bytes.write(to: source)
        let existing = root.appendingPathComponent("existing-copy")
        let saved = Data("keep the previous backup".utf8)
        try saved.write(to: existing)
        let digest = try BackupCopy.digest(source)
        XCTAssertThrowsError(try BackupCopy.copyCancellable(source, to: existing, expected: digest))
        XCTAssertEqual(try Data(contentsOf: existing), saved)
        let invalid = root.appendingPathComponent("invalid-copy")
        XCTAssertThrowsError(try BackupCopy.copyCancellable(source, to: invalid, expected: Data(repeating: 0, count: 32)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: invalid.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testReplacedCopyIsNeitherConfirmedNorDeletedDuringReadback() throws {
        let source = root.appendingPathComponent("prepared")
        let bytes = Data(repeating: 51, count: VaultLimits.chunkBytes + 1)
        try bytes.write(to: source)
        let digest = try BackupCopy.digest(source)
        let replacement = Data("unrelated document".utf8)
        for type in ["file", "folder", "link"] {
            let target = root.appendingPathComponent("copy-\(type)")
            let moved = root.appendingPathComponent("moved-\(type)")
            let keep = target.appendingPathComponent("keep")
            XCTAssertThrowsError(try BackupCopy.copyCancellable(source, to: target, expected: digest) { progress in
                guard progress.stage == .checkingSavedCopy && progress.completed == 0 else { return }
                let fm = FileManager.default
                do {
                    try fm.moveItem(at: target, to: moved)
                    switch type {
                    case "file": try replacement.write(to: target)
                    case "folder":
                        try fm.createDirectory(at: target, withIntermediateDirectories: false)
                        try replacement.write(to: keep)
                    default: try fm.createSymbolicLink(at: target, withDestinationURL: moved)
                    }
                } catch { XCTFail("Could not stage a replacement: \(error)") }
            })
            if type == "link" {
                XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: target.path), moved.path)
            } else {
                XCTAssertEqual(try Data(contentsOf: type == "file" ? target : keep), replacement)
            }
            XCTAssertEqual(try Data(contentsOf: moved), bytes)
        }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testInterruptedCopyPreservesAReplacementDirectoryAndItsContents() async throws {
        let source = root.appendingPathComponent("source")
        let bytes = Data("synthetic file".utf8)
        try bytes.write(to: source)
        let digest = try BackupCopy.digest(source)
        let target = root.appendingPathComponent("target")
        let keep = target.appendingPathComponent("keep")
        let cancelled = await Task.detached {
            do {
                try BackupCopy.copyCancellable(source, to: target, expected: digest) { progress in
                    guard progress.stage == .savingCopy && progress.completed == 0 else { return }
                    let fm = FileManager.default
                    do {
                        try fm.removeItem(at: target)
                        try fm.createDirectory(at: target, withIntermediateDirectories: false)
                        try bytes.write(to: keep)
                    } catch { XCTFail("Could not prepare replacement directory: \(error)") }
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                return false
            } catch { return error is CancellationError }
        }.value
        XCTAssertTrue(cancelled)
        XCTAssertEqual(try Data(contentsOf: keep), bytes)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testCoordinatedReadRejectsChangedFilesEvenAfterTheLastChunk() throws {
        let source = root.appendingPathComponent("prepared")
        let bytes = Data("the saved archive".utf8)
        let other = Data(repeating: 7, count: bytes.count)
        try bytes.write(to: source)
        let expected = try BackupCopy.digest(source)
        for replace in [false, true] {
            let target = root.appendingPathComponent("published-\(replace)")
            XCTAssertThrowsError(try BackupCopy.copyCoordinated(source, to: target, expected: expected, progress: { value in
                guard value.stage == .checkingSavedCopy, value.completed == value.total else { return }
                do {
                    if replace {
                        try other.write(to: target, options: .atomic)
                    } else {
                        let handle = try FileHandle(forWritingTo: target)
                        try handle.write(contentsOf: other)
                        try handle.close()
                        // Force a distinct timestamp even on low-resolution volumes.
                        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 42)], ofItemAtPath: target.path)
                    }
                } catch { XCTFail("Could not change the published file: \(error)") }
            }, coordinate: { url, _, action in try action(url) }))
            XCTAssertEqual(try Data(contentsOf: target), other)
        }
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }
}
