import XCTest
@testable import CalcCore

final class BackupImportTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    private func library(_ name: String, password: String = "a sufficiently long recovery password") throws -> VaultRepository {
        let value = VaultRepository(root: directory.appendingPathComponent(name))
        try value.create(password: password); return value
    }
    private func preview(_ source: VaultRepository, password: String = "a sufficiently long recovery password") throws -> VaultRepository {
        let backup = directory.appendingPathComponent(UUID().uuidString + ".c84backup")
        try source.exportBackup(to: backup)
        let preview = VaultRepository(root: directory.appendingPathComponent(UUID().uuidString))
        try preview.restore(from: backup, password: password)
        return preview
    }
    func testSelectedItemsReencryptUnderCurrentKeyAndKeepDates() throws {
        let source = try library("old"), destination = try library("new", password: "a different recovery password")
        let existing = try destination.add(data: Data("keep".utf8), name: "existing", contentType: "public.data")
        let date = Date(timeIntervalSince1970: 1_650_000_000)
        let chosen = try source.add(data: Data("new photo".utf8), name: "photo.jpg", contentType: "public.jpeg", details: .init(captured: date))
        try source.update(id: chosen.id, favorite: true, album: "Travel")
        _ = try source.add(data: Data("leave behind".utf8), name: "other.jpg", contentType: "public.jpeg")
        let originalKey = try destination.credential(), originalHeader = try Data(contentsOf: destination.root.appendingPathComponent("header.json"))
        let result = try destination.importBackup(preview(source), selected: [chosen.id])
        XCTAssertEqual(result.added, 1); XCTAssertEqual(result.skipped, 0)
        let imported = try XCTUnwrap(result.items.first { $0.name == "photo.jpg" })
        XCTAssertNotEqual(imported.id, chosen.id)
        XCTAssertEqual(imported.captured, date); XCTAssertEqual(imported.added, chosen.added)
        XCTAssertEqual(imported.favorite, true); XCTAssertEqual(imported.album, "Travel")
        XCTAssertEqual(try destination.contents(of: imported.id), Data("new photo".utf8))
        XCTAssertEqual(try destination.contents(of: existing.id), Data("keep".utf8))
        XCTAssertEqual(try destination.credential().key, originalKey.key)
        XCTAssertEqual(try Data(contentsOf: destination.root.appendingPathComponent("header.json")), originalHeader)
        let export = directory.appendingPathComponent("merged.c84backup"); try destination.exportBackup(to: export)
        let roundtrip = VaultRepository(root: directory.appendingPathComponent("roundtrip"))
        XCTAssertThrowsError(try roundtrip.restore(from: export, password: "a sufficiently long recovery password"))
        try roundtrip.restore(from: export, password: "a different recovery password")
        XCTAssertEqual(roundtrip.items.count, 2)
    }
    func testDuplicateContentAcrossDifferentIDsAndRepeatedImportsIsSkipped() throws {
        let source = try library("old"), destination = try library("new")
        let data = Data(repeating: 42, count: 1_100_000)
        let old = try source.add(data: data, name: "old.jpg", contentType: "public.jpeg")
        let current = try destination.add(data: data, name: "renamed.jpg", contentType: "public.jpeg")
        let checked = try preview(source)
        for _ in 0..<2 {
            let result = try destination.importBackup(checked, selected: [old.id])
            XCTAssertEqual(result.added, 0); XCTAssertEqual(result.skipped, 1)
            XCTAssertEqual(result.items.map(\.id), [current.id])
            XCTAssertNil(result.items.first?.captured, "A file's import date is not a capture date")
        }
    }
    func testDuplicateRestoresOnlyMissingCaptureDatesAndPreservesLocalAdjustments() throws {
        let source = try library("old"), destination = try library("new")
        let recorded = Date(timeIntervalSince1970: 1_650_000_000.125)
        let adjusted = recorded.addingTimeInterval(86_400)
        let details = MediaDetails(captured: recorded, latitude: 33.75, longitude: -118.25)
        let still = try source.add(data: Data([1]), name: "live.jpg", contentType: "public.jpeg", details: details)
        let motion = try source.add(data: Data([2]), name: "live.mov", contentType: "public.movie", details: details)
        try source.associate(primary: still.id, companion: motion.id, thumbnail: nil)
        let other = try source.add(data: Data([3]), name: "other.jpg", contentType: "public.jpeg", details: details)
        let local = try destination.add(data: Data([1]), name: "renamed.jpg", contentType: "public.jpeg")
        let paired = try destination.add(data: Data([2]), name: "renamed.mov", contentType: "public.movie")
        try destination.associate(primary: local.id, companion: paired.id, thumbnail: nil)
        let edited = try destination.add(data: Data([3]), name: "adjusted.jpg", contentType: "public.jpeg",
                                         details: .init(captured: adjusted, latitude: 51.5, longitude: 0.125))
        let checked = try preview(source)
        for _ in 0..<2 {
            let result = try destination.importBackup(checked, selected: [still.id, other.id])
            XCTAssertEqual(result.added, 0)
            XCTAssertEqual(result.skipped, 2)
            XCTAssertEqual(result.items.count, 3)
            for original in [local, paired, edited] {
                let item = try XCTUnwrap(result.items.first { $0.id == original.id })
                XCTAssertEqual(item.captured, original.captured ?? recorded)
                XCTAssertEqual(item.added, original.added)
                XCTAssertEqual(item.name, original.name)
                XCTAssertEqual(item.latitude, original.latitude)
                XCTAssertEqual(item.longitude, original.longitude)
            }
        }
        let restored = try preview(destination)
        XCTAssertEqual(restored.items, destination.items)
        XCTAssertEqual(try restored.contents(of: local.id), Data([1]))
        XCTAssertEqual(try restored.contents(of: paired.id), Data([2]))
    }
    func testLivePhotoCompanionAndThumbnailRemainAssociated() throws {
        let source = try library("old"), destination = try library("new")
        let primary = try source.add(data: Data("still".utf8), name: "live.jpg", contentType: "public.jpeg", pending: true)
        let motion = try source.add(data: Data("motion".utf8), name: "motion.mov", contentType: "public.movie", pending: true)
        let thumb = try source.add(data: Data("thumbnail".utf8), name: "thumb.jpg", contentType: "public.jpeg", pending: true)
        try source.associate(primary: primary.id, companion: motion.id, thumbnail: thumb.id)
        _ = try destination.add(data: Data("still".utf8), name: "ordinary.jpg", contentType: "public.jpeg")
        let review = try destination.review([ReviewSource(id: UUID(), root: source.root, credential: source.credential())])
        let expected = [5, 6, 9].reduce(Int64(2 * VaultLimits.manifestBytes)) {
            $0 + Int64(VaultStream.encryptedSize($1))
        }
        XCTAssertEqual(try review.additionalBytes(for: review.suggested), expected)
        XCTAssertThrowsError(try review.additionalBytes(for: [ReviewItemID(source: nil, item: primary.id)]))
        XCTAssertThrowsError(try review.additionalBytes(for: [ReviewItemID(source: UUID(), item: primary.id)]))
        let result = try destination.importBackup(preview(source), selected: [primary.id])
        XCTAssertEqual(result.added, 1)
        let imported = try XCTUnwrap(result.items.first { $0.companionID != nil })
        XCTAssertEqual(result.items.filter(\.visible).count, 2)
        XCTAssertEqual(try destination.contents(of: XCTUnwrap(imported.companionID)), Data("motion".utf8))
        XCTAssertEqual(try destination.contents(of: XCTUnwrap(imported.thumbnailID)), Data("thumbnail".utf8))
        let again = try destination.review([ReviewSource(id: UUID(), root: source.root, credential: source.credential())])
        XCTAssertTrue(again.suggested.isEmpty)
        XCTAssertEqual(try again.additionalBytes(for: again.suggested), Int64(2 * VaultLimits.manifestBytes))
        XCTAssertEqual(try again.additionalBytes(for: again.incoming), expected)
        try destination.verifyImportedCopies([imported.id])
    }
    func testDuplicateLivePhotosMergeIntoNewlyStagedPairAndCombineCloudBlocks() throws {
        let source = try library("old"), destination = try library("new")
        let captured = Date(timeIntervalSince1970: 1_700_000_000)
        func pair(_ name: String, date: Date?) throws -> UUID {
            let still = try source.add(data: Data([1]), name: name, contentType: "public.jpeg", details: .init(captured: date))
            let motion = try source.add(data: Data([2]), name: "motion", contentType: "public.movie", details: .init(captured: date))
            try source.associate(primary: still.id, companion: motion.id, thumbnail: nil)
            return still.id
        }
        // The newest original is staged first. Only the older duplicate has a date.
        let dated = try pair("dated", date: captured), newest = try pair("newest", date: nil)
        try source.setCloudPolicy(.init(blocked: [dated]), provider: .mega)
        try source.setCloudPolicy(.init(blocked: [newest]), provider: .koofr)
        try source.setPreviewHidden(ids: [dated], enabled: true)
        try source.setDeletionProtection(ids: [dated], enabled: true)
        let other = try destination.add(data: Data([7]), name: "other", contentType: "public.jpeg")
        try destination.setCloudPolicy(.init(selected: [other.id]), provider: .mega)
        let result = try destination.importBackup(source, selected: [newest, dated])
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.items.count, 3)
        try destination.unlock(credential: destination.credential())
        let still = try XCTUnwrap(destination.items.first { $0.name == "newest" })
        let video = try XCTUnwrap(destination.items.first { $0.id == still.companionID })
        XCTAssertEqual(still.captured, captured)
        XCTAssertEqual(video.captured, captured)
        XCTAssertTrue(still.isDeletionProtected && still.isPreviewHidden)
        let policy = try destination.cloudPreferences()
        XCTAssertEqual(policy.mega, .init(selected: [other.id], blocked: [still.id]))
        XCTAssertEqual(policy.koofr, .init(blocked: [still.id]))
        try destination.verifyImportedCopies([still.id, other.id])
    }
    func testCorruptionAfterPreviewRollsBackEntireAddition() throws {
        let source = try library("old"), destination = try library("new")
        _ = try destination.add(data: Data("keep".utf8), name: "keep", contentType: "public.data")
        let a = try source.add(data: Data("a".utf8), name: "a", contentType: "public.data")
        let b = try source.add(data: Data("b".utf8), name: "b", contentType: "public.data")
        let checked = try preview(source)
        let before = try Data(contentsOf: destination.root.appendingPathComponent("index.enc"))
        let files = try FileManager.default.contentsOfDirectory(atPath: destination.root.path).sorted()
        try Data("damaged".utf8).write(to: checked.root.appendingPathComponent(a.id.uuidString + ".enc"))
        XCTAssertThrowsError(try destination.importBackup(checked, selected: [a.id, b.id]))
        XCTAssertEqual(try Data(contentsOf: destination.root.appendingPathComponent("index.enc")), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.root.path).sorted(), files)
        XCTAssertEqual(destination.items.count, 1)
    }
    func testTwoOriginalsCannotClaimOneThumbnailInAnImport() throws {
        let source = try library("old"), destination = try library("new")
        let a = try source.add(data: Data([1]), name: "a", contentType: "public.jpeg")
        let b = try source.add(data: Data([2]), name: "b", contentType: "public.jpeg")
        let thumb = try source.add(data: Data([3]), name: "thumb", contentType: "public.jpeg")
        for item in [a, b] {
            try source.associate(primary: item.id, companion: nil, thumbnail: thumb.id)
        }
        let keep = try destination.add(data: Data([4]), name: "keep", contentType: "public.jpeg")
        let index = destination.root.appendingPathComponent("index.enc")
        let before = try Data(contentsOf: index)
        XCTAssertThrowsError(try destination.importBackup(source, selected: [a.id, b.id])) {
            XCTAssertEqual($0 as? VaultError, .invalidBackup)
        }
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(destination.items, [keep])
        XCTAssertEqual(try destination.contents(of: keep.id), Data([4]))
    }
    func testManualChoicesNeverOptInAndSourceBlocksWinWithAutomaticDestination() throws {
        let source = try library("old"), destination = try library("new")
        let photo = try source.add(data: Data("photo".utf8), name: "p", contentType: "public.jpeg")
        try source.setCloudPolicy(.init(mode: .automatic, blocked: [photo.id]), provider: .mega)
        try source.setCloudPolicy(.init(selected: [photo.id]), provider: .koofr)
        try destination.setCloudPolicy(.init(mode: .automatic), provider: .mega)
        let result = try destination.importBackup(preview(source), selected: [photo.id])
        let imported = try XCTUnwrap(result.items.first)
        let policies = try destination.cloudPreferences()
        XCTAssertTrue(policies.mega.blocked.contains(imported.id))
        XCTAssertFalse(policies.mega.includes(imported)); XCTAssertFalse(policies.koofr.includes(imported))
        XCTAssertEqual(policies.koofr.mode, .manual)

        // A later merge of the same item must apply the new provider's block
        // to its existing identity and remove any opt-in for that provider.
        try destination.setCloudPolicy(.init(selected: [imported.id]), provider: .koofr)
        try source.setCloudPolicy(.init(blocked: [photo.id]), provider: .koofr)
        let merged = try destination.importBackup(source, selected: [photo.id])
        XCTAssertEqual(merged.skipped, 1)
        XCTAssertEqual(try destination.cloudPreferences().koofr, .init(blocked: [imported.id]))
    }
    func testCancelledMergeAndInvalidSelectionLeaveDestinationUntouched() async throws {
        let source = try library("old"), destination = try library("new")
        let photo = try source.add(data: Data(repeating: 9, count: 2_100_000), name: "p", contentType: "public.jpeg")
        let checked = try preview(source), before = try Data(contentsOf: destination.root.appendingPathComponent("index.enc"))
        XCTAssertThrowsError(try destination.importBackup(checked, selected: [UUID()]))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try destination.importBackup(checked, selected: [photo.id])
        }
        do { _ = try await task.value; XCTFail("Cancelled task must fail") } catch is CancellationError {} catch { XCTFail("\(error)") }
        XCTAssertEqual(try Data(contentsOf: destination.root.appendingPathComponent("index.enc")), before)
        XCTAssertTrue(destination.items.isEmpty)
    }
    func testAllSixDesignsRemainAvailableWithClearGlassDefault() {
        XCTAssertEqual(GalleryStyle.initial, .clearGlass)
        XCTAssertEqual(Set(GalleryStyle.allCases.map(\.rawValue)).count, 6)
        XCTAssertEqual(GalleryStyle.contactSheet.columns, 4)
        XCTAssertEqual(GalleryStyle.clearGlass.aspectRatio, 0.85)
        XCTAssertEqual(GalleryStyle.nightroom.columns, 2)
    }
}
