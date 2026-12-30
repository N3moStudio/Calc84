import XCTest
@testable import CalcCore

final class PasswordBackupTests: XCTestCase {
    private var directory: URL!
    private func path(_ name: String) -> URL { directory.appendingPathComponent(name) }
    private func repo(_ name: String) -> VaultRepository { VaultRepository(root: path(name)) }
    private func snapshot(_ library: VaultRepository) throws -> [String: Data] {
        let paths = try FileManager.default.contentsOfDirectory(at: library.root, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: paths.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    func testPasswordBoundsAndRecoveryAmbiguity() throws {
        let valid = String(repeating: "é", count: 14)
        XCTAssertTrue(VaultCode.validBackupPassword(valid))
        XCTAssertTrue(VaultCode.validBackupPassword(String(repeating: "é", count: 512)))
        let recovery = VaultCode.generateRecovery()
        let source = repo("live")
        try source.create(password: recovery)
        for invalid in ["", String(valid.dropLast()), " " + valid, valid + "\t", valid + "\u{00a0}",
                        valid + "\nmore", valid + "\rmore", valid + "\u{2028}more",
                        String(repeating: "é", count: 513), recovery, recovery.lowercased(),
                        recovery.replacingOccurrences(of: "-", with: " "), VaultCode.normalizeRecovery(recovery)] {
            XCTAssertFalse(VaultCode.validBackupPassword(invalid))
            do {
                _ = try source.backupExport(password: invalid)
                XCTFail("Invalid input must never fall back to a normal backup")
            } catch VaultError.invalidPassword {}
        }
        source.lock()
        XCTAssertThrowsError(try source.backupExport(password: valid))
    }

    func testIndependentFilePasswordCheckRestoreAndFilesImportPreserveAllResources() async throws {
        let source = repo("live"), restored = repo("opened")
        let recovery = VaultCode.generateRecovery(), password = "Résumé " + UUID().uuidString + " MiXeD"
        try source.create(password: recovery)
        try Data(repeating: 31, count: 120).write(to: path("still"))
        try Data(repeating: 51, count: VaultLimits.chunkBytes + 9).write(to: path("video"))
        try source.addMedia(file: path("still"), name: "Synthetic.heic", contentType: "public.heic",
            details: .init(captured: Date(timeIntervalSince1970: 1_600_000_000), duration: 2, latitude: 10, longitude: -40),
            companion: path("video"), companionType: "com.apple.quicktime-movie", thumbnail: Data([2, 4, 6]))
        let photo = try XCTUnwrap(source.items.first(where: \.visible))
        try source.update(id: photo.id, favorite: true)
        try source.organize(ids: [photo.id], albums: ["Trip", "Ocean"], tags: ["beach"], mode: .add)
        try source.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "Trip")
        try source.setAlbumPreference(.init(), name: "Empty", createOnly: true)
        try source.setDeletionProtection(ids: [photo.id], enabled: true)
        try source.setPreviewHidden(ids: [photo.id], enabled: true)
        _ = try source.setCloudLock(ids: [photo.id], enabled: true)
        let deleted = try source.add(data: Data([8, 9]), name: "old.bin", contentType: "public.data")
        try source.update(id: deleted.id, deleted: true)
        let original = try source.credential(), before = try snapshot(source)
        let live = VaultEngine(root: source.root)
        _ = try await live.unlock(credential: original)
        let authority = try await live.backupExport(password: password)
        XCTAssertEqual(authority.libraryID, original.id)
        await live.lock()
        let originalFile = path("protected.calc84backup")
        let start = Date().timeIntervalSince1970.rounded(.down)
        try authority.write(to: originalFile)
        let end = Date().timeIntervalSince1970
        // A Files provider can change both the name and the modification date.
        let file = path("Calc84-2000-01-01.calc84backup")
        try FileManager.default.moveItem(at: originalFile, to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_200_000_000)],
                                              ofItemAtPath: file.path)
        XCTAssertTrue(try Calc84BackupArchive.hasSignature(file))
        let bytes = try Data(contentsOf: file)
        XCTAssertNil(bytes.range(of: Data(password.utf8)))
        XCTAssertNil(bytes.range(of: Data("Synthetic.heic".utf8)))
        XCTAssertNil(bytes.range(of: Data(repeating: 51, count: 128)))
        for incorrect in [recovery, password.lowercased(), password.decomposedStringWithCanonicalMapping] {
            XCTAssertThrowsError(try restored.restore(from: file, password: incorrect))
            XCTAssertFalse(restored.exists)
        }
        let verification = try await live.verifyBackupDetails(from: file, password: password)
        let created = try XCTUnwrap(verification.backupCreatedAt)
        XCTAssertTrue((start...end).contains(created.timeIntervalSince1970))
        XCTAssertEqual(verification.itemCount, 2)
        XCTAssertFalse(verification.metadataRecovered)
        try restored.restore(from: file, password: password)
        XCTAssertEqual(restored.restoredBackupCreatedAt, created)
        let archived = try restored.credential()
        XCTAssertNotEqual(archived.id, original.id)
        XCTAssertFalse(archived.key == original.key)
        XCTAssertEqual(restored.items, source.items)
        XCTAssertEqual(try restored.albumPreferences(), try source.albumPreferences())
        XCTAssertEqual(try restored.cloudPreferences(), try source.cloudPreferences())
        for item in source.items {
            XCTAssertTrue(try restored.contents(of: item.id) == source.contents(of: item.id))
            let name = item.id.uuidString + ".enc"
            XCTAssertTrue(try Data(contentsOf: restored.root.appendingPathComponent(name)) != before[name])
        }
        let destination = VaultEngine(root: path("files-import"))
        _ = try await destination.create(password: VaultCode.generateRecovery())
        let review = try await destination.reviewBackups([.init(id: UUID(), root: restored.root, credential: archived)])
        XCTAssertEqual(review.incoming.count, 1)
        let imported = try await destination.importReview(review, selected: review.incoming, skipDuplicates: true)
        XCTAssertEqual(imported.added, 1)
        let copy = try XCTUnwrap(imported.items.first(where: \.visible))
        XCTAssertEqual(copy.added, photo.added)
        XCTAssertEqual(copy.captured, photo.captured)
        XCTAssertTrue(copy.isPreviewHidden && copy.isDeletionProtected)
        XCTAssertEqual(copy.albumNames, ["Trip", "Ocean"])
        XCTAssertEqual(copy.tags, ["beach"])
        let video = try await destination.contents(id: XCTUnwrap(copy.companionID))
        let thumbnail = try await destination.contents(id: XCTUnwrap(copy.thumbnailID))
        XCTAssertTrue(try video == Data(contentsOf: path("video")))
        XCTAssertEqual(thumbnail, Data([2, 4, 6]))
        let policy = try await destination.cloudPreferences()
        for provider in CloudProvider.backupProviders { XCTAssertTrue(policy[provider].blocked.contains(copy.id)) }
        let setup = repo("setup")
        try setup.initializeFromBackups([.init(url: file, recovery: password)], recovery: VaultCode.generateRecovery())
        let setupPhoto = try XCTUnwrap(setup.items.first { $0.visible && $0.deletedAt == nil })
        XCTAssertEqual(setupPhoto.added, photo.added)
        XCTAssertEqual(setupPhoto.captured, photo.captured)
        XCTAssertNotNil(try setup.albumPreferences()["Empty"])
        XCTAssertTrue(setup.items.contains { $0.deletedAt != nil })
        XCTAssertTrue(try snapshot(source) == before)
        source.lock()
        XCTAssertThrowsError(try source.unlock(password: password))
        try source.unlock(password: recovery)
        XCTAssertTrue(try source.credential().key == original.key)
    }

    func testEveryProtectionCombinationSurvivesFilesImportAndFreshSetupAfterRelocking() throws {
        let source = repo("original")
        let key = VaultCode.generateRecovery(), password = "Test backup " + UUID().uuidString
        try source.create(password: key)
        // A single protected item would not catch one flag turning on the others.
        for mask in 0..<8 {
            let item = try source.add(data: Data([UInt8(mask)]), name: "\(mask).jpg", contentType: "public.jpeg")
            if mask & 1 != 0 { try source.setPreviewHidden(ids: [item.id], enabled: true) }
            if mask & 2 != 0 { try source.setDeletionProtection(ids: [item.id], enabled: true) }
            if mask & 4 != 0 { _ = try source.setCloudLock(ids: [item.id], enabled: true) }
        }
        func check(_ target: VaultRepository, unlock: String) throws {
            target.lock()
            try target.unlock(password: unlock)
            let preferences = try target.cloudPreferences()
            XCTAssertEqual(target.items.count, 8)
            var seen = Set<Int>()
            for item in target.items {
                let mask = Int(try XCTUnwrap(target.contents(of: item.id).first))
                seen.insert(mask)
                XCTAssertEqual(item.isPreviewHidden, mask & 1 != 0)
                XCTAssertEqual(item.isDeletionProtected, mask & 2 != 0)
                for provider in CloudProvider.backupProviders {
                    XCTAssertEqual(preferences[provider].blocked.contains(item.id), mask & 4 != 0)
                }
            }
            XCTAssertEqual(seen, Set(0..<8))
        }
        for usePassword in [false, true] {
            let file = path("\(usePassword).calc84backup")
            let secret = usePassword ? password : key
            if usePassword { try source.backupExport(password: password).write(to: file) }
            else { try source.exportBackup(to: file) }
            let setup = repo("setup-\(usePassword)"), existing = repo("existing-\(usePassword)")
            let setupKey = VaultCode.generateRecovery(), importKey = VaultCode.generateRecovery()
            try setup.initializeFromBackups([.init(url: file, recovery: secret)], recovery: setupKey)
            try check(setup, unlock: setupKey)
            try existing.create(password: importKey)
            let opened = repo("checked-\(usePassword)")
            try opened.restore(from: file, password: secret)
            let review = try existing.review([.init(id: UUID(), root: opened.root, credential: opened.credential())])
            let result = try existing.applyReview(review, selected: review.suggested, skipDuplicates: true)
            XCTAssertEqual(result.added, 8)
            try check(existing, unlock: importKey)
        }
    }

    func testFreshIdentityPerExportAndUnchangedDefault() throws {
        let source = repo("live"), normal = repo("default"), a = repo("first"), b = repo("second")
        let recovery = VaultCode.generateRecovery(), password = UUID().uuidString
        try source.create(password: recovery)
        let original = try source.credential()
        for copy in [a, b] {
            let file = path(UUID().uuidString)
            try source.backupExport(password: password).write(to: file)
            try copy.restore(from: file, password: password)
            XCTAssertNotEqual(try copy.identifier(), original.id)
            XCTAssertFalse(try copy.credential().key == original.key)
        }
        XCTAssertNotEqual(try a.identifier(), try b.identifier())
        XCTAssertFalse(try a.credential().key == b.credential().key)
        let file = path("regular.calc84backup")
        try source.backupExport().write(to: file)
        XCTAssertThrowsError(try normal.restore(from: file, password: password))
        try normal.restore(from: file, password: recovery)
        XCTAssertEqual(try normal.identifier(), original.id)
        XCTAssertTrue(try normal.credential().key == original.key)
    }

    func testCancellationDamageAndExistingDestinationFailClosed() async throws {
        let source = repo("live"), file = path("cancelled.calc84backup")
        try source.create(password: VaultCode.generateRecovery())
        let item = try source.add(data: Data(repeating: 7, count: VaultLimits.chunkBytes + 3),
                                  name: "large.bin", contentType: "public.data")
        let original = try snapshot(source)
        let authority = try source.backupExport(password: UUID().uuidString)
        for phase in [BackupProgress.Stage.copyingSnapshot, .writingArchive] {
            let work = Task.detached {
                try authority.write(to: file) { report in
                    if report.stage == phase && report.completed > 0 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            do { try await work.value; XCTFail("Cancelled backup was published") }
            catch is CancellationError {}
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["live"])
            XCTAssertTrue(try snapshot(source) == original)
        }
        let existing = path("existing")
        try Data([1]).write(to: existing)
        XCTAssertThrowsError(try authority.write(to: existing))
        XCTAssertEqual(try Data(contentsOf: existing), Data([1]))
        let resource = source.root.appendingPathComponent(item.id.uuidString + ".enc")
        var corrupted = try Data(contentsOf: resource)
        corrupted[corrupted.count - 1] ^= 1
        try corrupted.write(to: resource)
        XCTAssertThrowsError(try authority.write(to: file))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(try Data(contentsOf: resource) == corrupted)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix("snapshot-") })
    }

    func testLegacySingleRecordReencryptedWithExistingFormat() throws {
        let source = repo("legacy"), copy = repo("copy")
        let old = UUID().uuidString, password = UUID().uuidString
        let header = VaultHeader(id: UUID(), salt: VaultCrypto.random(32), rounds: VaultCrypto.rounds)
        let key = try VaultCrypto.derive(password: old, salt: header.salt, rounds: header.rounds)
        let item = VaultItem(id: UUID(), name: "legacy", contentType: "public.data", byteCount: 3, added: Date())
        let index = try JSONEncoder().encode(VaultManifest(version: 1, items: [item]))
        try FileManager.default.createDirectory(at: source.root, withIntermediateDirectories: false)
        try JSONEncoder().encode(header).write(to: source.root.appendingPathComponent("header.json"))
        try VaultCrypto.seal(index, key: key, context: VaultRepository.context(header, "manifest"))
            .write(to: source.root.appendingPathComponent("index.enc"))
        try VaultCrypto.seal(Data([7, 8, 9]), key: key, context: VaultRepository.context(header, item.id.uuidString))
            .write(to: source.root.appendingPathComponent(item.id.uuidString + ".enc"))
        try source.unlock(password: old)
        let before = try snapshot(source), file = path("legacy.calc84backup")
        try source.backupExport(password: password).write(to: file)
        try copy.restore(from: file, password: password)
        XCTAssertEqual(try copy.contents(of: item.id), Data([7, 8, 9]))
        XCTAssertEqual(copy.items, source.items)
        XCTAssertTrue(try snapshot(source) == before)
    }
}
