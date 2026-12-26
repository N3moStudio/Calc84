import XCTest
@testable import CalcCore

private actor RecoveryOnlyStore: CloudStore {
    private let files: [String: URL]
    private let badPath: String?
    private(set) var reads: [String] = []
    init(_ plan: CloudPlan, corrupt: UUID? = nil) {
        files = Dictionary(uniqueKeysWithValues: plan.snapshot.records.compactMap { record -> (String, URL)? in
            guard let url = plan.sources[record.id] else { return nil }
            return (plan.snapshot.objectPath(record), url)
        })
        badPath = plan.snapshot.records.first { $0.id == corrupt }.map { plan.snapshot.objectPath($0) }
    }
    func listPage(prefix: String, after: String?, limit: Int) async throws -> CloudListingPage { throw CloudError.permission }
    func upload(file: URL, path: String) async throws { throw CloudError.permission }
    func size(path: String) async throws -> Int? {
        guard let url = files[path] else { return nil }
        return try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }
    func download(path: String, to: URL, maximum: Int) async throws {
        reads.append(path)
        guard let file = files[path] else { throw CloudError.missing }
        var data = try Data(contentsOf: file)
        guard data.count <= maximum else { throw CloudError.service }
        if path == badPath { data[0] ^= 1 }
        try data.write(to: to, options: .withoutOverwriting)
    }
}

final class CloudRecoveryReviewTests: XCTestCase {
    private let password = "test source recovery phrase"
    private let current = "separate destination phrase"
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var scratch: URL { root.appendingPathComponent("downloads") }
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func source() throws -> (plan: CloudPlan, photo: VaultItem, video: UUID, thumb: UUID, other: UUID) {
        let repo = VaultRepository(root: root.appendingPathComponent("source"))
        try repo.create(password: password)
        let photo = try repo.add(data: Data([1, 2]), name: "Trip.heic", contentType: "public.heic",
                                 details: .init(captured: Date(timeIntervalSince1970: 1_600_000_100)))
        let video = try repo.add(data: Data([3, 4]), name: "Motion.mov", contentType: "com.apple.quicktime-movie")
        let thumb = try repo.add(data: Data([5]), name: "Small.jpg", contentType: "public.jpeg")
        try repo.associate(primary: photo.id, companion: video.id, thumbnail: thumb.id)
        try repo.update(id: photo.id, favorite: true, album: "Trip")
        let other = try repo.add(data: Data([6]), name: "Other.txt", contentType: "public.plain-text")
        let plan = try repo.cloudPlanIncludingAllForTest()
        repo.lock()
        return (plan, photo, video.id, thumb.id, other.id)
    }

    private func destination() async throws -> VaultEngine {
        let engine = VaultEngine(root: root.appendingPathComponent("destination"))
        _ = try await engine.create(password: current)
        _ = try await engine.add(data: Data([8]), name: "Existing", contentType: "public.data")
        return engine
    }

