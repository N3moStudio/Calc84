// Copy into Tests/CalcCoreTests for an isolated run with --filter LargeBackupRoundTrip.
// C84_LARGE_BYTES=25000000000 exercises production sizes. 32000000 is a dry run.
import Foundation
import XCTest
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
@testable import CalcCore

final class LargeBackupRoundTrip: XCTestCase {
    private let fm = FileManager.default
    private let fullSize = 25_000_000_000

    func testFilesRoundTrip() throws {
        guard let raw = ProcessInfo.processInfo.environment["C84_LARGE_BYTES"] else {
            throw XCTSkip("Set C84_LARGE_BYTES to opt in.")
        }
        let bytes = try XCTUnwrap(Int(raw))
        try check([fullSize, 32_000_000].contains(bytes), "unsupportedSize")
        let root = fm.temporaryDirectory.appendingPathComponent("Calc84-QA-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try run(in: root, bytes: bytes)
        } catch {
            try fm.removeItem(at: root)
            throw error
        }
        try fm.removeItem(at: root)
        print("CALC84_LARGE PASS originalBytes=\(bytes) parts=13 repeatSuggested=0 cleanup=true")
    }

    private func run(in root: URL, bytes: Int) throws {
        let reserve = 4 * 1024 * 1024 * 1024
        func space(_ stage: String, _ needed: Int) throws {
            try Task.checkCancellation()
            let attributes = try fm.attributesOfFileSystem(forPath: root.path)
            let free = try XCTUnwrap(attributes[.systemFreeSize] as? NSNumber).intValue
            print("CALC84_LARGE stage=\(stage) free=\(free) required=\(needed)")
            if stage == "initial", free < needed { throw XCTSkip("Insufficient free space for this fixture.") }
            try check(free >= needed, "insufficientSpace")
        }
        try space("initial", 2 * bytes + reserve)
        let prepared = root.appendingPathComponent("library.calc84backup")
        let folder = root.appendingPathComponent("parts")
        let password = VaultCode.generateRecovery()
        let filePassword = "Disposable file " + UUID().uuidString
        let source = VaultRepository(root: root.appendingPathComponent("source"))
        try source.create(password: password)
        let expected = try measured("seed") { try seed(source, bytes: bytes, in: root) }
        try space("export", bytes + reserve / 2)
        let exportStart = Date().timeIntervalSince1970.rounded(.down)
        let archiveDigest = try measured("export") {
            let snapshot = try source.backupExport(password: filePassword)
            let receipt = try snapshot.filesReceipt()
            try check(receipt.revision == source.backupRevision(), "wrongSourceRevision")
            let members = try source.filesBackupMembers(receipt.encryptedMembers, revision: receipt.revision)
            try check(members == Set(expected.items.filter(\.visible).map(\.id)), "invalidMembership")
            source.lock()
            let digest = try snapshot.writeWithDigest(to: prepared)
            try BackupCopy.verify(prepared, expected: digest)
            return digest
        }
        let exportEnd = Date().timeIntervalSince1970
        let archiveSize = try BackupArchiveSource.single(prepared).size()
        try check(archiveSize > Int64(bytes), "archiveSize")
        try measured("sourceReadback") {
            try source.unlock(password: password)
            try verify(source, expected)
            source.lock()
        }
        // Only the disposable, authenticated source can be released at this point.
        try fm.removeItem(at: source.root)
        try space("folder", Int(archiveSize) + reserve / 2)
        let file = try measured("connectedFolder") {
            let connected = root.appendingPathComponent("connected")
            try fm.createDirectory(at: connected, withIntermediateDirectories: false)
            let store = AutomaticFolderBackups(folder: connected,
                historyDirectory: root.appendingPathComponent("privateHistory"), library: UUID())
            let temporary = root.appendingPathComponent("provider-staging")
            var reads: [URL] = []
            let saved = try store.save(prepared, expected: archiveDigest) { url, operation, action in
                switch operation {
                case .write:
                    try action(temporary)
                    try fm.moveItem(at: temporary, to: url)
                case .read:
                    reads.append(url)
                    try action(url)
                case .delete: throw Failure(reason: "unexpectedDeletion")
                }
            }
            try check(reads == [saved.url] && saved.digest == archiveDigest && saved.removed == 0, "folderReadback")
            try check(try store.delay() > 0 && !fm.fileExists(atPath: temporary.path), "folderSchedule")
            return saved.url
        }
        try fm.removeItem(at: prepared)
        print("CALC84_LARGE coordinatedFolder=ok publishedReadback=ok publishedOnly=1")
        try space("split", Int(archiveSize) + reserve / 2)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let startChecking = expectation(description: "All 13 parts can be regrouped before readback")
        startChecking.assertForOverFulfill = true
        let progress: @Sendable (Int64, Int64) -> Void = { completed, total in
            guard completed == total / 2 else { return }
            defer { startChecking.fulfill() }
            do {
                let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                let selections = try BackupPartSet.group(urls.reversed())
                guard selections.count == 1, case .parts(let group) = selections.first,
                      group.urls.count == 13, group.byteCount == archiveSize else {
                    return XCTFail("The set was not complete at the start of readback")
                }
                print("CALC84_LARGE checkingStarted=ok completeHeaders=13")
            } catch { XCTFail("Could not open all parts as checking began") }
        }
        let saved = try measured("splitAndReadback") {
            if bytes == fullSize {
                return try BackupPartSet.split(file, into: folder, expectedDigest: archiveDigest, progress: progress)
            }
            return try BackupPartSet.split(file, into: folder, partBytes: 2_500_000,
                                           expectedDigest: archiveDigest, progress: progress)
        }
        wait(for: [startChecking], timeout: 1)
        let shuffled = Array(saved.urls.reversed())
        var incomplete = shuffled
        incomplete.remove(at: 6)
        do {
            _ = try BackupPartSet.group(incomplete)
            throw Failure(reason: "missingMiddlePartAccepted")
        } catch BackupPartError.missing(_, let parts, let total) {
            try check(parts == [7] && total == 13, "missingMiddlePartMisidentified")
        }
        let grouped = try BackupPartSet.group(shuffled)
        guard grouped.count == 1, case .parts(let set) = grouped[0],
              set.urls.count == 13, set.urls == saved.urls, set.byteCount == archiveSize else {
            throw Failure(reason: "invalidPartSet")
        }
        print("CALC84_LARGE archiveBytes=\(archiveSize) logicalBackups=1 parts=\(set.urls.count)")
        try fm.removeItem(at: file)
        try space("restore", Int(archiveSize) + reserve / 2)
        let restoredURL = root.appendingPathComponent("restored")
        try measured("wrongKey") {
            let wrongURL = root.appendingPathComponent("wrong")
            let wrong = VaultRepository(root: wrongURL)
            do {
                try wrong.restore(from: .parts(set), password: password)
                throw Failure(reason: "libraryKeyOpenedPasswordArchive")
            } catch VaultError.wrongPasswordOrDamaged { }
            try check(!fm.fileExists(atPath: wrongURL.path), "partialWrongKeyRestore")
            try check(set.urls.allSatisfy { fm.fileExists(atPath: $0.path) }, "lostParts")
        }
        let stage = try measured("restore") {
            let repository = VaultRepository(root: restoredURL)
            let staged = try repository.stageForSetup(from: .parts(set), password: filePassword)
            try check(!repository.restorationRecoveredMetadata, "degradedRestore")
            let created = try XCTUnwrap(staged.backupCreatedAt)
            try check((exportStart...exportEnd).contains(created.timeIntervalSince1970), "backupCreatedAt")
            try check(repository.restoredBackupCreatedAt == nil, "dateRetainedAfterLock")
            return staged
        }
        let input = try measured("reopenAndVerify") {
            let reopened = VaultRepository(root: restoredURL)
            try reopened.unlock(password: filePassword)
            defer { reopened.lock() }
            try verify(reopened, expected)
            return ReviewSource(id: UUID(), root: restoredURL, credential: try reopened.credential())
        }
        try fm.removeItem(at: folder)
        // Use the setup screen's authenticated staging path on a new phone as
        // well as the regular Import path into an existing library below.
        try space("setup", Int(archiveSize) + reserve / 2)
        let freshRoot = root.appendingPathComponent("fresh")
        let newKey = VaultCode.generateRecovery()
        try measured("firstSetup") {
            let fresh = VaultRepository(root: freshRoot)
            try fresh.initializeFromSources([.staged(stage)], recovery: newKey)
            fresh.lock()
        }
        try measured("verifySetup") {
            let fresh = VaultRepository(root: freshRoot)
            try fresh.unlock(password: newKey)
            defer { fresh.lock() }
            try check(try fresh.identifier() != input.credential.id, "reusedSourceID")
            try verify(fresh, expected, afterSetup: true)
        }
        print("CALC84_LARGE firstSetup=ok freshKey=ok reopened=ok metadata=ok hashes=ok")
        try fm.removeItem(at: freshRoot)
        try space("import", Int(archiveSize) + reserve / 2)
        let destination = VaultRepository(root: root.appendingPathComponent("destination"))
        defer { destination.lock() }
        let destinationPassword = VaultCode.generateRecovery()
        try destination.create(password: destinationPassword)
        let control = Data("Unrelated synthetic original".utf8)
        let prior = try destination.add(data: control, name: "Control", contentType: "public.data")
        let count = expected.items.count
        let plan = try measured("review") { try destination.review([input]) }
        try check(plan.suggested.count == count && plan.incoming == plan.suggested, "review")
        let result = try measured("import") {
            try destination.applyReview(plan, selected: plan.suggested, skipDuplicates: true)
        }
        try check(result.added == count && result.skipped == 0, "importCounts")
        destination.lock()
        try destination.unlock(password: destinationPassword)
        try measured("verifyImport") {
            try check(try destination.contents(of: prior.id) == control, "control")
            try verify(destination, expected, control: prior.id)
        }
        let repeatPlan = try measured("repeatReview") { try destination.review([input]) }
        try check(repeatPlan.incoming.count == count && repeatPlan.suggested.isEmpty &&
                  repeatPlan.matches.allSatisfy(\.hasLocal), "duplicates")
        print("CALC84_LARGE protected=password sourceReceipt=ok missingPart=rejected wrongKey=rejected")
        print("CALC84_LARGE imported=\(count) control=ok metadata=ok hashes=ok")
        print("CALC84_LARGE creationDate=verified originalImportDates=preserved captureDates=preserved")
        try measured("mixedRemoval") {
            try mixedRemoval(destination, password: destinationPassword, expected: expected)
            try check(try destination.contents(of: prior.id) == control, "unrelatedOriginal")
        }
        print("CALC84_LARGE selected=10 moved=7 restored=7 purged=7 protected=3 checked=ok")
    }

