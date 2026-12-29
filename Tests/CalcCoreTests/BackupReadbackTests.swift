import XCTest
@testable import CalcCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

final class BackupReadbackTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func library() throws -> VaultRepository {
        let repo = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
        try repo.create(password: VaultCode.generateRecovery())
        return repo
    }

    private func snapshot(_ repo: VaultRepository) throws -> [String: Data] {
        let files = try FileManager.default.contentsOfDirectory(at: repo.root, includingPropertiesForKeys: nil)
        return try Dictionary(uniqueKeysWithValues: files.map { ($0.lastPathComponent, try Data(contentsOf: $0)) })
    }

    /// Change the final byte of a valid resource without changing its ID, size or index.
    /// A plain authentication failure would not exercise the reviewed-content check.
    private func replacePayload(_ original: Data, at url: URL, id: UUID, in source: VaultRepository) throws {
        let headerData = try Data(contentsOf: source.root.appendingPathComponent("header.json"))
        let header = try JSONDecoder().decode(VaultHeader.self, from: headerData)
        let key = SymmetricKey(data: try source.credential().key)
        var changed = original
        changed[changed.count - 1] ^= 1
        let replacement = directory.appendingPathComponent(UUID().uuidString)
        try VaultStream.encrypt(changed, to: replacement, key: key, context: VaultRepository.context(header, id.uuidString))
        try Data(contentsOf: replacement).write(to: url, options: .atomic)
        XCTAssertEqual(try source.contents(of: id), changed)
    }

    private func checkRollbackAndRetry(_ item: VaultItem, in source: VaultRepository,
                                       destination: VaultRepository, skipDuplicates: Bool = true,
                                       corruptThumbnail: Bool = false) throws -> BackupImportResult {
        let input = try ReviewSource(id: UUID(), root: source.root, credential: source.credential())
        let plan = try destination.review([input])
        let selected = skipDuplicates ? plan.suggested : plan.incoming
        XCTAssertEqual(selected.count, 1)
        let credential = try destination.credential()
        let before = try snapshot(destination)
        let items = destination.items
        let index = source.root.appendingPathComponent("index.enc")
        let originalIndex = try Data(contentsOf: index)
        let url = source.root.appendingPathComponent(item.id.uuidString + ".enc")
        let encrypted = try Data(contentsOf: url)
        let original = try source.contents(of: item.id)
        XCTAssertEqual(item.storageVersion, 2)

        if corruptThumbnail {
            var damaged = encrypted
            damaged[damaged.count - 1] ^= 1
            try damaged.write(to: url, options: .atomic)
        } else {
            try replacePayload(original, at: url, id: item.id, in: source)
        }
        XCTAssertEqual(try Data(contentsOf: index), originalIndex)
        XCTAssertThrowsError(try destination.applyReview(plan, selected: selected, skipDuplicates: skipDuplicates)) {
            XCTAssertEqual($0 as? VaultError, corruptThumbnail ? .wrongPasswordOrDamaged : .changed)
        }
        XCTAssertEqual(destination.items, items)
        XCTAssertEqual(try snapshot(destination), before)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix("stage-") })
        destination.lock()
        try destination.unlock(credential: credential)
        XCTAssertEqual(destination.items, items)

        // Restore just the resource. No index rewrite, fresh review or new selection.
        try encrypted.write(to: url, options: .atomic)
        XCTAssertEqual(try source.contents(of: item.id), original)
        XCTAssertEqual(try Data(contentsOf: index), originalIndex)
        let result = try destination.applyReview(plan, selected: selected, skipDuplicates: skipDuplicates)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(try Data(contentsOf: index), originalIndex)
        destination.lock()
        try destination.unlock(credential: credential)
        XCTAssertEqual(destination.items, result.items)
        return result
    }

    func testChangedFinalChunkRejectsNewItemAndManualCopy() throws {
        let source = try library()
        let movie = Data(repeating: 3, count: VaultLimits.chunkBytes + 17)
        let item = try source.add(data: movie, name: "movie.mov", contentType: "public.movie")
        for skip in [true, false] {
            let destination = try library()
            // The changed bytes match an unrelated local candidate in automatic mode.
            // A manual copy of the original must inherit the local protections.
            var bytes = movie
            if skip { bytes[bytes.count - 1] ^= 1 }
            let local = try destination.add(data: bytes, name: "local.mov", contentType: "public.movie")
            try destination.setDeletionProtection(ids: [local.id], enabled: true)
            try destination.setPreviewHidden(ids: [local.id], enabled: true)
            _ = try destination.setCloudLock(ids: [local.id], enabled: true)
            let result = try checkRollbackAndRetry(item, in: source, destination: destination, skipDuplicates: skip)
            XCTAssertEqual(result.skipped, 0)
            XCTAssertEqual(result.items.count, 2)
            let added = try XCTUnwrap(result.items.first { $0.id != local.id })
            XCTAssertEqual(try destination.contents(of: added.id), movie)
            XCTAssertEqual(try destination.contents(of: local.id), bytes)
            XCTAssertEqual(added.isPreviewHidden, !skip)
            XCTAssertEqual(added.isDeletionProtected, !skip)
            let policies = try destination.cloudPreferences()
            for provider in CloudProvider.backupProviders {
                XCTAssertTrue(policies[provider].blocked.contains(local.id))
                XCTAssertEqual(policies[provider].blocked.contains(added.id), !skip)
            }
        }
    }

    func testChangedLivePhotoMotionAndCorruptThumbnailRejectTheWholePair() throws {
        let source = try library()
        let still = try source.add(data: Data([1]), name: "still.jpg", contentType: "public.jpeg")
        let motion = try source.add(data: Data([2, 3]), name: "motion.mov", contentType: "public.movie")
        let preview = try source.add(data: Data([4]), name: "thumb.jpg", contentType: "public.jpeg")
        try source.associate(primary: still.id, companion: motion.id, thumbnail: preview.id)
        for resource in [motion, preview] {
            let destination = try library()
            let result = try checkRollbackAndRetry(resource, in: source, destination: destination,
                                                   corruptThumbnail: resource.id == preview.id)
            XCTAssertEqual(result.items.count, 3)
            let root = try XCTUnwrap(result.items.first(where: \.visible))
            XCTAssertEqual(try destination.contents(of: root.id), Data([1]))
            XCTAssertEqual(try destination.contents(of: XCTUnwrap(root.companionID)), Data([2, 3]))
            XCTAssertEqual(try destination.contents(of: XCTUnwrap(root.thumbnailID)), Data([4]))
        }
    }

    func testChangedSkippedDuplicateCannotMergeOrPublishAnotherAddition() throws {
        let source = try library(), destination = try library()
        let local = try destination.add(data: Data([1]), name: "local.jpg", contentType: "public.jpeg")
        let match = try source.add(data: Data([1]), name: "match.jpg", contentType: "public.jpeg")
        try source.organize(ids: [match.id], albums: ["Garden"], tags: ["beach"], mode: .add)
        try source.setDeletionProtection(ids: [match.id], enabled: true)
        _ = try source.add(data: Data([2]), name: "new.jpg", contentType: "public.jpeg")

        let result = try checkRollbackAndRetry(match, in: source, destination: destination)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.items.count, 2)
        let merged = try XCTUnwrap(result.items.first { $0.id == local.id })
        XCTAssertEqual(merged.albumNames, ["Garden"])
        XCTAssertEqual(merged.tags, ["beach"])
        XCTAssertTrue(merged.isDeletionProtected)
        XCTAssertEqual(try destination.contents(of: merged.id), Data([1]))
        let added = try XCTUnwrap(result.items.first { $0.id != local.id })
        XCTAssertEqual(try destination.contents(of: added.id), Data([2]))
    }

    func testAStaleOpenDestinationCannotOverwriteAChangeMadeBeforeReview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = VaultRepository(root: root.appendingPathComponent("local"))
        try local.create(password: VaultCode.generateRecovery())
        let first = try local.add(data: Data([4]), name: "photo", contentType: "public.jpeg")
        let source = VaultRepository(root: root.appendingPathComponent("source"))
        try source.create(password: VaultCode.generateRecovery())
        _ = try source.add(data: Data([4]), name: "photo", contentType: "public.jpeg")
        let input = ReviewSource(id: UUID(), root: source.root, credential: try source.credential())

        let writer = VaultRepository(root: local.root)
        let key = try local.credential()
        try writer.unlock(credential: key)
        try writer.setPreviewHidden(ids: [first.id], enabled: true)
        writer.lock()

        XCTAssertThrowsError(try local.review([input])) { XCTAssertEqual($0 as? VaultError, .changed) }
        local.lock()
        try local.unlock(credential: key)
        XCTAssertTrue(try XCTUnwrap(local.items.first).isPreviewHidden)
        let fresh = try local.review([input])
        XCTAssertTrue(try XCTUnwrap(fresh.matches.first).concealedInOverview)
        XCTAssertNil(fresh.missingDetails)
    }
}
