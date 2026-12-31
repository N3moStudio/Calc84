import XCTest
@testable import CalcCore

final class StoragePlanningTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func sample(added: Date? = nil) -> VaultItem {
        VaultItem(id: UUID(), name: "Sample", contentType: "public.data", byteCount: 20, added: added ?? now)
    }

    func testBackupReviewDistinguishesAChangedLastChunkAndPreservesProtection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = VaultRepository(root: root.appendingPathComponent("source"))
        let destination = VaultRepository(root: root.appendingPathComponent("destination"))
        try source.create(password: "disposable source fixture")
        try destination.create(password: "disposable destination fixture")
        let file = root.appendingPathComponent("original")
        var bytes = Data(repeating: 7, count: VaultLimits.chunkBytes + 1)
        try bytes.write(to: file)
        let first = try source.add(file: file, name: "First", contentType: "public.data")
        let second = try source.add(file: file, name: "Second", contentType: "public.data")
        try source.setPreviewHidden(ids: [first.id], enabled: true)
        try source.setDeletionProtection(ids: [second.id], enabled: true)
        try source.setCloudPolicy(.init(mode: .automatic, blocked: [first.id]), provider: .mega)
        bytes[VaultLimits.chunkBytes] = 8
        try bytes.write(to: file)
        let changed = try source.add(file: file, name: "Changed", contentType: "public.data")
        let originalItems = source.items
        let input = ReviewSource(id: UUID(), root: source.root, credential: try source.credential())
        let review = try destination.review([input])
        XCTAssertEqual(review.matches.count, 2)
        let match = try XCTUnwrap(review.matches.first { $0.copies.count == 2 })
        XCTAssertEqual(Set(match.copies.map(\.item.id)), [first.id, second.id])
        XCTAssertTrue(match.concealedInOverview)
        XCTAssertTrue(review.suggested.contains(.init(source: input.id, item: changed.id)))
        let result = try destination.applyReview(review, selected: review.suggested, skipDuplicates: true)
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(result.skipped, 1)
        let protected = try XCTUnwrap(result.items.first(where: \.isPreviewHidden))
        XCTAssertTrue(protected.isDeletionProtected)
        XCTAssertTrue(try destination.cloudPreferences().mega.blocked.contains(protected.id))
        XCTAssertEqual(source.items, originalItems)
    }

    func testForecastUsesImportTimeAndEligibleEncryptedBytesOnly() {
        var live = sample(), blocked = sample(), trash = sample(), pending = sample()
        let motion = UUID(), preview = UUID(), library = UUID()
        live.captured = .distantPast
        live.companionID = motion; live.thumbnailID = preview
        let previouslySaved = sample(added: now.addingTimeInterval(-31 * 86_400))
        blocked.captured = now; trash.deletedAt = now; pending.pendingImport = true
        let report = LibraryStorageReport(encryptedBytes: 2_000, searchBytes: 80, resourceBytes: [
            live.id: 100, motion: 150, preview: 50, previouslySaved.id: 200,
            trash.id: 300, pending.id: 300, blocked.id: 500
        ])
        var receipt = CloudReceipt()
        receipt.vaultID = library; receipt.itemIDs = [previouslySaved.id]
        receipt.snapshotID = UUID(); receipt.saved = now
        let items = [live, previouslySaved, blocked, trash, pending]
        func forecast(_ policy: CloudBackupPolicy, id: UUID) -> CloudStorageForecast {
            .init(items: items, report: report, policy: policy, receipt: receipt, libraryID: id, now: now)
        }
        let automatic = CloudBackupPolicy(mode: .automatic, blocked: [blocked.id])
        let estimate = forecast(automatic, id: library)
        XCTAssertEqual(estimate.eligibleCount, 2)
        XCTAssertEqual(estimate.pendingBytes, 300)
        XCTAssertEqual(estimate.recentBytes, 300)
        XCTAssertEqual(estimate.estimate(freeBytes: 900), .days(60))
        XCTAssertEqual(estimate.estimate(freeBytes: 300), .full)
        XCTAssertEqual(estimate.estimate(freeBytes: 120), .shortfall(180))
        XCTAssertEqual(forecast(automatic, id: UUID()).pendingBytes, 500)
        let manual = forecast(.init(selected: [previouslySaved.id, blocked.id], blocked: [blocked.id]), id: library)
        XCTAssertEqual(manual.eligibleCount, 1)
        XCTAssertEqual(manual.pendingBytes, 0)
        XCTAssertEqual(manual.estimate(freeBytes: 100), .noRecentActivity)
    }

    func testMissingResourcesPreventMisleadingForecast() {
        var item = sample()
        item.companionID = UUID()
        let report = LibraryStorageReport(encryptedBytes: 100, searchBytes: 0, resourceBytes: [item.id: 100])
        let forecast = CloudStorageForecast(items: [item], report: report, policy: .init(mode: .automatic),
                                            receipt: nil, libraryID: UUID())
        XCTAssertEqual(forecast.missingCount, 1)
        XCTAssertEqual(forecast.estimate(freeBytes: 10_000), .incomplete)
    }

    func testForecastCountsLargePayloadsAtResourceLimit() {
        // Metadata stress test. No giant allocation or repeated encryption.
        let count = VaultLimits.itemCount
        let items = (0..<count).map { _ in sample() }
        let itemSize: Int64 = 128 * 1024 * 1024
        let sizes = Dictionary(uniqueKeysWithValues: items.map { ($0.id, itemSize) })
        let total = Int64(count) * itemSize
        let report = LibraryStorageReport(encryptedBytes: total, searchBytes: 0, resourceBytes: sizes)
        let forecast = CloudStorageForecast(items: items, report: report, policy: .init(mode: .automatic),
                                            receipt: nil, libraryID: UUID(), now: now)
        XCTAssertEqual(forecast.eligibleCount, count)
        XCTAssertEqual(forecast.pendingBytes, total)
        XCTAssertEqual(forecast.recentBytes, total)
        XCTAssertEqual(forecast.estimate(freeBytes: total - 1), .shortfall(1))
        XCTAssertEqual(forecast.estimate(freeBytes: total * 2), .days(30))
    }

    func testQuotaInputIsLocaleAwareAndBounded() {
        let us = Locale(identifier: "en_US"), fr = Locale(identifier: "fr_FR")
        XCTAssertEqual(CloudStorageForecast.bytes(fromGB: "5.21", locale: us), 5_210_000_000)
        XCTAssertEqual(CloudStorageForecast.bytes(fromGB: "0,75", locale: fr), 750_000_000)
        XCTAssertEqual(CloudStorageForecast.bytes(fromGB: ".1", locale: us), 100_000_000)
        XCTAssertEqual(CloudStorageForecast.bytes(fromGB: "0", locale: us), 0)
        for value in ["", "-", "1e7", "4,500", "∞", "1.1.3", "1.0000000001", "999999999999999999999999"] {
            XCTAssertNil(CloudStorageForecast.bytes(fromGB: value, locale: us))
        }
    }
}
