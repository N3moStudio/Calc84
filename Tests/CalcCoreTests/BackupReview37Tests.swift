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

    func testHidingAgainAfterClearingThreeProtectionsOnlyCoversPreviews() throws {
        let db = try library("protect-again")
        let first = try add(1, to: db), second = try add(2, to: db)
        let ids: Set<UUID> = [first.id, second.id]
        let credential = try db.credential()
        _ = try db.setCloudLock(ids: ids, enabled: true)
        try db.setDeletionProtection(ids: ids, enabled: true)
        try db.setPreviewHidden(ids: ids, enabled: true)
        XCTAssertTrue(db.items.allSatisfy { $0.isPreviewHidden && $0.isDeletionProtected })
        try db.setPreviewHidden(ids: ids, enabled: false)
        try db.setDeletionProtection(ids: ids, enabled: false)
        _ = try db.setCloudLock(ids: ids, enabled: false)
        XCTAssertTrue(db.items.allSatisfy { !$0.isPreviewHidden && !$0.isDeletionProtected })
        try db.setPreviewHidden(ids: ids, enabled: true)
        db.lock()
        try db.unlock(credential: credential)
        XCTAssertEqual(Set(db.items.map(\.id)), ids)
        XCTAssertTrue(db.items.allSatisfy { $0.isPreviewHidden && !$0.isDeletionProtected })
        let policy = try db.cloudPreferences()
        for provider in CloudProvider.backupProviders {
            XCTAssertTrue(policy[provider].blocked.isDisjoint(with: ids))
        }
    }

    func testCloudLockCommitsBothExclusionsOrNeither() throws {
        let db = try library("cloud-lock")
        let a = try add(1, to: db), b = try add(2, to: db), c = try add(3, to: db)
        let ids: Set<UUID> = [a.id, b.id]
        try db.setCloudPolicy(.init(mode: .automatic, blocked: [a.id, c.id]), provider: .mega)
        try db.setCloudPolicy(.init(selected: ids), provider: .koofr)
        let initial = try db.cloudPreferences()
        XCTAssertThrowsError(try db.setCloudLock(ids: [a.id], enabled: false))
        XCTAssertThrowsError(try db.setCloudLock(ids: [a.id, UUID()], enabled: true))
        XCTAssertThrowsError(try db.setCloudLock(ids: [], enabled: true))
        XCTAssertEqual(try db.cloudPreferences(), initial)
        let locked = try db.setCloudLock(ids: ids, enabled: true)
        XCTAssertEqual(locked.mega.mode, .automatic)
        XCTAssertEqual(locked.koofr.selected, ids)
        XCTAssertEqual(locked.koofr.mode, .manual)
        for provider in CloudProvider.backupProviders {
            XCTAssertTrue(locked[provider].itemIDs(in: db.items).isEmpty)
        }
        let credential = try db.credential()
        db.lock()
        XCTAssertThrowsError(try db.setCloudLock(ids: ids, enabled: false))
        try db.unlock(credential: credential)
        XCTAssertEqual(try db.cloudPreferences(), locked)
        try db.setDeletionProtection(ids: [a.id], enabled: true)
        try db.setPreviewHidden(ids: [b.id], enabled: true)
        let cleared = try db.setCloudLock(ids: ids, enabled: false)
        XCTAssertEqual(cleared.mega.blocked, [c.id])
        XCTAssertEqual(cleared.koofr.selected, ids)
        for provider in CloudProvider.backupProviders {
            XCTAssertEqual(cleared[provider].itemIDs(in: db.items), [b.id])
        }
        XCTAssertTrue(db.items.first { $0.id == a.id }?.isDeletionProtected == true)
        XCTAssertTrue(db.items.first { $0.id == b.id }?.isPreviewHidden == true)
        try db.updateMany(ids: [b.id], deleted: true)
        XCTAssertThrowsError(try db.setCloudLock(ids: ids, enabled: true))
        XCTAssertEqual(try db.cloudPreferences(), cleared)
    }

    func testPreviewHidingIsAtomicIndependentAndBackwardCompatible() throws {
        let db = try library("privacy")
        let a = try add(1, to: db), b = try add(2, to: db)
        let legacy = try JSONEncoder().encode(a)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("previewHidden"))
        XCTAssertFalse(try JSONDecoder().decode(VaultItem.self, from: legacy).isPreviewHidden)
        try db.setDeletionProtection(ids: [a.id], enabled: true)
        try db.update(id: b.id, favorite: true)
        try db.setCloudPolicy(.init(mode: .automatic, blocked: [a.id]), provider: .mega)
        let before = db.items, policy = try db.cloudPreferences()
        XCTAssertThrowsError(try db.setPreviewHidden(ids: [a.id, UUID()], enabled: true))
        XCTAssertEqual(db.items, before)
        let credential = try db.credential()
        try db.setPreviewHidden(ids: [a.id, b.id], enabled: true)
        db.lock()
        XCTAssertThrowsError(try db.setPreviewHidden(ids: [b.id], enabled: false))
        try db.unlock(credential: credential)
        XCTAssertTrue(db.items.allSatisfy(\.isPreviewHidden))
        XCTAssertEqual(try db.cloudPreferences(), policy)
        XCTAssertFalse(LibraryOrganization.matches(db.items[0], query: "private", recognizedText: "private"))
        try db.setPreviewHidden(ids: [a.id, b.id], enabled: false)
        XCTAssertEqual(db.items, before)
    }

    func testDeletionProtectionRejectsMixedMoveAndPurgeUntilExplicitlyRemoved() throws {
        let db = try library("guard")
        let safe = try add(1, to: db), other = try add(2, to: db)
        try db.setCloudPolicy(.init(mode: .automatic, blocked: [other.id]), provider: .mega)
        let original = try db.credential()
        let both: Set<UUID> = [safe.id, other.id]
        XCTAssertThrowsError(try db.setDeletionProtection(ids: [safe.id, UUID()], enabled: true))
        XCTAssertEqual(db.items, [other, safe])
        try db.setDeletionProtection(ids: [safe.id], enabled: true)
        db.lock()
        XCTAssertThrowsError(try db.setDeletionProtection(ids: both, enabled: false))
        try db.unlock(credential: original)
        let before = db.items
        let protectedPhoto = try XCTUnwrap(before.first { $0.id == safe.id })
        let removable = try XCTUnwrap(before.first { $0.id == other.id })
        XCTAssertTrue(protectedPhoto.isDeletionProtected)
        XCTAssertFalse(removable.isDeletionProtected)
        XCTAssertFalse(try db.cloudPreferences().mega.includes(protectedPhoto))
        XCTAssertFalse(try db.cloudPreferences().mega.includes(removable))
        XCTAssertThrowsError(try db.updateMany(ids: both, favorite: true, deleted: true))
        XCTAssertThrowsError(try db.removeMany(ids: both))
        XCTAssertThrowsError(try db.remove(id: safe.id))
        XCTAssertEqual(db.items, before)
        XCTAssertEqual(try db.contents(of: safe.id), Data(repeating: 1, count: 1024))
        XCTAssertEqual(try db.contents(of: other.id), Data(repeating: 2, count: 1024))
        try db.update(id: other.id, deleted: true)
        XCTAssertThrowsError(try db.setDeletionProtection(ids: [other.id], enabled: true))
        try db.setDeletionProtection(ids: [safe.id], enabled: false)
        XCTAssertFalse(db.items.contains(where: \.isDeletionProtected))
        try db.update(id: safe.id, deleted: true)
        try db.removeMany(ids: both)
        XCTAssertTrue(db.items.isEmpty)
    }

    func testPhotoLockExcludesTheWholeLivePhotoFromBothProvidersAndRestoresPolicies() throws {
        let db = try library("photoLock")
        let photo = try add(1, to: db), other = try add(2, to: db), thumbnail = try add(3, to: db)
        let video = try db.add(data: Data(repeating: 4, count: 1024), name: "clip.mov", contentType: "com.apple.quicktime-movie")
        try db.associate(primary: photo.id, companion: video.id, thumbnail: thumbnail.id)
        let both: Set<UUID> = [photo.id, other.id]
        for provider in CloudProvider.backupProviders {
            for mode in [CloudBackupPolicy.Mode.manual, .automatic] {
                let policy = CloudBackupPolicy(mode: mode, selected: both)
                try db.setCloudPolicy(policy, provider: provider)
                try db.setDeletionProtection(ids: [photo.id], enabled: true)
                XCTAssertEqual(try db.cloudPreferences()[provider], policy)
                let plan = try db.cloudPlan(provider: provider)
                XCTAssertEqual(plan.itemIDs, [other.id])
                XCTAssertEqual(Set(plan.sources.keys), [other.id])
                XCTAssertEqual(plan.snapshot.records.map(\.id), [other.id])
                XCTAssertEqual(try db.automaticCloudPlan(provider: provider, receipt: nil)?.itemIDs, [other.id])
                try db.setDeletionProtection(ids: [photo.id], enabled: false)
                XCTAssertEqual(try db.cloudPlan(provider: provider).itemIDs, both)
                try db.setCloudPolicy(.init(mode: mode, selected: [other.id], blocked: [photo.id]), provider: provider)
                try db.setDeletionProtection(ids: both, enabled: true)
                XCTAssertTrue(try db.cloudPlan(provider: provider).itemIDs.isEmpty)
                try db.setDeletionProtection(ids: both, enabled: false)
                XCTAssertEqual(try db.cloudPlan(provider: provider).itemIDs, [other.id])
            }
        }
    }

    func testProtectionSurvivesRestoreAndImportAndKeepsLivePhotoResourcesTogether() throws {
        let key = VaultCode.generateRecovery()
        let db = try library("protected", key)
        let photo = try add(3, to: db)
        let companion = try db.add(data: Data(repeating: 9, count: 1024), name: "motion.mov", contentType: "com.apple.quicktime-movie")
        let thumbnail = try add(4, to: db)
        try db.associate(primary: photo.id, companion: companion.id, thumbnail: thumbnail.id)
        try db.setDeletionProtection(ids: [photo.id], enabled: true)
        try db.setPreviewHidden(ids: [photo.id], enabled: true)
        for id in [photo.id, companion.id, thumbnail.id] {
            XCTAssertThrowsError(try db.update(id: id, deleted: true))
            XCTAssertThrowsError(try db.remove(id: id))
        }
        let url = path("protected.calc84backup")
        try db.exportBackup(to: url)
        let restored = try restore(url, key)
        XCTAssertTrue(try XCTUnwrap(restored.items.first(where: \.visible)).isDeletionProtected)
        let target = try library("target")
        let plan = try target.review([source(restored)])
        _ = try target.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
        let imported = try XCTUnwrap(target.items.first(where: \.visible))
        XCTAssertTrue(imported.isDeletionProtected)
        XCTAssertTrue(imported.isPreviewHidden)
        XCTAssertEqual(try target.contents(of: imported.id), try db.contents(of: photo.id))
        XCTAssertEqual(try target.contents(of: XCTUnwrap(imported.companionID)), try db.contents(of: companion.id))
        XCTAssertEqual(try target.contents(of: XCTUnwrap(imported.thumbnailID)), try db.contents(of: thumbnail.id))
        XCTAssertThrowsError(try target.remove(id: imported.id))
        XCTAssertEqual(target.items.count, 3)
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
        let priorRevision = try db.backupRevision()
        let change = try db.prepareReplacement(recovery: new, archive: temp)
        XCTAssertNotEqual(change.filesReceipt.revision, priorRevision)
        XCTAssertEqual(try db.backupRevision(), priorRevision)
        try FileManager.default.copyItem(at: temp, to: saved)
        try db.finishReplacement(change, saved: saved)
        XCTAssertEqual(try db.backupRevision(), change.filesReceipt.revision)
        XCTAssertThrowsError(try db.finishReplacement(change, saved: saved))
        db.lock()
        XCTAssertThrowsError(try db.unlock(password: old))
        try db.unlock(password: new)
        XCTAssertEqual(try db.backupRevision(), change.filesReceipt.revision)
        XCTAssertEqual(try db.filesBackupMembers(change.filesReceipt.encryptedMembers, revision: change.filesReceipt.revision),
                       Set(items.filter(\.visible).map(\.id)))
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

    func testSetupThenSuccessiveSnapshotsKeepOneOfEachFileAndTheNewKey() throws {
        let originalKey = VaultCode.generateRecovery(), newKey = VaultCode.generateRecovery()
        let sender = try library("sender", originalKey)
        let target = VaultRepository(root: path("destination"))
        var expected = [String: Data]()
        for (offset, name) in ["Orchard.txt", "Meadow.txt", "Harbor.txt"].enumerated() {
            let data = Data("Reading at \(name)".utf8)
            expected[name] = data
            _ = try sender.add(data: data, name: name, contentType: "public.plain-text")
            let archive = path("\(offset).calc84backup")
            try sender.exportBackup(to: archive)
            let before = try Data(contentsOf: archive)
            if offset == 0 {
                try target.initializeFromBackups([.init(url: archive, recovery: originalKey)], recovery: newKey)
            } else {
                let copy = try restore(archive, originalKey)
                let plan = try target.review([source(copy)])
                XCTAssertEqual(plan.suggested.count, 1)
                let result = try target.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
                XCTAssertEqual(result.added, 1)
            }
            target.lock()
            XCTAssertThrowsError(try target.unlock(password: originalKey))
            try target.unlock(password: newKey)
            XCTAssertEqual(target.items.count, expected.count)
            XCTAssertEqual(Set(target.items.map(\.name)), Set(expected.keys))
            for item in target.items { XCTAssertEqual(try target.contents(of: item.id), expected[item.name]) }
            XCTAssertTrue(try Data(contentsOf: archive) == before)
        }
    }

    func testDefaultMergeAndManualCopyKeepExclusionsEvenFromUnselectedSource() throws {
        let a = try library("a"), b = try library("b")
        let first = try add(4, to: a), other = try add(4, to: b)
        try a.update(id: first.id, album: "Sea")
        try b.update(id: other.id, album: "Sky")
        try b.setPreviewHidden(ids: [other.id], enabled: true)
        try b.setDeletionProtection(ids: [other.id], enabled: true)
        try b.setCloudPolicy(.init(blocked: [other.id]), provider: .mega)
        for skip in [true, false] {
            let db = try library(String(skip))
            let plan = try db.review([source(a), source(b)])
            let result = try db.applyReview(plan, selected: plan.suggested, skipDuplicates: skip)
            XCTAssertEqual(result.added, 1)
            let merged = try XCTUnwrap(db.items.first)
            XCTAssertTrue(merged.isPreviewHidden)
            XCTAssertTrue(merged.isDeletionProtected)
            XCTAssertEqual(Set(merged.albumNames), skip ? ["Sea", "Sky"] : ["Sea"])
            XCTAssertEqual(try db.cloudPreferences().mega.blocked, [merged.id])
            XCTAssertTrue(try db.cloudPreferences().mega.selected.isEmpty)
        }
    }

    func testRepeatedLocalCopiesShareReviewRestrictionsAndUseTheReviewedMergeTarget() throws {
        let input = try library("incoming")
        let match = try add(4, to: input)
        try input.update(id: match.id, album: "Incoming")
        try add(9, to: input)
        let incoming = try source(input)
        for skip in [true, false] {
            let db = try library(String(skip))
            let restricted = try add(4, to: db)
            let shown = try add(4, to: db)
            try db.setPreviewHidden(ids: [restricted.id], enabled: true)
            try db.setDeletionProtection(ids: [restricted.id], enabled: true)
            try db.setCloudPolicy(.init(mode: .automatic, blocked: [restricted.id]), provider: .mega)
            let koofr = CloudBackupPolicy(selected: [shown.id])
            try db.setCloudPolicy(koofr, provider: .koofr)

            let plan = try db.review([incoming])
            let group = try XCTUnwrap(plan.matches.first(where: \.hasLocal))
            XCTAssertEqual(group.copies.filter(\.local).map(\.item.id), [shown.id])
            XCTAssertTrue(group.copies.contains { $0.item.isPreviewHidden })
            let selected = skip ? plan.suggested : plan.incoming
            _ = try db.applyReview(plan, selected: selected, skipDuplicates: skip)
            let credential = try db.credential()
            db.lock()
            try db.unlock(credential: credential)
            let result = try XCTUnwrap(db.items.first { $0.albumNames.contains("Incoming") })
            if skip { XCTAssertEqual(result.id, shown.id) }
            else { XCTAssertFalse([restricted.id, shown.id].contains(result.id)) }
            XCTAssertTrue(result.isPreviewHidden)
            XCTAssertTrue(result.isDeletionProtected)
            XCTAssertTrue(try XCTUnwrap(db.items.first { $0.id == restricted.id }).isPreviewHidden)
            XCTAssertEqual(try db.cloudPreferences().koofr, koofr)
            XCTAssertEqual(try db.cloudPreferences().mega, .init(mode: .automatic, blocked: [restricted.id, result.id]))
            try db.setDeletionProtection(ids: [result.id], enabled: false)
            XCTAssertFalse(try db.cloudPlan(provider: .mega).itemIDs.contains(result.id))
        }
    }

    func testDirectImportPrefersActiveMatchWithoutDroppingDeletedCopyRestrictions() throws {
        let db = try library("live"), input = try library("backup")
        let active = try add(6, to: db), deleted = try add(6, to: db)
        try db.setPreviewHidden(ids: [deleted.id], enabled: true)
        try db.setCloudPolicy(.init(blocked: [deleted.id]), provider: .koofr)
        try db.update(id: deleted.id, deleted: true)
        let incoming = try add(6, to: input)
        let plan = try db.review([source(input)])
        let shown = try XCTUnwrap(plan.matches.first?.copies.first)
        XCTAssertEqual(shown.item.id, active.id)
        XCTAssertTrue(shown.item.isPreviewHidden)
        let result = try db.importBackup(input, selected: [incoming.id])
        XCTAssertEqual(result.skipped, 1)
        XCTAssertTrue(result.items.allSatisfy(\.isPreviewHidden))
        XCTAssertEqual(result.items.filter { $0.deletedAt == nil }.map(\.id), [active.id])
        XCTAssertEqual(try db.cloudPreferences().koofr.blocked, [active.id, deleted.id])
        XCTAssertEqual(try db.cloudPreferences().mega, .init())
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
