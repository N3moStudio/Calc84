import XCTest
import AVFoundation
import UIKit
import CryptoKit
import Security
import CalcCore
@testable import Calc84

/// Separate app installs on the same disposable simulator. A missing seed fails
/// the reader. Nothing on the reader path replaces or repairs the original.
@MainActor
final class UpgradeContinuityTests: XCTestCase {
    private struct Snapshot: Codable {
        let library: UUID
        let items: [VaultItem]
        let hashes: [UUID: Data]
        let albums: [String: AlbumPreference]
        let policies: CloudPreferences
        let exports: [String: Data]
    }

    private struct Secrets: Codable {
        let recovery: String
        let code: String
    }

    private var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("UpgradeWitness", isDirectory: true)
    }

    // The simulator's data snapshot holds synthetic metadata and encrypted
    // archives. Keep the disposable test credentials separately in its Keychain.
    private func record(_ library: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "studio.n3mo.calc84.upgrade-tests",
         kSecAttrAccount as String: library.uuidString,
         kSecAttrSynchronizable as String: false]
    }

    private func check(_ condition: Bool, line: UInt = #line) throws {
        guard condition else {
            XCTFail("Upgrade continuity check failed", line: line)
            throw VaultError.invalidBackup
        }
    }

    private func checkHost() throws {
        #if targetEnvironment(simulator)
        try check(Bundle.main.bundleIdentifier == "studio.n3mo.calc84")
        #else
        throw VaultError.invalidBackup
        #endif
    }

    private func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    private func checkLibrary(_ engine: VaultEngine, items: [VaultItem], against prior: Snapshot) async throws {
        try check(try await engine.identifier() == prior.library)
        try check(items.count == 4 && items == prior.items)
        try check(items.filter { $0.deletedAt != nil }.count == 1)
        try check(items.filter { $0.favorite == true }.count == 1)
        try check(prior.hashes.count == items.count)
        try check(try await engine.albumPreferences() == prior.albums)
        try check(try await engine.cloudPreferences() == prior.policies)
        for item in items {
            let bytes = try await engine.contents(id: item.id)
            try check(bytes.count == item.byteCount && digest(bytes) == prior.hashes[item.id])
        }
    }

    private func checkLocked(_ engine: VaultEngine, item: UUID) async throws {
        do {
            _ = try await engine.contents(id: item)
            try check(false)
        } catch VaultError.locked { }
    }

    #if CALC84_BASELINE
    private func video(width: Int = 64, height: Int = 64) async throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let date = AVMutableMetadataItem()
        date.identifier = .quickTimeMetadataCreationDate
        date.value = "2001-02-03T04:05:06Z" as NSString
        date.dataType = "com.apple.metadata.datatype.UTF-8"
        let location = AVMutableMetadataItem()
        location.identifier = .quickTimeMetadataLocationISO6709
        location.value = "+37.3317-122.0301/" as NSString
        location.dataType = "com.apple.metadata.datatype.UTF-8"
        writer.metadata = [date, location]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw fixtureError("Cannot add synthetic video track") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? fixtureError("Cannot start synthetic video") }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess,
              let buffer else { throw fixtureError("Cannot allocate video frame") }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            memset(base, 128, CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for frame in 0..<3 {
            for _ in 0..<500 {
                if input.isReadyForMoreMediaData || writer.status == .failed { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            guard input.isReadyForMoreMediaData,
                  adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 2)) else {
                throw writer.error ?? fixtureError("Cannot append synthetic video frame")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? fixtureError("Cannot finish synthetic video") }
        return url
    }

    private func fixtureError(_ description: String) -> NSError {
        NSError(domain: "Calc84.Upgrade", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }
    func testWriteSeed() async throws {
        try checkHost()
        let engine = VaultModel().engine
        let manager = FileManager.default
        let empty = !(await engine.exists())
        try check(empty && !manager.fileExists(atPath: folder.path))
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)

        let secrets = Secrets(recovery: VaultCode.generateRecovery(),
                              code: String(Int.random(in: 10_000_000...99_999_999)))
        _ = try await engine.create(password: secrets.recovery)
        let credential = try await engine.credential()
        var request = record(credential.id)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        request[kSecValueData as String] = try JSONEncoder().encode(secrets)
        try check(SecItemAdd(request as CFDictionary, nil) == errSecSuccess)
        try await DeviceAccess().enroll(code: secrets.code, credential: credential, backupCodeEnabled: true)

        let defaults = UserDefaults.standard
        defaults.set("blueprint", forKey: "arithen.theme.v1")
        defaults.set(false, forKey: AppPreferences.remindersKey)
        defaults.set(false, forKey: AppPreferences.cellularKey)
        _ = defaults.synchronize()

        let image = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 12)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        }
        let source = folder.appendingPathComponent("sample.png")
        try image.write(to: source, options: [.atomic, .completeFileProtection])
        let date = Date(timeIntervalSince1970: 1_641_014_400.375)
        let photos = try await engine.add(file: source, name: "sample.png", contentType: "public.png",
                                          details: .init(captured: date, latitude: 35.5, longitude: -118.25))
        try manager.removeItem(at: source)
        guard let photo = photos.first else { throw VaultError.invalidBackup }
        _ = try await engine.update(id: photo.id, favorite: true)
        _ = try await engine.organize(ids: [photo.id], albums: ["Journeys", "Favorites"],
                                      tags: ["sample"], mode: .add)
        let albums = try await engine.setAlbumPreference(.init(pinned: true, coverID: photo.id), name: "Journeys")
        let film = try await video()
        let filmHash = digest(try Data(contentsOf: film))
        let clips = try await engine.add(file: film, name: "upgrade.mov", contentType: "com.apple.quicktime-movie",
                                         details: .init(captured: date, duration: 1.5))
        guard let clip = clips.first(where: { $0.name == "upgrade.mov" }) else { throw VaultError.invalidBackup }
        try manager.removeItem(at: film)
        let noteData = Data("Synthetic upgrade document".utf8)
        let noteItems = try await engine.add(data: noteData, name: "note.txt", contentType: "public.plain-text")
        let discarded = Data("Synthetic recycled item".utf8)
        let all = try await engine.add(data: discarded, name: "recycle.txt", contentType: "public.plain-text")
        guard let note = noteItems.first(where: { $0.name == "note.txt" }),
              let deleted = all.first(where: { $0.name == "recycle.txt" }) else { throw VaultError.invalidBackup }
        #if CALC84_LOCK_SEED
        _ = try await engine.update(id: deleted.id, deleted: true)
        let items = try await engine.setDeletionProtection(ids: [photo.id], enabled: true)
        try check(items.first(where: { $0.id == photo.id })?.isDeletionProtected == true)
        #else
        let items = try await engine.update(id: deleted.id, deleted: true)
        #endif
        try await engine.setCloudPolicy(.init(selected: [photo.id], blocked: [note.id]), provider: .mega)
        try await engine.setCloudPolicy(.init(blocked: [photo.id]), provider: .koofr)

        var exports = [String: Data]()
        for suffix in BackupFileProbe.extensions where suffix != "calc84backup" {
            let url = folder.appendingPathComponent("prior").appendingPathExtension(suffix)
            try await engine.export(to: url)
            try BackupFileProbe.validate(url)
            try check(try await engine.verifyBackup(from: url, password: secrets.recovery) == items.count)
            exports[suffix] = digest(try Data(contentsOf: url))
        }
        try check(exports.count == 2)
        let prior = Snapshot(library: credential.id, items: items,
                             hashes: [photo.id: digest(image), clip.id: filmHash, note.id: digest(noteData), deleted.id: digest(discarded)],
                             albums: albums, policies: try await engine.cloudPreferences(), exports: exports)
        try await checkLibrary(engine, items: items, against: prior)
        await engine.lock()
        try await checkLocked(engine, item: photo.id)
        try JSONEncoder().encode(prior).write(to: folder.appendingPathComponent("snapshot.json"),
                                             options: [.atomic, .completeFileProtection])
    }
    #else
    func testReadSeed() async throws {
        try checkHost()
        let prior = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: folder.appendingPathComponent("snapshot.json")))
        let vault = VaultModel()
        try check(!vault.unlocked && vault.items.isEmpty)
        try check(await vault.engine.exists())
        try check(try await vault.engine.identifier() == prior.library)
        guard let photo = prior.items.first(where: { $0.name == "sample.png" }) else { throw VaultError.invalidBackup }
        try await checkLocked(vault.engine, item: photo.id)
        try check(Calc84Palette.theme == .dark)
        try check(UserDefaults.standard.string(forKey: Calc84Palette.themeKey) == "blueprint")
        try check(Calc84Theme(storedValue: "titanium") == .dark)
        try check(!AppPreferences.cellular() && !AppPreferences.reminders())

        var request = record(prior.library)
        request[kSecReturnData as String] = true
        var object: CFTypeRef?
        try check(SecItemCopyMatching(request as CFDictionary, &object) == errSecSuccess)
        guard let bytes = object as? Data else { throw VaultError.invalidBackup }
        let secrets = try JSONDecoder().decode(Secrets.self, from: bytes)
        try check(try await DeviceAccess().configured(for: prior.library))
        let retired = await vault.enter(code: VaultCode.starter)
        try check(!retired && !vault.unlocked && vault.items.isEmpty)
        let direct = try await DeviceAccess().unlock(code: VaultCode.starter, id: prior.library)
        try check(direct == nil)
        let wrong = await vault.enter(code: secrets.code + "0")
        try check(!wrong && !vault.unlocked && vault.items.isEmpty)
        try check(await vault.enter(code: secrets.code))
        try check(vault.unlocked)
        try await checkLibrary(vault.engine, items: vault.items, against: prior)
        if photo.isDeletionProtected {
            // This synthetic photo was already selected for MEGA before being locked.
            try check(prior.policies.mega.selected.contains(photo.id))
            for provider in CloudProvider.backupProviders {
                try check(!prior.policies[provider].includes(photo))
            }
        }
        try check(photo.albumNames == ["Journeys", "Favorites"] && photo.tags == ["sample"])
        try check(photo.captured == Date(timeIntervalSince1970: 1_641_014_400.375))
        try check(prior.albums["Journeys"] == AlbumPreference(pinned: true, coverID: photo.id))

        try check(prior.exports.count == 2 && BackupFileProbe.extensions.contains("calc84backup"))
        for (suffix, hash) in prior.exports {
            try check(BackupFileProbe.extensions.contains(suffix))
            let archive = folder.appendingPathComponent("prior").appendingPathExtension(suffix)
            try check(digest(try Data(contentsOf: archive)) == hash)
            try await restore(archive, secrets: secrets, prior: prior)
            try check(digest(try Data(contentsOf: archive)) == hash)
        }
        let output = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("calc84backup")
        try await vault.engine.export(to: output)
        try await restore(output, secrets: secrets, prior: prior)
        vault.lock()
        try check(!vault.unlocked && vault.items.isEmpty)
        try check(await vault.enter(code: secrets.code))
        try await checkLibrary(vault.engine, items: vault.items, against: prior)
        vault.lock()
        try check(!vault.unlocked && vault.items.isEmpty)
    }

    private func restore(_ archive: URL, secrets: Secrets, prior: Snapshot) async throws {
        try BackupFileProbe.validate(archive)
        let copy = VaultEngine(root: folder.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let items = try await copy.restore(from: archive, password: secrets.recovery)
        try await checkLibrary(copy, items: items, against: prior)
        await copy.lock()
    }
    #endif
}