    func testPickerProtectsHiddenMetadataAndKeepsEveryOriginalSelectable() async throws {
        let source = VaultRepository(root: root.appendingPathComponent("source"))
        try source.create(password: password)
        let bytes = Data([7, 8, 9])
        let photo = try source.add(data: bytes, name: "Confidential.heic", contentType: "public.heic",
                                   details: .init(captured: Date(timeIntervalSince1970: 1_660_123_000)))
        let visible = try source.add(data: Data([2]), name: "Scenery.jpg", contentType: "public.jpeg")
        let video = try source.add(data: Data([3]), name: "Notebook.mov", contentType: "com.apple.quicktime-movie")
        try source.organize(ids: [photo.id, visible.id], albums: ["Shared"], tags: [], mode: .add)
        try source.organize(ids: [photo.id], albums: ["Secluded"], tags: ["PrivateTag"], mode: .add)
        try source.organize(ids: [video.id], albums: ["Earlier"], tags: [], mode: .add)
        try source.setPreviewHidden(ids: [photo.id], enabled: true)
        let plan = try source.cloudPlanIncludingAllForTest()
        try source.setPreviewHidden(ids: [video.id], enabled: true)
        let local = Set(source.items.filter(\.isPreviewHidden).map(\.id))
        source.lock()

        let review = try CloudRecoveryReview(plan.snapshot, password: password)
        let picker = review.picker(concealing: local)
        XCTAssertEqual(Set(picker.matches("").map(\.id)), [photo.id, video.id, visible.id])
        XCTAssertEqual(picker.hiddenIDs, [photo.id, video.id])
        let hidden = picker.rows.filter { picker.hiddenIDs.contains($0.id) }
        XCTAssertEqual(hidden.map(\.title), ["Hidden item 1", "Hidden item 2"])
        XCTAssertTrue(hidden.allSatisfy { $0.date == nil })
        for query in ["confidential", "Secluded", "privatetag", "Notebook", "Earlier"] {
            XCTAssertTrue(picker.matches(query).isEmpty)
        }
        XCTAssertEqual(picker.albums, ["Shared": [visible.id]])
        XCTAssertEqual(picker.matches("shared").map(\.id), [visible.id])
        XCTAssertEqual(picker.matches("SCENERY").first?.date, visible.chronologicalDate)
        let elsewhere = review.picker(concealing: [])
        XCTAssertEqual(elsewhere.hiddenIDs, [photo.id])
        XCTAssertEqual(elsewhere.matches("Earlier").map(\.id), [video.id])
        XCTAssertNil(elsewhere.albums["Secluded"])

        let selected = Set(picker.matches("Hidden item").map(\.id))
        XCTAssertEqual(selected, [photo.id, video.id])
        let target = try await destination()
        let result = try await review.restore(selected, from: RecoveryOnlyStore(plan), into: target, scratch: scratch)
        XCTAssertEqual(result.added, 2)
        XCTAssertFalse(result.items.contains { $0.name == visible.name })
        let restored = try XCTUnwrap(result.items.first { $0.name == photo.name })
        XCTAssertTrue(restored.isPreviewHidden)
        XCTAssertEqual(restored.captured, photo.captured)
        XCTAssertEqual(Set(restored.albumNames), ["Shared", "Secluded"])
        XCTAssertEqual(restored.tags, ["PrivateTag"])
        let data = try await target.contents(id: restored.id)
        XCTAssertEqual(data, bytes)
    }

