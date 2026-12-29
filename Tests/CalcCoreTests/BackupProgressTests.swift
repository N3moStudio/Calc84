import XCTest
@testable import CalcCore

final class BackupProgressTests: XCTestCase {
    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [BackupProgress] = []
        func append(_ value: BackupProgress) { lock.lock(); defer { lock.unlock() }; values.append(value) }
        var all: [BackupProgress] { lock.lock(); defer { lock.unlock() }; return values }
    }

    func testExportReportsActualResourcesAndPayloadThenDigestCoversWholeFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = VaultRepository(root: root.appendingPathComponent("library"))
        try repository.create(password: "disposable backup progress password")
        _ = try repository.add(data: Data(repeating: 7, count: 1024), name: "first.bin", contentType: "public.data")
        _ = try repository.add(data: Data(repeating: 8, count: 2048), name: "second.bin", contentType: "public.data")
        let destination = root.appendingPathComponent("backup.calc84backup")
        let reports = Reports()
        try repository.exportBackup(to: destination) { reports.append($0) }
        let values = reports.all
        for stage in [BackupProgress.Stage.checkingItems, .preparingArchive, .writingArchive] {
            let final = try XCTUnwrap(values.last { $0.stage == stage })
            XCTAssertEqual(final.completed, final.total)
            XCTAssertGreaterThan(final.total, 0)
        }
        XCTAssertEqual(values.last { $0.stage == .checkingItems }?.total, 2)
        for (previous, next) in zip(values, values.dropFirst()) {
            XCTAssertGreaterThanOrEqual(next.stage.rawValue, previous.stage.rawValue)
            if previous.stage == next.stage { XCTAssertGreaterThanOrEqual(next.completed, previous.completed) }
        }
        let digestReports = Reports()
        let digest = try BackupCopy.digest(destination) { completed, total in
            digestReports.append(.init(stage: .checkingArchive, completed: completed, total: total))
        }
        XCTAssertEqual(digest.count, 32)
        let final = try XCTUnwrap(digestReports.all.last)
        XCTAssertEqual(final.completed, Int64(try Data(contentsOf: destination).count))
        XCTAssertEqual(final.completed, final.total)
        let restored = VaultRepository(root: root.appendingPathComponent("restored"))
        try restored.restore(from: destination, password: "disposable backup progress password")
        XCTAssertEqual(restored.items.count, 2)
    }

    func testCancellationDuringWriteRemovesIncompleteArchiveAndPreservesLibrary() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appendingPathComponent("cancelled.calc84backup")
        let work = Task.detached {
            let repository = VaultRepository(root: root.appendingPathComponent("library"))
            try repository.create(password: "disposable cancellation password")
            let item = try repository.add(data: Data(repeating: 9, count: 2048), name: "keep.bin", contentType: "public.data")
            do {
                try repository.exportBackup(to: destination) { progress in
                    if progress.stage == .writingArchive { withUnsafeCurrentTask { $0?.cancel() } }
                }
                XCTFail("The cancelled write must not finish")
            } catch is CancellationError {
                XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
                // Stored content is checked after the cancelled task has unwound.
            }
            return item.id
        }
        let id = try await work.value
        let reopened = VaultRepository(root: root.appendingPathComponent("library"))
        try reopened.unlock(password: "disposable cancellation password")
        XCTAssertEqual(try reopened.contents(of: id), Data(repeating: 9, count: 2048))
    }
}
