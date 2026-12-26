import XCTest
@testable import CalcCore

final class StoragePlanningTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func sample(added: Date? = nil) -> VaultItem {
        VaultItem(id: UUID(), name: "Sample", contentType: "public.data", byteCount: 20, added: added ?? now)
    }

    func testCoveredDuplicateKeepsTheWholeGroupPrivateWithoutChangingCopyFlags() throws {
        var a = sample()
        a.previewHidden = true
        var b = sample()
        b.deletionProtected = true
        let c = sample(), d = sample()
        let items = [a, b, c, d]
        let report = LibraryStorageReport(encryptedBytes: 500, searchBytes: 0,
            resourceBytes: [a.id: 200, b.id: 200, c.id: 50, d.id: 50])
        let review = try DuplicateReview(groups: [.init(ids: [a.id, b.id]), .init(ids: [c.id, d.id])],
                                         items: items, report: report)
        XCTAssertEqual(review.groups.map(\.coversPreviews), [false, true])
        XCTAssertEqual(review.groups.map(\.overviewSavings), [50, nil])
        XCTAssertNil(review.overviewSavings)
        XCTAssertNil(review.overviewSavings(for: [a.id]))
        XCTAssertNil(review.overviewSavings(for: [b.id]))
        XCTAssertNil(review.overviewSavings(for: [b.id, c.id]))
        XCTAssertEqual(review.overviewSavings(for: [c.id]), 50)
        XCTAssertEqual(review.possibleSavings, 250)
        XCTAssertEqual(review.groups.last?.copies, [a, b])
        XCTAssertThrowsError(try review.itemsToMove([b.id], current: items))
        XCTAssertEqual(try review.itemsToMove([a.id, c.id], current: items), [c, a])
        a.previewHidden = nil
        XCTAssertThrowsError(try review.itemsToMove([c.id, a.id], current: [a, b, c, d]))
        let clear = try DuplicateReview(groups: [.init(ids: [a.id, b.id])], items: [a, b], report: report)
        XCTAssertEqual(clear.overviewSavings, 200)
        XCTAssertEqual(clear.overviewSavings(for: [a.id]), 200)
    }

    func testDuplicateSavingsExcludeAllProtectedCopies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = VaultRepository(root: root)
        try repo.create(password: "disposable duplicate fixture")
        let data = Data([1, 2, 3])
        let a = try repo.add(data: data, name: "First", contentType: "public.data")
        let b = try repo.add(data: data, name: "Second", contentType: "public.data")
        let c = try repo.add(data: data, name: "Third", contentType: "public.data")
        try repo.setDeletionProtection(ids: [a.id, b.id], enabled: true)
        let report = try repo.storageReport()
        let review = try DuplicateReview(groups: repo.duplicates(), items: repo.items, report: report)
        XCTAssertEqual(review.possibleSavings, report.bytes(for: c))
        XCTAssertThrowsError(try review.itemsToMove([a.id], current: repo.items))
        XCTAssertEqual(try review.itemsToMove([c.id], current: repo.items), [c])
    }

    func testScanAuthenticatesEveryChunkPreservesOriginalAndSkipsTrash() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("original")
        let repo = VaultRepository(root: root.appendingPathComponent("vault"))
        try repo.create(password: "disposable storage fixture")
        var bytes = Data(repeating: 7, count: VaultLimits.chunkBytes + 1)
        try bytes.write(to: file)
        let first = try repo.add(file: file, name: "First", contentType: "public.data")
        let second = try repo.add(file: file, name: "Second", contentType: "public.data")
        let trash = try repo.add(file: file, name: "Trash", contentType: "public.data")
        try repo.update(id: trash.id, deleted: true)
        bytes[VaultLimits.chunkBytes] = 8
        try bytes.write(to: file)
        _ = try repo.add(file: file, name: "Changed final byte", contentType: "public.data")
        try repo.setCloudPolicy(.init(mode: .automatic, blocked: [first.id]), provider: .mega)
        let originalItems = repo.items
        let report = try repo.storageReport()
        let review = try DuplicateReview(groups: repo.duplicates(), items: originalItems, report: report)
        XCTAssertEqual(review.groups.count, 1)
        let group = try XCTUnwrap(review.groups.first)
        XCTAssertEqual(Set(group.copies.map(\.id)), [first.id, second.id])
        XCTAssertEqual(review.possibleSavings, report.bytes(for: second))
        XCTAssertEqual(repo.items, originalItems)
        let chosen = try review.itemsToMove([second.id], current: repo.items)
        try repo.updateMany(ids: Set(chosen.map(\.id)), deleted: true)
        XCTAssertTrue(try repo.duplicates().isEmpty)
        XCTAssertTrue(try repo.cloudPreferences().mega.blocked.contains(first.id))
        XCTAssertEqual(try repo.contents(of: first.id), try repo.contents(of: second.id))
        XCTAssertThrowsError(try review.itemsToMove([first.id], current: repo.items))
        repo.lock()
        XCTAssertThrowsError(try repo.duplicates())
    }

    func testSavingsAccountForMotionAndDifferentPreviewSizesAndRequireAKeeper() throws {
        var a = sample(), b = sample()
        let motionA = UUID(), motionB = UUID(), thumbA = UUID(), thumbB = UUID()
        a.companionID = motionA; b.companionID = motionB
        a.thumbnailID = thumbA; b.thumbnailID = thumbB
        let groups = [DuplicateGroup(ids: [a.id, b.id])]
        let report = LibraryStorageReport(encryptedBytes: 550, searchBytes: 0, resourceBytes: [
            a.id: 100, b.id: 100, motionA: 150, motionB: 150, thumbA: 5, thumbB: 15
        ])
        let review = try DuplicateReview(groups: groups, items: [a, b], report: report)
        XCTAssertEqual(review.possibleSavings, 265)
        XCTAssertEqual(review.savings(for: [a.id]), 255)
        XCTAssertThrowsError(try review.itemsToMove([a.id, b.id], current: [a, b]))
        XCTAssertThrowsError(try review.itemsToMove([UUID()], current: [a, b]))
        b.thumbnailID = thumbA
        XCTAssertThrowsError(try DuplicateReview(groups: groups, items: [a, b], report: report))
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

    func testPlanningAtResourceLimitKeepsEveryLastCopyAndCountsLargePayloads() throws {
        // Metadata stress test. No giant allocation or repeated encryption.
        let count = VaultLimits.itemCount
        let items = (0..<count).map { _ in sample() }
        let pairs = stride(from: 0, to: count - 1, by: 2).map { index in
            DuplicateGroup(ids: [items[index].id, items[index + 1].id])
        }
        let selected = Set(pairs.map(\.id))
        let itemSize: Int64 = 128 * 1024 * 1024
        let sizes = Dictionary(uniqueKeysWithValues: items.map { ($0.id, itemSize) })
        let total = Int64(count) * itemSize
        let report = LibraryStorageReport(encryptedBytes: total, searchBytes: 0, resourceBytes: sizes)
        let review = try DuplicateReview(groups: pairs, items: items, report: report)
        XCTAssertEqual(review.possibleSavings, Int64(pairs.count) * itemSize)
        XCTAssertEqual(try review.itemsToMove(selected, current: items).count, pairs.count)
        let forecast = CloudStorageForecast(items: items, report: report, policy: .init(mode: .automatic),
                                            receipt: nil, libraryID: UUID(), now: now)
        XCTAssertEqual(forecast.eligibleCount, count)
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