    func testAlbumDownloadsOnlyItsPhotoAndRelatedResourcesAndPreservesCurrentKey() async throws {
        let sample = try source()
        let review = try CloudRecoveryReview(sample.plan.snapshot, password: password)
        XCTAssertEqual(Set(review.items.map(\.id)), [sample.photo.id, sample.other])
        let ids = try XCTUnwrap(review.albums["Trip"])
        XCTAssertEqual(ids, [sample.photo.id])
        let wanted = sample.plan.snapshot.records.filter { $0.id != sample.other }
        XCTAssertEqual(review.downloadBytes(for: ids), wanted.reduce(Int64(0)) { $0 + Int64($1.bytes) })
        let target = try await destination()
        let store = RecoveryOnlyStore(sample.plan, corrupt: sample.other)
        let result = try await review.restore(ids, from: store, into: target, scratch: scratch)
        let reads = await store.reads
        XCTAssertEqual(Set(reads), Set(wanted.map { sample.plan.snapshot.objectPath($0) }))
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(result.items.count, 4)
        let imported = try XCTUnwrap(result.items.first { $0.name == "Trip.heic" })
        XCTAssertNotEqual(imported.id, sample.photo.id)
        XCTAssertEqual(imported.captured, sample.photo.captured)
        XCTAssertEqual(imported.favorite, true)
        XCTAssertEqual(imported.albumNames, ["Trip"])
        let motion = try await target.contents(id: XCTUnwrap(imported.companionID))
        let thumb = try await target.contents(id: XCTUnwrap(imported.thumbnailID))
        XCTAssertEqual(motion, Data([3, 4]))
        XCTAssertEqual(thumb, Data([5]))
        let repeated = try await review.restore(ids, from: store, into: target, scratch: scratch)
        XCTAssertEqual(repeated.added, 0)
        XCTAssertEqual(repeated.skipped, 1)
        await target.lock()
        let reopened = try await target.unlock(password: current)
        XCTAssertEqual(Set(reopened.filter(\.visible).map(\.name)), ["Trip.heic", "Existing"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    func testInvalidSelectionsAndCorruptionNeverPartiallyImport() async throws {
        let sample = try source()
        XCTAssertThrowsError(try CloudRecoveryReview(sample.plan.snapshot, password: current))
        let review = try CloudRecoveryReview(sample.plan.snapshot, password: password)
        let target = try await destination()
        let store = RecoveryOnlyStore(sample.plan, corrupt: sample.thumb)
        let invalidSelections: [Set<UUID>] = [[], [sample.thumb], [sample.video], [UUID(), sample.photo.id]]
        for invalid in invalidSelections {
            do {
                _ = try await review.restore(invalid, from: store, into: target, scratch: scratch)
                XCTFail("Selection was accepted")
            } catch VaultError.invalidBackup {}
        }
        let earlyReads = await store.reads
        XCTAssertTrue(earlyReads.isEmpty)
        do {
            _ = try await review.restore([sample.photo.id, sample.other], from: store, into: target, scratch: scratch)
            XCTFail("Corrupted thumbnail was accepted")
        } catch {}
        let unchanged = try await target.unlock(password: current)
        XCTAssertEqual(unchanged.map(\.name), ["Existing"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    func testCancellationBeforeCommitLeavesDestinationUntouched() async throws {
        let sample = try source()
        let review = try CloudRecoveryReview(sample.plan.snapshot, password: password)
        let target = try await destination()
        do {
            _ = try await Task {
                try await review.restore([sample.other], from: RecoveryOnlyStore(sample.plan), into: target, scratch: self.scratch) {
                    if $0.completed == $0.total { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }.value
            XCTFail("Canceled restore committed")
        } catch is CancellationError {}
        let reopened = try await target.unlock(password: current)
        XCTAssertEqual(reopened.map(\.name), ["Existing"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: scratch.path).isEmpty)
    }

    func testLegacyUnwrappedKeyAndResourceCanBeRecovered() async throws {
        let header = VaultHeader(id: UUID(), salt: VaultCrypto.random(32), rounds: VaultCrypto.rounds)
        let key = try VaultCrypto.derive(password: password, salt: header.salt, rounds: header.rounds)
        let context = "Calc84/v1/" + header.id.uuidString + "/"
        let item = VaultItem(id: UUID(), name: "Old", contentType: "public.data", byteCount: 1, added: Date())
        let index = try VaultCrypto.seal(JSONEncoder().encode(VaultManifest(version: 1, items: [item])),
                                         key: key, context: context + "manifest")
        let body = try VaultCrypto.seal(Data([7]), key: key, context: context + item.id.uuidString)
        let source = root.appendingPathComponent("old.enc")
        try body.write(to: source)
        let record = CloudRecord(id: item.id, bytes: body.count, sha256: try CloudBackup.hash(source))
        let snapshot = CloudSnapshot(id: UUID(), vaultID: header.id, created: Date(), header: try JSONEncoder().encode(header),
                                     index: index, records: [record])
        let plan = CloudPlan(snapshot: snapshot, sources: [item.id: source], itemIDs: [item.id], revision: Data())
        let review = try CloudRecoveryReview(snapshot, password: password)
        let target = try await destination()
        let result = try await review.restore([item.id], from: RecoveryOnlyStore(plan), into: target, scratch: scratch)
        let imported = try XCTUnwrap(result.items.first { $0.name == "Old" })
        let contents = try await target.contents(id: imported.id)
        XCTAssertEqual(contents, Data([7]))
    }
}
