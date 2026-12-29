#if DEBUG
import XCTest
@testable import CalcCore
@testable import Calc84

final class BackupPartExportTests: XCTestCase {
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var home: URL { root.appendingPathComponent("App") }
    private var folder: URL { root.appendingPathComponent("App Backups") }
    private var source: URL { home.appendingPathComponent("prepared.calc84backup") }

    override func setUpWithError() throws {
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try fm.removeItem(at: root)
    }

    private func prepare() throws -> Data {
        let library = VaultRepository(root: home.appendingPathComponent("library"))
        try library.create(password: VaultCode.generateRecovery())
        _ = try library.add(data: Data(repeating: 42, count: 32_000), name: "image.jpg", contentType: "public.jpeg")
        try library.exportBackup(to: source)
        return try BackupCopy.digest(source)
    }

    private func exporter(_ destination: URL? = nil) -> BackupPartExport {
        BackupPartExport(testFolder: destination ?? folder, privateRoot: home) { file, target, digest, report in
            try BackupPartSet.split(file, into: target, partBytes: 8192, expectedDigest: digest, progress: report)
        }
    }

    func testSaveAndIndependentReadbackKeepPriorCopiesAndOtherDocuments() throws {
        let digest = try prepare()
        let unrelated = folder.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        let writer = exporter()
        let bytes = try BackupArchiveSource.single(source).size()
        let wrote = expectation(description: "Finished writing the actual archive size")
        let read = expectation(description: "Finished checking the actual archive size")
        let first = try writer.save(source, expected: digest) { value in
            XCTAssertEqual(value.total, bytes)
            if value.completed == bytes {
                if value.stage == .savingCopy { wrote.fulfill() }
                if value.stage == .checkingSavedCopy { read.fulfill() }
            }
        }
        wait(for: [wrote, read], timeout: 1, enforceOrder: true)
        XCTAssertEqual(first.digest, digest)
        XCTAssertEqual(first.byteCount, bytes)
        XCTAssertGreaterThan(first.urls.count, 2)
        let second = try writer.save(source, expected: digest)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertTrue(Set(first.urls).isDisjoint(with: second.urls))
        try exporter().check(first)
        try exporter().check(second)
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("keep".utf8))
        XCTAssertEqual(try BackupCopy.digest(source), digest)
    }

    func testPublishedPartsAreReopenedWithMonotonicProgressAtTheArchiveSize() throws {
        let digest = try prepare(), writer = exporter()
        let bytes = try BackupArchiveSource.single(source).size()
        let saved = expectation(description: "Every part was written")
        let checking = expectation(description: "Finished the provider check")
        let receipt = try writer.saveAndCheck(source, expected: digest) { value in
            XCTAssertEqual(value.total, bytes)
            if value.completed == bytes {
                switch value.stage {
                case .savingCopy: saved.fulfill()
                case .checkingSavedCopy: checking.fulfill()
                default: XCTFail("Unexpected progress stage")
                }
            }
        }
        wait(for: [saved, checking], timeout: 1, enforceOrder: true)
        XCTAssertEqual(receipt.digest, digest)
        XCTAssertEqual(receipt.byteCount, bytes)
        XCTAssertEqual(try BackupCopy.digest(source), digest)
    }

    func testPrivateRootSubfolderSymlinkAndFileAreRejected() throws {
        let nested = home.appendingPathComponent("Documents")
        try fm.createDirectory(at: nested, withIntermediateDirectories: false)
        let link = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        try Data("keep".utf8).write(to: source)
        for destination in [home, nested, link, source] {
            XCTAssertThrowsError(try exporter(destination).save(source, expected: Data(count: 32))) {
                XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteNoPermission)
            }
        }
        #if os(iOS)
        // The production initializer must also reject the host's actual temp directory.
        XCTAssertThrowsError(try BackupPartExport(folder: folder).save(source, expected: Data(count: 32))) {
            XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteNoPermission)
        }
        #endif
        XCTAssertTrue(try fm.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    func testDigestMismatchDoesNotLeaveNewPartsOrRemoveEarlierSet() throws {
        let digest = try prepare(), writer = exporter()
        let first = try writer.save(source, expected: digest)
        let before = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        var wrong = digest
        wrong[0] ^= 1
        XCTAssertThrowsError(try writer.save(source, expected: wrong))
        XCTAssertThrowsError(try writer.save(source, expected: Data()))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), before)
        try writer.check(first)
        XCTAssertEqual(try BackupCopy.digest(source), digest)
    }

    func testRecheckDetectsProviderDamageAndReplacementWithoutCleanup() throws {
        let digest = try prepare(), writer = exporter()
        let saved = try writer.save(source, expected: digest)
        let other = try writer.save(source, expected: digest)
        var damaged = try Data(contentsOf: saved.urls[1])
        damaged[damaged.count - 1] ^= 1
        try damaged.write(to: saved.urls[1], options: .atomic)
        XCTAssertThrowsError(try writer.check(saved))
        XCTAssertEqual(try Data(contentsOf: saved.urls[1]), damaged)
        // Different set, same archive bytes. The original receipt no longer applies.
        for (original, replacement) in zip(saved.urls, other.urls) {
            try Data(contentsOf: replacement).write(to: original, options: .atomic)
        }
        XCTAssertThrowsError(try writer.check(saved))
        try writer.check(other)
        try fm.removeItem(at: saved.urls[0])
        XCTAssertThrowsError(try writer.check(saved))
        XCTAssertTrue(fm.fileExists(atPath: saved.urls[1].path))
    }

    func testCancellationWhileWritingOrCheckingKeepsOriginalAndPriorSet() async throws {
        let digest = try prepare(), writer = exporter(), original = source
        let earlier = try writer.save(original, expected: digest)
        let before = try fm.contentsOfDirectory(atPath: folder.path).sorted()
        for stage in [BackupProgress.Stage.savingCopy, .checkingSavedCopy] {
            let task = Task.detached(priority: .utility) {
                try writer.save(original, expected: digest) { value in
                    if value.stage == stage && value.completed == value.total {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }
            }
            do { _ = try await task.value; XCTFail("Cancelled save returned a receipt") }
            catch is CancellationError {}
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), before)
            try writer.check(earlier)
            XCTAssertEqual(try BackupCopy.digest(original), digest)
        }
    }

    func testCancelledIndependentCheckNeverRemovesPublishedFiles() async throws {
        let digest = try prepare(), writer = exporter()
        let saved = try writer.save(source, expected: digest)
        let task = Task.detached(priority: .utility) {
            try writer.check(saved) { value in
                if value.completed == 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do { try await task.value; XCTFail("Cancelled verification reported success") }
        catch is CancellationError {}
        try writer.check(saved)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).count, saved.urls.count)
    }
}
#endif
