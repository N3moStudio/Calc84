#if os(iOS)
import XCTest
@testable import CalcCore
@testable import Calc84

@MainActor
final class BackupOpeningTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let familyKey = VaultCode.generateRecovery()
    private let schoolPassword = "School sample file 47"

    private func path(_ name: String) -> URL { root.appendingPathComponent(name) }

    private func fixture(_ name: String, key: String, password: String? = nil, empty: Bool = false) throws -> URL {
        if !FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            addTeardownBlock { [root] in try FileManager.default.removeItem(at: root) }
        }
        let library = VaultRepository(root: path(name))
        try library.create(password: key)
        defer { library.lock() }
        if !empty {
            let data = Data(repeating: name.utf8.first ?? 0, count: 18_436)
            let item = try library.add(data: data, name: name + ".bin", contentType: "public.data")
            try library.setDeletionProtection(ids: [item.id], enabled: true)
        }
        let archive = path(name + ".calc84backup")
        try library.backupExport(password: password).write(to: archive)
        return archive
    }

    private func openAndWait(_ model: BackupOpening) async throws {
        XCTAssertTrue(model.canOpen)
        model.open()
        XCTAssertTrue(model.working && model.attempted)
        XCTAssertFalse(model.canOpen || model.canAdd || model.complete)
        XCTAssertTrue(model.passwords.isEmpty && model.retryPassword.isEmpty)
        XCTAssertTrue(model.finish().isEmpty)
        for _ in 0..<1_200 where model.working { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertFalse(model.working)
        XCTAssertNil(model.checking)
    }

    func testPastePreservesDistinctBytesAndRejectsOverflowWithoutChangingRows() throws {
        let choices = ["Family", "School"].map { BackupSelection(path($0)) }
        let model = BackupOpening(choices, destination: .library)
        let row = try XCTUnwrap(model.passwords.first).id
        model.assign([choices[0].id], to: row)
        let composed = "  Sample \u{e9}  ", decomposed = "  Sample e\u{301}  "
        model.paste(["\r\n\n"])
        XCTAssertNotNil(model.notice)
        XCTAssertFalse(model.canOpen)
        model.paste([composed + "\n" + decomposed, "extra sample"])
        XCTAssertNotNil(model.notice)
        XCTAssertEqual(model.passwords.map(\.id), [row])
        XCTAssertFalse(model.canOpen)
        model.paste([composed, String(repeating: "x", count: 32 * 1026 + 1)])
        XCTAssertNotNil(model.notice)
        XCTAssertFalse(model.canOpen)
        model.paste([composed + "\r\n" + composed + "\n", decomposed])
        XCTAssertNil(model.notice)
        XCTAssertTrue(model.canOpen)
        XCTAssertFalse(model.canAdd)
        XCTAssertEqual(model.passwords.count, 2)
        let first = try XCTUnwrap(model.passwords.first)
        XCTAssertEqual(first.id, row)
        XCTAssertEqual(first.first, [choices[0].id])
        XCTAssertTrue(first.text.utf8.elementsEqual(composed.utf8))
        XCTAssertTrue(model.passwords.last?.text.utf8.elementsEqual(decomposed.utf8) == true)
        model.close()
        model.paste([composed])
        XCTAssertTrue(model.passwords.isEmpty)
        XCTAssertFalse(model.canOpen)
    }

    func testPriorityCanBeSharedReassignedAndResetWithoutCollidingOnFilenames() throws {
        let a = BackupSelection(path("A"), displayName: "Family.calc84backup")
        let b = BackupSelection(path("B"), displayName: "Family.calc84backup")
        let model = BackupOpening([a, b], destination: .setup)
        XCTAssertEqual(model.files.map(\.name), ["Family 1", "Family 2"])
        model.add()
        model.add()
        XCTAssertEqual(model.passwords.count, 2)
        let first = try XCTUnwrap(model.passwords.first).id
        let second = try XCTUnwrap(model.passwords.last).id
        model.setPriority([a.id, UUID()], for: first)
        model.assign([b.id], to: first)
        XCTAssertEqual(model.passwords.map(\.first), [[a.id, b.id], []])
        model.setPriority([a.id], for: second)
        model.assign([b.id], to: UUID())
        XCTAssertEqual(model.passwords.map(\.first), [[b.id], [a.id]])
        model.assign([a.id], to: nil)
        XCTAssertEqual(model.passwords.map(\.first), [[b.id], []])
        XCTAssertFalse(model.canOpen)
        for count in [1, 33] {
            let invalid = BackupOpening((0..<count).map { BackupSelection(path("item-\($0)")) }, destination: .library)
            invalid.paste([schoolPassword])
            XCTAssertFalse(invalid.canOpen)
        }
    }

    func testSetupCombinesSplitAndSingleStagesWithQueuedFileAfterPriorityFallback() async throws {
        let family = try fixture("Family", key: familyKey)
        let school = try fixture("School", key: VaultCode.generateRecovery(), password: schoolPassword)
        let queued = try fixture("Travel", key: familyKey)
        let parts = try BackupPartSet.split(family, into: root, partBytes: 8191)
        let files = try BackupSelection.groupedCopies((parts.urls.reversed() + [school]).map {
            BackupSelection($0, owned: true)
        })
        defer { withExtendedLifetime(files) {} }
        let model = BackupOpening(files, destination: .setup)
        XCTAssertEqual(model.files.map(\.parts), [parts.urls.count, 1])
        model.paste([schoolPassword, familyKey])
        // An incorrect priority is a hint. The second supplied key can still open Family.
        let first = try XCTUnwrap(model.passwords.first).id
        model.setPriority(Set(files.map(\.id)), for: first)
        try await openAndWait(model)
        XCTAssertTrue(model.complete)
        var entries = try model.finish().map { ready -> SetupEntry in
            guard case .setup(let item) = ready else { throw VaultError.invalidBackup }
            return .ready(item)
        }
        XCTAssertEqual(entries.map(\.id), files.map(\.id))
        XCTAssertTrue(model.finish().isEmpty && model.ready.isEmpty)
        entries.append(.queued(.init(backup: BackupSelection(queued), recovery: familyKey)))
        // Ready stages own all the data needed to finish setup.
        for file in parts.urls + [school] { try FileManager.default.removeItem(at: file) }
        XCTAssertGreaterThan(try SetupEntry.additionalBytes(for: entries), 0)
        let engine = VaultEngine(root: path("created"))
        let key = VaultCode.generateRecovery()
        defer { withExtendedLifetime(entries) {} }
        _ = try await engine.initializeFromSources(entries.map(\.source), recovery: key)
        await engine.lock()
        let restored = try await engine.unlock(password: key)
        XCTAssertEqual(restored.map(\.name).sorted(), ["Family.bin", "School.bin", "Travel.bin"])
        XCTAssertTrue(restored.allSatisfy(\.isDeletionProtected))
    }

    func testLibraryRetryRetainsOnlyVerifiedSourceAndReturnsOriginalPickerOrder() async throws {
        let family = BackupSelection(try fixture("Family", key: familyKey))
        let school = BackupSelection(try fixture("School", key: VaultCode.generateRecovery(), password: schoolPassword))
        let model = BackupOpening([school, family], destination: .library)
        model.paste([familyKey, "Unused sample password"])
        try await openAndWait(model)
        XCTAssertFalse(model.complete)
        XCTAssertTrue(model.finish().isEmpty && model.errors.isEmpty)
        guard case .library(let retained) = model.ready[family.id] else { return XCTFail("Missing verified file") }
        XCTAssertNil(model.ready[school.id])
        model.add()
        model.paste([schoolPassword])
        XCTAssertTrue(model.passwords.isEmpty)
        // Removing both originals proves that a retry reads only the pending one.
        try FileManager.default.removeItem(at: family.url)
        let pending = path("pending")
        try FileManager.default.moveItem(at: school.url, to: pending)
        let firstRetry = try XCTUnwrap(model.retryID)
        model.updateRetry(schoolPassword, id: firstRetry)
        try await openAndWait(model)
        XCTAssertEqual(Set(model.errors.keys), [school.id])
        XCTAssertFalse(model.complete)
        XCTAssertTrue(model.finish().isEmpty)
        try FileManager.default.moveItem(at: pending, to: school.url)
        model.updateRetry("late keyboard callback", id: firstRetry)
        XCTAssertTrue(model.retryPassword.isEmpty)
        model.updateRetry(schoolPassword, id: try XCTUnwrap(model.retryID))
        try await openAndWait(model)
        XCTAssertTrue(model.complete && model.errors.isEmpty)
        let verified = try model.finish().map { ready -> VerifiedBackup in
            guard case .library(let item) = ready else { throw VaultError.invalidBackup }
            return item
        }
        XCTAssertEqual(verified.map(\.name), [school.displayName, family.displayName])
        XCTAssertTrue(verified.last === retained)
        XCTAssertTrue(model.ready.isEmpty && model.finish().isEmpty)
        XCTAssertFalse(model.canOpen || model.canAdd)
    }

    func testSharedKeyAndDuplicateSnapshotsReachOneReviewBeforeAnyWrite() async throws {
        let original = try fixture("Family", key: familyKey)
        let copy = path("copy.calc84backup")
        try FileManager.default.copyItem(at: original, to: copy)
        let model = BackupOpening([BackupSelection(original), BackupSelection(copy)], destination: .library)
        model.paste([familyKey])
        try await openAndWait(model)
        let verified = model.finish().compactMap { ready -> VerifiedBackup? in
            if case .library(let item) = ready { return item }
            return nil
        }
        XCTAssertEqual(Set(verified.map(\.id)).count, 2)
        let destination = VaultEngine(root: path("library"))
        _ = try await destination.create(password: VaultCode.generateRecovery())
        let batch = BackupBatch()
        defer { batch.clear() }
        try await batch.append(contentsOf: verified, to: destination)
        let plan = try XCTUnwrap(batch.plan)
        let match = try XCTUnwrap(plan.matches.first)
        XCTAssertEqual(plan.incoming.count, 2)
        XCTAssertEqual(plan.matches.count, 1)
        XCTAssertFalse(match.hasLocal)
        XCTAssertTrue(batch.skip)
        XCTAssertEqual(batch.selected.count, 1)
        let alternate = try XCTUnwrap(match.copies.last)
        batch.toggle(alternate, in: match)
        XCTAssertEqual(batch.selected, plan.suggested)
        batch.setSkipping(false)
        batch.toggle(alternate, in: match)
        XCTAssertEqual(batch.selected, plan.incoming)
        batch.setSkipping(true)
        XCTAssertEqual(batch.selected, plan.suggested)
        let result = try await destination.importReview(plan, selected: batch.selected, skipDuplicates: batch.skip)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertTrue(result.items.first?.isDeletionProtected == true)
    }

    func testCloseInvalidatesQueuedWorkAndClearsVerifiedAndPendingEntries() async throws {
        let files = [BackupSelection(try fixture("Family", key: familyKey)),
                     BackupSelection(try fixture("Empty", key: familyKey, empty: true))]
        let cancelled = BackupOpening(files, destination: .library)
        cancelled.paste([familyKey])
        cancelled.open()
        XCTAssertTrue(cancelled.working)
        cancelled.close()
        // Let a second real operation finish before checking for stale callbacks.
        let current = BackupOpening(files, destination: .library)
        current.paste([familyKey])
        try await openAndWait(current)
        XCTAssertEqual(Set(current.ready.keys), [files[0].id])
        XCTAssertEqual(Set(current.errors.keys), [files[1].id])
        XCTAssertFalse(current.complete)
        let verifiedDirectory = try XCTUnwrap(current.ready.values.compactMap { ready -> URL? in
            if case .library(let item) = ready { return item.source.root }
            return nil
        }.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: verifiedDirectory.path))
        let retry = try XCTUnwrap(current.retryID)
        current.updateRetry(familyKey, id: retry)
        XCTAssertTrue(current.canOpen)
        current.close()
        current.updateRetry(familyKey, id: retry)
        XCTAssertNil(current.retryID)
        for model in [cancelled, current] {
            model.add()
            model.paste([familyKey])
            model.open()
            XCTAssertTrue(model.passwords.isEmpty && model.retryPassword.isEmpty)
            XCTAssertTrue(model.ready.isEmpty && model.errors.isEmpty && model.finish().isEmpty)
            XCTAssertFalse(model.working || model.complete || model.canOpen || model.canAdd)
            XCTAssertNil(model.checking)
        }
        for _ in 0..<200 where FileManager.default.fileExists(atPath: verifiedDirectory.path) {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: verifiedDirectory.path))
        XCTAssertTrue(files.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) })
    }
}
#endif
