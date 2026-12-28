import XCTest
@testable import CalcCore

final class UtilityOrderTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let recovery = VaultCode.generateRecovery()
    private var library: VaultRepository!
    private var ids: [UUID] = []
    private var orders: URL { library.root.appendingPathComponent("local-orders") }

    override func setUpWithError() throws {
        library = VaultRepository(root: directory.appendingPathComponent("vault"))
        try library.create(password: recovery)
        ids = try (0..<5).map { i in
            try library.add(data: Data([UInt8(i)]), name: "\(i).jpg", contentType: "public.jpeg").id
        }
        try library.setPreviewHidden(ids: Set(ids[0...2]), enabled: true)
        try library.updateMany(ids: Set(ids[2...3]), deleted: true)
    }
    override func tearDownWithError() throws {
        library.lock()
        try FileManager.default.removeItem(at: directory)
    }

    func testEngineOrdersAreIndependentAcrossLockAndRelaunch() async throws {
        let credential = try library.credential()
        library.lock()
        let engine = VaultEngine(root: library.root)
        _ = try await engine.unlock(credential: credential)
        try await engine.saveOrder([ids[1], ids[0]], for: .hidden)
        try await engine.saveOrder([ids[2], ids[3]], for: .recentlyDeleted)
        try await engine.saveOrder([ids[0], ids[1]], for: .hidden)
        await engine.lock()
        do {
            _ = try await engine.savedOrder(for: .hidden)
            XCTFail("Locked read succeeded")
        } catch VaultError.locked {}
        do {
            try await engine.saveOrder([], for: .recentlyDeleted)
            XCTFail("Locked write succeeded")
        } catch VaultError.locked {}

        let reopened = VaultEngine(root: library.root)
        _ = try await reopened.unlock(password: recovery)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await reopened.saveOrder([ids[1], ids[0]], for: .hidden)
        }
        do {
            try await cancelled.value
            XCTFail("Cancelled write succeeded")
        } catch is CancellationError {}
        let hidden = try await reopened.savedOrder(for: .hidden)
        let deleted = try await reopened.savedOrder(for: .recentlyDeleted)
        XCTAssertEqual(hidden, [ids[0], ids[1]])
        XCTAssertEqual(deleted, [ids[2], ids[3]])
        await reopened.lock()
    }

    func testOnlyCurrentVisibleMembersCanBeOrderedAndStaleEntriesAreSkipped() throws {
        XCTAssertTrue(try library.savedOrder(for: .hidden).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orders.path))
        let hidden = [ids[1], ids[0]], deleted = [ids[2], ids[3]]
        try library.saveOrder(hidden, for: .hidden)
        try library.saveOrder(deleted, for: .recentlyDeleted)
        for invalid in [[], [ids[0]], [ids[0], ids[0]], [ids[1], ids[2]], [ids[1], ids[4]], [ids[1], UUID()]] {
            XCTAssertThrowsError(try library.saveOrder(invalid, for: .hidden))
        }
        XCTAssertThrowsError(try library.saveOrder(hidden, for: .recentlyDeleted))
        XCTAssertEqual(try library.savedOrder(for: .hidden), hidden)
        XCTAssertEqual(try library.savedOrder(for: .recentlyDeleted), deleted)

        try library.setPreviewHidden(ids: [ids[0]], enabled: false)
        try library.update(id: ids[2], deleted: false)
        try library.remove(id: ids[3])
        XCTAssertEqual(try library.savedOrder(for: .hidden), [ids[1]])
        XCTAssertEqual(try library.savedOrder(for: .recentlyDeleted), [])
        XCTAssertThrowsError(try library.saveOrder(hidden, for: .hidden))
        try library.saveOrder([ids[2], ids[1]], for: .hidden)
        try library.saveOrder([], for: .recentlyDeleted)

        var item = try XCTUnwrap(library.items.first { $0.id == self.ids[2] })
        for flag in [\VaultItem.isThumbnail, \.isCompanion, \.pendingImport] {
            item[keyPath: flag] = true
            XCTAssertFalse(UtilityCollection.hidden.includes(item))
            item.deletedAt = Date()
            XCTAssertFalse(UtilityCollection.recentlyDeleted.includes(item))
            item.deletedAt = nil
            item[keyPath: flag] = nil
        }
    }

    func testOrdersDoNotChangeContentProtectionOrReceiptsAndAreAbsentFromBackups() throws {
        try library.setDeletionProtection(ids: [ids[0]], enabled: true)
        try library.setCloudPolicy(.init(mode: .automatic), provider: .mega)
        try library.setCloudLock(ids: [ids[4]], enabled: true)
        var search = PrivateSearchIndex()
        search.enabled = true
        search.entries[ids[4]] = "local text"
        try library.saveSearchIndex(search)
        let before = library.items
        let plan = try library.cloudPlan(provider: .mega)
        var receipt = CloudReceipt()
        receipt.vaultID = plan.snapshot.vaultID
        receipt.snapshotID = plan.snapshot.id
        receipt.saved = Date()
        receipt.revision = plan.revision
        let files = ["index.enc", "header.json", "search.enc"].map { library.root.appendingPathComponent($0) }
        let bytes = try files.map { try Data(contentsOf: $0) }

        try library.saveOrder([ids[0], ids[1]], for: .hidden)
        try library.saveOrder([ids[2], ids[3]], for: .recentlyDeleted)
        XCTAssertEqual(library.items, before)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, bytes)
        XCTAssertNil(try library.automaticCloudPlan(provider: .mega, receipt: receipt))
        let after = try library.cloudPlan(provider: .mega)
        XCTAssertEqual(after.itemIDs, [ids[1]])
        XCTAssertEqual(after.sources, plan.sources)
        let cloud = directory.appendingPathComponent("cloud.c84backup")
        try CloudBackup.assemble(after.snapshot, objects: after.sources, to: cloud)
        let local = directory.appendingPathComponent("files.c84backup")
        try library.exportBackup(to: local)
        for archive in [local, cloud] {
            let copy = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
            try copy.restore(from: archive, password: recovery)
            if archive == local { XCTAssertEqual(copy.items, before) }
            for collection in UtilityCollection.allCases {
                XCTAssertEqual(try copy.savedOrder(for: collection), [])
            }
        }
    }

    func testSwappedDamagedOrOversizeOrdersCannotDiscloseIDsOrBlockTheOtherCollection() throws {
        let hidden = [ids[1], ids[0]], deleted = [ids[3], ids[2]]
        try library.saveOrder(hidden, for: .hidden)
        try library.saveOrder(deleted, for: .recentlyDeleted)
        let first = orders.appendingPathComponent("1.enc"), second = orders.appendingPathComponent("2.enc")
        let original = try Data(contentsOf: first)
        for id in hidden { XCTAssertNil(original.range(of: Data(id.uuidString.utf8))) }
        #if os(iOS)
        XCTAssertEqual(try orders.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #endif
        for bytes in [try Data(contentsOf: second), Data(original.dropLast()), Data(count: 256 * 1024)] {
            try bytes.write(to: first)
            XCTAssertThrowsError(try library.savedOrder(for: .hidden))
            XCTAssertEqual(try library.savedOrder(for: .recentlyDeleted), deleted)
        }
        try library.saveOrder(hidden, for: .hidden)
        XCTAssertEqual(try library.savedOrder(for: .hidden), hidden)
    }

    func testRecoveryReplacementKeepsLocalOrderAndResetRejectsStaleSessions() throws {
        let hidden = [ids[0], ids[1]]
        try library.saveOrder(hidden, for: .hidden)
        let stale = VaultRepository(root: library.root)
        try stale.unlock(credential: library.credential())
        let newKey = VaultCode.generateRecovery()
        let archive = directory.appendingPathComponent("replacement.c84backup")
        let proposal = try library.prepareReplacement(recovery: newKey, archive: archive)
        try library.finishReplacement(proposal, saved: archive)
        XCTAssertThrowsError(try stale.savedOrder(for: .hidden))
        XCTAssertThrowsError(try stale.saveOrder(hidden, for: .hidden))
        XCTAssertThrowsError(try library.unlock(password: recovery))
        XCTAssertThrowsError(try library.savedOrder(for: .hidden))
        try library.unlock(password: newKey)
        XCTAssertEqual(try library.savedOrder(for: .hidden), hidden)
        try stale.unlock(credential: library.credential())
        let bytes = try Data(contentsOf: orders.appendingPathComponent("1.enc"))
        try library.erase(expectedID: library.identifier())
        XCTAssertFalse(FileManager.default.fileExists(atPath: orders.path))
        try library.create(password: newKey)
        XCTAssertThrowsError(try stale.saveOrder(hidden, for: .hidden))
        XCTAssertEqual(try library.savedOrder(for: .hidden), [])
        try library.saveOrder([], for: .hidden)
        try bytes.write(to: orders.appendingPathComponent("1.enc"))
        XCTAssertThrowsError(try library.savedOrder(for: .hidden))
    }
}
