import XCTest
@testable import CalcCore

final class BackupReview37Tests: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }
    private func path(_ name: String) -> URL { folder.appendingPathComponent(name) }
    private func library(_ name: String, _ key: String = VaultCode.generateRecovery()) throws -> VaultRepository {
        let db = VaultRepository(root: path(name))
        try db.create(password: key)
        return db
    }
    private func source(_ db: VaultRepository) throws -> ReviewSource {
        try ReviewSource(id: UUID(), root: db.root, credential: db.credential())
    }
    private func restore(_ url: URL, _ key: String) throws -> VaultRepository {
        let copy = VaultRepository(root: path(UUID().uuidString))
        try copy.restore(from: url, password: key)
        return copy
    }
    @discardableResult
    private func add(_ number: Int, to db: VaultRepository) throws -> VaultItem {
        try db.add(data: Data(repeating: UInt8(number), count: 1024), name: "\(number).jpg", contentType: "public.jpeg",
                   details: .init(captured: Date(timeIntervalSince1970: Double(number) * 86400)))
    }

    func testKeyReplacementAuthenticatesNewAndOldArchivesAndPreservesEveryResource() throws {
        let old = VaultCode.generateRecovery(), new = VaultCode.generateRecovery()
        let db = try library("library", old)
        let credential = try db.credential()
        let photo = try add(1, to: db)
        try db.update(id: photo.id, favorite: true, album: "Trips")
        let video = try db.add(data: Data(repeating: 7, count: 2097200), name: "clip.mov", contentType: "com.apple.quicktime-movie")
        try db.update(id: video.id, deleted: true)
        try db.setCloudPolicy(.init(blocked: [photo.id]), provider: .koofr)
        let items = db.items
        let first = path("old.calc84backup"), temp = path("temp"), saved = path("new.calc84backup")
        try db.exportBackup(to: first)
        let original = try Data(contentsOf: first)
        let change = try db.prepareReplacement(recovery: new, archive: temp)
        try FileManager.default.copyItem(at: temp, to: saved)
        try db.finishReplacement(change, saved: saved)
        XCTAssertThrowsError(try db.finishReplacement(change, saved: saved))
        db.lock()
        XCTAssertThrowsError(try db.unlock(password: old))
        try db.unlock(password: new)
        XCTAssertEqual(db.items, items)
        try db.unlock(credential: credential)
        XCTAssertEqual(try Data(contentsOf: first), original)
        XCTAssertThrowsError(try restore(first, new))
        XCTAssertThrowsError(try restore(saved, old))
        for copy in [try restore(first, old), try restore(saved, new)] {
            XCTAssertEqual(copy.items, items)
            XCTAssertEqual(try copy.cloudPreferences(), try db.cloudPreferences())
            for item in items { XCTAssertEqual(try copy.contents(of: item.id), try db.contents(of: item.id)) }
        }
    }

    func testInterruptedMissingDamagedStaleAndLockedReplacementKeepOriginalKey() throws {
        let old = VaultCode.generateRecovery(), new = VaultCode.generateRecovery()
        let db = try library("live", old)
        let item = try add(1, to: db)
        let target = db.root.appendingPathComponent("header.json")
        let header = try Data(contentsOf: target)
        let temp = path("temporary"), copy = path("saved")
        let proposal = try db.prepareReplacement(recovery: new, archive: temp)
        XCTAssertEqual(try Data(contentsOf: target), header)
        XCTAssertThrowsError(try db.finishReplacement(proposal, saved: copy))
        try Data("damaged".utf8).write(to: copy)
        XCTAssertThrowsError(try db.finishReplacement(proposal, saved: copy))
        db.lock()
        XCTAssertThrowsError(try db.finishReplacement(proposal, saved: temp))
        try db.unlock(password: old)
        try add(2, to: db)
        XCTAssertThrowsError(try db.finishReplacement(proposal, saved: temp))
        XCTAssertEqual(try Data(contentsOf: target), header)
        try db.unlock(password: old)
        XCTAssertEqual(db.items.count, 2)
        XCTAssertEqual(try db.contents(of: item.id), Data(repeating: 1, count: 1024))
    }

    func testThreeFilesTwentyEntriesWithFourCrossBackupAndTwoLocalMatches() throws {
        let db = try library("live")
        try add(1, to: db); try add(2, to: db)
        let sets = [Array(1...8), Array(7...12), Array(11...16)]
        var sources = [ReviewSource]()
        for (i, numbers) in sets.enumerated() {
            let key = VaultCode.generateRecovery()
            let input = try library("source\(i)", key)
            for n in numbers { try add(n, to: input) }
            let archive = path("\(i).calc84backup")
            try input.exportBackup(to: archive)
            sources.append(try source(restore(archive, key)))
        }
        let plan = try db.review(sources)
        XCTAssertEqual(plan.incoming.count, 20)
        XCTAssertEqual(plan.suggested.count, 14)
        XCTAssertEqual(plan.matches.filter(\.hasLocal).count, 2)
        XCTAssertEqual(plan.matches.first?.copies.first?.item.name, "16.jpg")
        var manual = plan.suggested
        let extra = try XCTUnwrap(plan.matches.first { !$0.hasLocal && $0.copies.count == 2 }?.copies.last)
        manual.insert(extra.id)
        XCTAssertEqual(manual.count, 15)
        XCTAssertEqual(plan.limitingDuplicates(manual), plan.suggested)
        XCTAssertThrowsError(try db.applyReview(plan, selected: manual, skipDuplicates: true))
        let added = try db.applyReview(plan, selected: manual, skipDuplicates: false)
        XCTAssertEqual(added.added, 15)
        XCTAssertEqual(db.items.count, 17)
        XCTAssertThrowsError(try db.applyReview(plan, selected: manual, skipDuplicates: false))
        let after = try db.review(sources)
        XCTAssertTrue(after.suggested.isEmpty)
    }

    func testDefaultMergeAndManualCopyKeepExclusionsEvenFromUnselectedSource() throws {
        let a = try library("a"), b = try library("b")
        let first = try add(4, to: a), other = try add(4, to: b)
        try a.update(id: first.id, album: "Sea")
        try b.update(id: other.id, album: "Sky")
        try b.setCloudPolicy(.init(blocked: [other.id]), provider: .mega)
        for skip in [true, false] {
            let db = try library(String(skip))
            let plan = try db.review([source(a), source(b)])
            let result = try db.applyReview(plan, selected: plan.suggested, skipDuplicates: skip)
            XCTAssertEqual(result.added, 1)
            let merged = try XCTUnwrap(db.items.first)
            XCTAssertEqual(Set(merged.albumNames), skip ? ["Sea", "Sky"] : ["Sea"])
            XCTAssertEqual(try db.cloudPreferences().mega.blocked, [merged.id])
            XCTAssertTrue(try db.cloudPreferences().mega.selected.isEmpty)
        }
    }

    func testFailureInSecondBackupCannotPublishPartialFirstBackup() throws {
        let db = try library("live"), a = try library("one"), b = try library("two")
        let kept = try add(3, to: db)
        try add(1, to: a)
        let bad = try add(2, to: b)
        let plan = try db.review([source(a), source(b)])
        let credential = try db.credential()
        try Data([1]).write(to: b.root.appendingPathComponent(bad.id.uuidString + ".enc"))
        XCTAssertThrowsError(try db.applyReview(plan, selected: plan.suggested, skipDuplicates: true))
        try db.unlock(credential: credential)
        XCTAssertEqual(db.items, [kept])
        XCTAssertEqual(try db.contents(of: kept.id), Data(repeating: 3, count: 1024))
    }
}
