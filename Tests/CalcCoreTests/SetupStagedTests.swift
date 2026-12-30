import XCTest
@testable import CalcCore

final class SetupStagedTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private func path(_ name: String) -> URL { root.appendingPathComponent(name) }
    private func repo(_ name: String) -> VaultRepository { VaultRepository(root: path(name)) }
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func makeSource(password: String, _ name: String) throws -> URL {
        let library = repo(name), file = path(name + ".calc84backup")
        try library.create(password: password)
        let photo = try library.add(data: Data(name.utf8), name: name + ".jpg", contentType: "public.jpeg")
        try library.setPreviewHidden(ids: [photo.id], enabled: true)
        try library.organize(ids: [photo.id], albums: ["Keep"], tags: ["visit"], mode: .add)
        try library.setDeletionProtection(ids: [photo.id], enabled: true)
        try library.setCloudPolicy(.init(blocked: [photo.id]), provider: .koofr)
        try library.setAlbumPreference(.init(pinned: true), name: "Empty", createOnly: true)
        try library.changeFolder(.create("Travel"))
        let other = try library.add(data: Data((name + " delete").utf8), name: "bin.jpg", contentType: "public.jpeg")
        try library.update(id: other.id, deleted: true)
        try library.exportBackup(to: file)
        return file
    }

    func testMultiSetupReusesStagedCopiesWithASeparateFileAndRetry() throws {
        let sourceKey = VaultCode.generateRecovery(), anotherKey = VaultCode.generateRecovery()
        let start = Date().timeIntervalSince1970.rounded(.down)
        let file = try makeSource(password: sourceKey, "Family")
        let end = Date().timeIntervalSince1970
        let additional = try makeSource(password: anotherKey, "School")
        let parts = try BackupPartSet.split(file, into: root, partBytes: 503)
        let stage = repo("scratch")
        let opened = try stage.stageForSetup(from: .parts(parts), password: sourceKey)
        let created = try XCTUnwrap(opened.backupCreatedAt)
        XCTAssertTrue((start...end).contains(created.timeIntervalSince1970))
        XCTAssertNil(stage.restoredBackupCreatedAt)
        XCTAssertThrowsError(try stage.credential())
        // The original picker's copies were released after opening.
        for url in parts.urls { try FileManager.default.removeItem(at: url) }
        let target = repo("installed"), newKey = VaultCode.generateRecovery()
        XCTAssertThrowsError(try target.initializeFromSources([.staged(opened)], recovery: sourceKey)) {
            XCTAssertEqual($0 as? VaultError, .invalidRecovery)
        }
        XCTAssertFalse(target.exists)
        XCTAssertThrowsError(try target.initializeFromSources([
            .staged(opened), .file(.init(url: additional, recovery: sourceKey))
        ], recovery: newKey))
        XCTAssertFalse(target.exists)
        XCTAssertTrue(stage.exists)
        try target.initializeFromSources([
            .staged(opened), .file(.init(url: additional, recovery: anotherKey))
        ], recovery: newKey)
        target.lock()
        XCTAssertThrowsError(try target.unlock(password: sourceKey))
        try target.unlock(password: newKey)
        XCTAssertEqual(target.items.count, 4)
        XCTAssertEqual(target.items.filter { $0.deletedAt != nil }.count, 2)
        let live = target.items.filter { $0.deletedAt == nil }
        XCTAssertTrue(live.allSatisfy { $0.isDeletionProtected && $0.isPreviewHidden && $0.tags == ["visit"] })
        XCTAssertEqual(Set(live.map(\.id)), try target.cloudPreferences()[.koofr].blocked)
        XCTAssertEqual(try target.albumDirectory().folders.map(\.name), ["Travel"])
        XCTAssertTrue(try target.albumPreferences()["Empty"]?.pinned == true)
        XCTAssertEqual(try Data(contentsOf: file).count, Int(opened.byteCount))
    }

    func testRejectChangedStagedCatalogBeforeCreatingAnything() throws {
        let key = VaultCode.generateRecovery()
        let file = try makeSource(password: key, "Family")
        let stage = repo("scratch"), destination = repo("destination")
        let ready = try stage.stageForSetup(from: .single(file), password: key)
        try stage.unlock(password: key)
        try stage.changeFolder(.create("Unexpected"))
        stage.lock()
        XCTAssertThrowsError(try destination.initializeFromSources([.staged(ready)], recovery: VaultCode.generateRecovery())) {
            XCTAssertEqual($0 as? VaultError, .changed)
        }
        XCTAssertFalse(destination.exists)
        XCTAssertTrue(stage.exists)
    }
}