    private func mixedRemoval(_ vault: VaultRepository, password: String, expected: Expected) throws {
        let selected = try (0..<10).map { n in
            try XCTUnwrap(vault.items.first { $0.name == "Original-\(n).bin" })
        }
        // Two came in protected. Lock one more before the selection is made.
        try vault.setDeletionProtection(ids: [selected[9].id], enabled: true)
        let all = Set(selected.map(\.id))
        let protected = Set([selected[0].id, selected[2].id, selected[9].id])
        let moving = all.subtracting(protected)
        let before = vault.items
        let policies = try vault.cloudPreferences()
        let kept = before.filter { !moving.contains($0.id) }
        try check(Set(before.filter(\.isDeletionProtected).map(\.id)) == protected, "protectedBeforeMove")
        for provider in CloudProvider.backupProviders {
            try check(policies[provider].blocked.contains(selected[3].id), "independentCloudLock")
        }
        func reopen() throws {
            vault.lock()
            try vault.unlock(password: password)
        }
        func move() throws {
            try vault.updateMany(ids: moving, deleted: true)
            try reopen()
            try check(Set(vault.items.filter { $0.deletedAt != nil }.map(\.id)) == moving, "movedIDs")
            try check(vault.items.filter { !moving.contains($0.id) } == kept, "untouchedAfterMove")
        }
        do {
            try vault.updateMany(ids: all, deleted: true)
            throw Failure(reason: "protectedMove")
        } catch DeletionProtectionError.protectedItem {}
        try move()
        try vault.updateMany(ids: moving, deleted: false)
        try reopen()
        try check(vault.items == before && policies == (try vault.cloudPreferences()), "restoredItems")
        try move()
        do {
            try vault.removeMany(ids: all)
            throw Failure(reason: "protectedPurge")
        } catch DeletionProtectionError.protectedItem {}
        try vault.removeMany(ids: moving)
        try reopen()
        try check(vault.items == kept, "untouchedAfterPurge")
        let files = try fm.contentsOfDirectory(at: vault.root, includingPropertiesForKeys: nil)
        let stored = Set(files.filter { $0.pathExtension == "enc" }.compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) })
        try check(stored == Set(kept.map(\.id)), "remainingEncryptedFiles")
        let header = try JSONDecoder().decode(VaultHeader.self, from: Data(contentsOf: vault.root.appendingPathComponent("header.json")))
        let key = try SymmetricKey(data: vault.credential().key)
        for item in kept where protected.contains(item.id) {
            let path = vault.root.appendingPathComponent(item.id.uuidString + ".enc")
            let hash = try VaultStream.digest(path, size: item.byteCount, key: key,
                                              context: VaultRepository.context(header, item.id.uuidString))
            try check(hash == expected.hashes[item.name], "protectedContents")
        }
    }

    private struct Expected {
        let items: [VaultItem]
        let hashes: [String: Data]
        let albums: [String: AlbumPreference]
        let directory: AlbumDirectory
        let policies: CloudPreferences
    }

    private func seed(_ source: VaultRepository, bytes: Int, in root: URL) throws -> Expected {
        let count = bytes == fullSize ? 50 : 10
        let size = bytes / count
        var ids = [UUID](), hashes = [String: Data]()
        for index in 0..<count {
            let name = "Original-\(index).bin"
            let file = root.appendingPathComponent(name)
            let output = try VaultStream.newFile(file)
            var hash = SHA256()
            var block = Data(repeating: UInt8(index + 1), count: VaultLimits.chunkBytes)
            for offset in stride(from: 0, to: size, by: block.count) {
                try Task.checkCancellation()
                try VaultStream.withChunkPool {
                    let mark = Data("\(index):\(offset) ".utf8)
                    block.replaceSubrange(0..<mark.count, with: mark)
                    let chunk = block.prefix(min(block.count, size - offset))
                    try output.write(contentsOf: chunk)
                    hash.update(data: chunk)
                }
            }
            try output.close()
            hashes[name] = Data(hash.finalize())
            let item = try source.add(file: file, name: name, contentType: "public.data",
                                      details: .init(captured: Date(timeIntervalSince1970: Double(1_700_000_000 + index))))
            ids.append(item.id)
            try fm.removeItem(at: file)
        }
        try check(source.items.reduce(0) { $0 + $1.byteCount } == bytes && Set(hashes.values).count == count, "originals")
        try source.organize(ids: Set(ids), albums: ["Garden", "Coast"], tags: ["beach", "Beach"], mode: .add)
        try source.setAlbumPreference(.init(pinned: true, coverID: ids[0]), name: "Garden")
        try source.setAlbumPreference(.init(collageIDs: Array(ids[1...4])), name: "Coast")
        try source.changeFolder(.create("Personal"))
        let folder = try XCTUnwrap(source.albumDirectory().folders.first)
        try source.changeFolder(.move(["Garden", "Coast"], to: folder.id))
        try source.update(id: ids[0], favorite: true)
        try source.setPreviewHidden(ids: [ids[0], ids[1]], enabled: true)
        try source.setDeletionProtection(ids: [ids[0], ids[2]], enabled: true)
        try source.setCloudLock(ids: [ids[0], ids[3]], enabled: true)
        var mega = try source.cloudPreferences().mega
        mega.blocked.insert(ids[4])
        mega.selected.insert(ids[5])
        try source.setCloudPolicy(mega, provider: .mega)
        return try Expected(items: source.items, hashes: hashes, albums: source.albumPreferences(),
                            directory: source.albumDirectory(), policies: source.cloudPreferences())
    }

    private func verify(_ vault: VaultRepository, _ expected: Expected, control: UUID? = nil,
                        afterSetup: Bool = false) throws {
        let directory = try vault.albumDirectory(), policies = try vault.cloudPreferences()
        let albums = try vault.albumPreferences()
        let remapped = control != nil || afterSetup
        if !remapped {
            try check(vault.items == expected.items && directory == expected.directory &&
                      policies == expected.policies && albums == expected.albums, "restoredMetadata")
        }
        // Authenticate and hash plaintext one chunk at a time without another 25 GB export.
        let header = try JSONDecoder().decode(VaultHeader.self, from: Data(contentsOf: vault.root.appendingPathComponent("header.json")))
        let key = try SymmetricKey(data: vault.credential().key)
        let copies = vault.items.filter { $0.id != control }
        try check(copies.count == expected.items.count, "resourceCount")
        var mapped = [UUID: UUID]()
        for item in expected.items {
            try Task.checkCancellation()
            let copy = try XCTUnwrap(copies.first { $0.name == item.name })
            let path = vault.root.appendingPathComponent(copy.id.uuidString + ".enc")
            let hash = try VaultStream.digest(path, size: copy.byteCount, key: key,
                                              context: VaultRepository.context(header, copy.id.uuidString))
            try check(hash == expected.hashes[item.name], "payload")
            guard remapped else { continue }
            try check(copy.visible && copy.id != item.id && copy.byteCount == item.byteCount &&
                      copy.contentType == item.contentType && copy.captured == item.captured && copy.added == item.added &&
                      copy.tags == item.tags && copy.albumNames == item.albumNames && copy.favorite == item.favorite &&
                      copy.isPreviewHidden == item.isPreviewHidden && copy.isDeletionProtected == item.isDeletionProtected,
                      "importedMetadata")
            mapped[item.id] = copy.id
        }
        guard remapped else { return }
        try check(directory.folders.map(\.name) == ["Personal"] && albums.count == 2, "folder")
        for (name, preference) in expected.albums {
            try check(directory.folderID(for: name) == directory.folders.first?.id &&
                      albums[name] == preference.remappingCovers { mapped[$0] }, "cover")
        }
        for provider in CloudProvider.backupProviders {
            let exclusions = Set(expected.policies[provider].blocked.compactMap { mapped[$0] })
            try check(policies[provider] == CloudBackupPolicy(blocked: exclusions), "providerPolicy")
        }
    }

    private struct Failure: Error { let reason: String }
    private func check(_ passed: Bool, _ reason: String) throws {
        guard passed else { throw Failure(reason: reason) }
    }
    private func measured<T>(_ stage: String, _ work: () throws -> T) throws -> T {
        try Task.checkCancellation()
        let start = ProcessInfo.processInfo.systemUptime
        let result = try work()
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print("CALC84_LARGE done=\(stage) milliseconds=\(Int(elapsed * 1000))")
        return result
    }
}
