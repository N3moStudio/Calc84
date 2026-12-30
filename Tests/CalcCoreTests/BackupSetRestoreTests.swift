import XCTest
@testable import CalcCore

final class BackupSetRestoreTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func path(_ name: String) -> URL { root.appendingPathComponent(name) }
    private func repo(_ name: String) -> VaultRepository { VaultRepository(root: path(name)) }
    private func library(_ name: String, key: String = VaultCode.generateRecovery()) throws -> VaultRepository {
        let value = repo(name)
        try value.create(password: key)
        return value
    }

    private func place(_ album: String, in folder: String, at repo: VaultRepository) throws {
        try repo.changeFolder(.create(folder))
        let id = try XCTUnwrap(repo.albumDirectory().folders.first { $0.name == folder }?.id)
        try repo.changeFolder(.move([album], to: id))
    }

    private func entries() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
    }

    func testSetupKeepsSeparateLivePhotoCopiesAndMatchesSnapshotsInEitherOrder() throws {
        let key = VaultCode.generateRecovery(), password = "File " + UUID().uuidString
        let origin = try library("phone", key: key)
        let image = Data([1, 2]), video = Data(repeating: 4, count: 8_192), thumb = Data([3, 7])
        let when = Date(timeIntervalSince1970: 1_586_301_409)
        try image.write(to: path("photo.jpg"))
        try video.write(to: path("motion.mov"))
        try origin.addMedia(file: path("photo.jpg"), name: "photo.jpg", contentType: "public.jpeg",
                            details: .init(captured: when), companion: path("motion.mov"),
                            companionType: "com.apple.quicktime-movie", thumbnail: thumb)
        let original = try XCTUnwrap(origin.items.first(where: \.visible))
        let earlier = path("earlier.calc84backup")
        try origin.exportBackup(to: earlier)
        let copyID = try origin.duplicate(original)
        let copy = try XCTUnwrap(origin.items.first { $0.id == copyID })
        try origin.organize(ids: [original.id], albums: ["First"], tags: ["beach"], mode: .add)
        try origin.organize(ids: [copyID], albums: ["Second"], tags: ["Beach"], mode: .add)
        try origin.setPreviewHidden(ids: [original.id], enabled: true)
        try origin.setCloudLock(ids: [original.id], enabled: true)
        try origin.setDeletionProtection(ids: [copyID], enabled: true)
        try origin.setAlbumPreference(.init(pinned: true, coverID: copyID), name: "Second")
        let later = path("later.calc84backup")
        try origin.backupExport(password: password).write(to: later)
        let opened = try repo("stage").stageForSetup(from: .single(later), password: password)
        let old = SetupInput.file(.init(url: earlier, recovery: key))
        let new = SetupInput.staged(opened)
        let repeated = SetupInput.file(.init(url: later, recovery: password))
        for (index, inputs) in [[new], [old, new], [new, old], [new, repeated]].enumerated() {
            let fresh = repo("phone-\(index)"), recovery = VaultCode.generateRecovery()
            try fresh.initializeFromSources(inputs, recovery: recovery)
            fresh.lock()
            try fresh.unlock(password: recovery)
            let snaps = fresh.items.filter(\.visible)
            XCTAssertEqual(snaps.count, 2)
            XCTAssertEqual(fresh.items.count, 6)
            let first = try XCTUnwrap(snaps.first { $0.tags == ["beach"] })
            let second = try XCTUnwrap(snaps.first { $0.tags == ["Beach"] })
            XCTAssertEqual(first.albumNames, ["First"])
            XCTAssertEqual(second.albumNames, ["Second"])
            XCTAssertEqual(first.added, original.added)
            XCTAssertEqual(second.added, copy.added)
            XCTAssertTrue(first.isPreviewHidden && !first.isDeletionProtected)
            XCTAssertTrue(!second.isPreviewHidden && second.isDeletionProtected)
            for provider in CloudProvider.backupProviders {
                XCTAssertEqual(try fresh.cloudPreferences()[provider].blocked, [first.id])
            }
            XCTAssertEqual(try fresh.albumPreferences()["Second"], .init(pinned: true, coverID: second.id))
            for snap in snaps {
                XCTAssertEqual(snap.captured, when)
                XCTAssertEqual(try fresh.contents(of: snap.id), image)
                XCTAssertEqual(try fresh.contents(of: XCTUnwrap(snap.companionID)), video)
                XCTAssertEqual(try fresh.contents(of: XCTUnwrap(snap.thumbnailID)), thumb)
            }
        }
    }

    func testSetupMatchesEqualFilesOneForOneAcrossIndependentLibraries() throws {
        var files = [SetupBackupSource]()
        for n in [2, 3, 1] {
            let key = VaultCode.generateRecovery(), source = try library("source\(n)", key: key)
            for i in 0..<n {
                _ = try source.add(data: Data([1]), name: "\(i).jpg", contentType: "public.jpeg")
            }
            let backup = path("\(n).calc84backup")
            try source.exportBackup(to: backup)
            files.append(.init(url: backup, recovery: key))
        }
        for (n, order) in [files, Array(files.reversed())].enumerated() {
            let fresh = repo("fresh\(n)")
            try fresh.initializeFromBackups(order, recovery: VaultCode.generateRecovery())
            XCTAssertEqual(fresh.items.filter(\.visible).count, 3)
            XCTAssertEqual(Set(fresh.items.map(\.id)).count, 3)
            for snap in fresh.items { XCTAssertEqual(try fresh.contents(of: snap.id), Data([1])) }
        }
    }

    func testSetupPreservesFourCoverSlotsAndDeletedCopiesWhileImportStillOffersOne() throws {
        let key = VaultCode.generateRecovery(), source = try library("old", key: key)
        let photos = try (0..<6).map { i in
            try source.add(data: Data([i < 2 ? UInt8(i + 1) : 0]), name: "\(i).jpg", contentType: "public.jpeg")
        }
        for i in [4, 5] { try source.update(id: photos[i].id, deleted: true) }
        try source.organize(ids: Set(photos.prefix(4).map(\.id)), albums: ["Trip"], tags: [], mode: .add)
        let order = [2, 0, 3, 1]
        try source.setAlbumPreference(.init(collageIDs: order.map { photos[$0].id }), name: "Trip")
        let archive = path("cover.calc84backup")
        try source.exportBackup(to: archive)
        let fresh = repo("new")
        try fresh.initializeFromBackups([.init(url: archive, recovery: key)], recovery: VaultCode.generateRecovery())
        let active = fresh.items.filter { $0.deletedAt == nil }
        XCTAssertEqual(active.count, 4)
        XCTAssertEqual(Set(fresh.items.filter { $0.deletedAt != nil }.map(\.name)), ["4.jpg", "5.jpg"])
        let cover = try XCTUnwrap(fresh.albumPreferences()["Trip"])
        XCTAssertEqual(cover.coverItems(in: active, album: "Trip").map(\.name), order.map { photos[$0].name })
        let other = try library("other")
        let review = try other.review([.init(id: UUID(), root: fresh.root, credential: fresh.credential())])
        XCTAssertEqual(review.incoming.count, 4)
        XCTAssertEqual(review.suggested.count, 3)
        let result = try other.applyReview(review, selected: review.suggested, skipDuplicates: true)
        XCTAssertEqual(result.added, 3)
        XCTAssertEqual(result.skipped, 1)
    }

    func testMixedSplitAndSingleBackupsAuthenticateAndMergeInSetupAndReview() async throws {
        let recovery = VaultCode.generateRecovery(), password = "File " + UUID().uuidString
        let first = try library("first", key: recovery), second = try library("second")
        let movie = Data(repeating: 4, count: VaultLimits.chunkBytes + 73)
        let capture = Date(timeIntervalSince1970: 1_530_000_000)
        let still = try first.add(data: Data([1]), name: "live.jpg", contentType: "public.jpeg",
                                  details: .init(captured: capture))
        let motion = try first.add(data: movie, name: "live.mov", contentType: "public.movie")
        let thumb = try first.add(data: Data([2]), name: "thumb.jpg", contentType: "public.jpeg")
        try first.associate(primary: still.id, companion: motion.id, thumbnail: thumb.id)
        let a = try first.add(data: Data([7]), name: "garden.jpg", contentType: "public.jpeg")
        try first.organize(ids: [a.id], albums: ["Garden"], tags: ["beach"], mode: .add)
        try first.setAlbumPreference(.init(pinned: true, coverID: a.id), name: "Garden")
        try place("Garden", in: "Personal", at: first)
        try first.setPreviewHidden(ids: [a.id], enabled: true)
        try first.setCloudPolicy(.init(blocked: [a.id]), provider: .mega)

        let b = try second.add(data: Data([7]), name: "coast.jpg", contentType: "public.jpeg")
        try second.organize(ids: [b.id], albums: ["Coast"], tags: ["Beach"], mode: .add)
        try second.setDeletionProtection(ids: [b.id], enabled: true)
        try second.setCloudPolicy(.init(blocked: [b.id]), provider: .koofr)
        try second.update(id: b.id, favorite: true)
        try place("Coast", in: "Trip", at: second)
        try second.setAlbumPreference(.init(pinned: true), name: "Later", createOnly: true)
        try place("Later", in: "Empty albums", at: second)
        let deleted = try second.add(data: Data([8]), name: "old.jpg", contentType: "public.jpeg")
        try second.update(id: deleted.id, deleted: true)

        let fileA = path("key.calc84backup"), fileB = path("password.calc84backup")
        try first.exportBackup(to: fileA)
        try second.backupExport(password: password).write(to: fileB)
        // Split the footer magic across the last two parts of A. The much
        // smaller non-aligned parts in B split both encrypted catalogs.
        let size = try BackupArchiveSource.single(fileA).size()
        let aParts = try BackupPartSet.split(fileA, into: root, partBytes: (size - 5) / 3)
        let bParts = try BackupPartSet.split(fileB, into: root, partBytes: 509)
        XCTAssertEqual(aParts.urls.count, 4)
        let singleKey = VaultCode.generateRecovery(), single = try library("single", key: singleKey)
        _ = try single.add(data: Data([5]), name: "standalone.jpg", contentType: "public.jpeg")
        let fileC = path("standalone.calc84backup")
        try single.exportBackup(to: fileC)
        var picked = [try XCTUnwrap(aParts.urls.last), try XCTUnwrap(bParts.urls.last), fileC]
        picked.append(contentsOf: aParts.urls.dropLast().reversed())
        picked.append(contentsOf: bParts.urls.dropLast().reversed())
        let grouped = try BackupPartSet.group(picked)
        guard grouped.count == 3, case .parts(let setA) = grouped[0],
              case .parts(let setB) = grouped[1], case .single(let url) = grouped[2] else {
            return XCTFail("Expected two logical sets and one standalone backup")
        }
        let verifier = VaultEngine(root: path("verification"))
        let before = try entries()
        let verifiedA = try await verifier.verifyBackupDetails(from: .parts(setA), password: recovery)
        let verifiedB = try await verifier.verifyBackupDetails(from: .parts(setB), password: password)
        XCTAssertEqual(verifiedA.itemCount, 2)
        XCTAssertEqual(verifiedB.itemCount, 2)
        XCTAssertFalse(verifiedA.metadataRecovered || verifiedB.metadataRecovered)
        XCTAssertEqual(try entries(), before)

        let stagedA = repo("stageA"), stagedB = repo("stageB"), stagedC = repo("stageC")
        try stagedA.restore(from: .parts(setA), password: recovery)
        try stagedB.restore(from: .parts(setB), password: password)
        try stagedC.restore(from: url, password: singleKey)
        XCTAssertEqual(stagedA.restoredBackupCreatedAt, try XCTUnwrap(verifiedA.backupCreatedAt))
        XCTAssertEqual(stagedB.restoredBackupCreatedAt, try XCTUnwrap(verifiedB.backupCreatedAt))
        XCTAssertNotNil(stagedC.restoredBackupCreatedAt)
        XCTAssertEqual(stagedA.items, first.items)
        XCTAssertEqual(stagedB.items, second.items)
        let sources = try [stagedA, stagedB, stagedC].map {
            try ReviewSource(id: UUID(), root: $0.root, credential: $0.credential())
        }
        let local = try library("local")
        let review = try local.review(sources)
        XCTAssertEqual(review.incoming.count, 4)
        let result = try local.applyReview(review, selected: review.suggested, skipDuplicates: true)
        XCTAssertEqual(result.added, 3)
        XCTAssertEqual(result.skipped, 1)
        let localKey = try local.credential()
        local.lock()
        try local.unlock(credential: localKey)

        let fresh = repo("fresh"), newKey = VaultCode.generateRecovery()
        try fresh.initializeFromBackups([.init(archive: .parts(setA), recovery: recovery),
                                         .init(archive: .parts(setB), recovery: password),
                                         .init(url: url, recovery: singleKey)], recovery: newKey)
        fresh.lock()
        try fresh.unlock(password: newKey)
        XCTAssertNotEqual(try fresh.identifier(), try first.identifier())
        XCTAssertNotEqual(try fresh.identifier(), try second.identifier())
        for target in [local, fresh] {
            let setup = target === fresh
            let originals = target.items.filter(\.visible)
            XCTAssertEqual(originals.filter { $0.deletedAt == nil }.count, 3)
            XCTAssertEqual(originals.filter { $0.deletedAt != nil }.count, setup ? 1 : 0)
            let pair = try XCTUnwrap(originals.first { $0.companionID != nil })
            XCTAssertEqual(pair.added, still.added)
            XCTAssertEqual(pair.captured, capture)
            XCTAssertEqual(try target.contents(of: pair.id), Data([1]))
            XCTAssertEqual(try target.contents(of: XCTUnwrap(pair.companionID)), movie)
            XCTAssertEqual(try target.contents(of: XCTUnwrap(pair.thumbnailID)), Data([2]))
            let shared = try XCTUnwrap(originals.first { $0.albumNames.contains("Garden") })
            XCTAssertEqual(try target.contents(of: shared.id), Data([7]))
            XCTAssertEqual(shared.albumNames, ["Garden", "Coast"])
            XCTAssertEqual(shared.tags, ["beach", "Beach"])
            XCTAssertTrue(shared.isPreviewHidden && shared.isDeletionProtected && shared.favorite == true)
            for provider in CloudProvider.backupProviders {
                XCTAssertEqual(try target.cloudPreferences()[provider].blocked, [shared.id])
            }
            let preferences = try target.albumPreferences()
            XCTAssertEqual(preferences["Garden"], .init(pinned: true, coverID: shared.id))
            XCTAssertEqual(preferences["Later"], setup ? AlbumPreference(pinned: true) : nil)
            let folders = try target.albumDirectory()
            XCTAssertEqual(folders.folders.count, setup ? 3 : 2)
            for (album, folder) in [("Garden", "Personal"), ("Coast", "Trip"), ("Later", "Empty albums")] {
                let name = folders.folders.first { $0.id == folders.folderID(for: album) }?.name
                XCTAssertEqual(name, album == "Later" && !setup ? nil : folder)
            }
        }
    }

    func testDamagedSecondSetCannotPublishSetupOrPassArchiveAuthentication() async throws {
        let key = VaultCode.generateRecovery(), password = "File " + UUID().uuidString
        let first = try library("first", key: key), second = try library("second")
        _ = try first.add(data: Data([1]), name: "one.jpg", contentType: "public.jpeg")
        _ = try second.add(data: Data(repeating: 2, count: 8192), name: "two.jpg", contentType: "public.jpeg")
        let file = path("one.calc84backup"), archive = path("two.calc84backup")
        try first.exportBackup(to: file)
        try second.backupExport(password: password).write(to: archive)
        let original = try Data(contentsOf: archive)
        let firstBytes = try Data(contentsOf: file)
        let body = 16 + original[8..<16].reduce(0) { ($0 << 8) | Int($1) }
        let width = 997
        let set = try BackupPartSet.split(archive, into: root, partBytes: Int64(width))
        let index = body / width
        let part = set.urls[index]
        let originalPart = try Data(contentsOf: part)
        var changed = originalPart
        changed[BackupPartSet.headerBytes + body % width] ^= 1
        try changed.write(to: part)
        XCTAssertThrowsError(try set.verify()) {
            XCTAssertEqual($0 as? BackupPartError, .damaged(id: set.id, part: index + 1, expected: set.urls.count))
        }
        let target = repo("destination"), newKey = VaultCode.generateRecovery()
        let inputs = [SetupBackupSource(url: file, recovery: key), .init(archive: .parts(set), recovery: password)]
        let before = try entries()
        XCTAssertThrowsError(try target.initializeFromBackups(inputs, recovery: newKey))
        XCTAssertFalse(target.exists || target.isUnlocked)
        XCTAssertEqual(try entries(), before)
        XCTAssertEqual(try Data(contentsOf: file), firstBytes)
        XCTAssertEqual(try Data(contentsOf: archive), original)
        try originalPart.write(to: part)
        try target.initializeFromBackups(inputs, recovery: newKey)
        XCTAssertEqual(target.items.count, 2)
        XCTAssertEqual(try entries(), before.union(["destination"]))

        // A transfer can be intact even when its source archive was damaged.
        // Verify that passing the part checks never replaces archive authentication.
        var damaged = original
        damaged[body] ^= 1
        let corruptFile = path("damaged.calc84backup")
        try damaged.write(to: corruptFile)
        let intactTransport = try BackupPartSet.split(corruptFile, into: root, partBytes: Int64(width))
        try intactTransport.verify()
        let check = VaultEngine(root: path("verification"))
        let restore = repo("restore")
        let existing = try entries()
        do {
            _ = try await check.verifyBackupDetails(from: .parts(intactTransport), password: password)
            XCTFail("Damaged encrypted resource passed verification")
        } catch is VaultError {}
        XCTAssertThrowsError(try restore.restore(from: .parts(intactTransport), password: password))
        XCTAssertFalse(restore.exists || restore.isUnlocked)
        XCTAssertEqual(try entries(), existing)
    }
}
