import XCTest
import UIKit
import Photos
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import CoreVideo
import CalcCore
@testable import Calc84

// Restore and benchmark fixtures use standalone files after the source vault
// is gone. Only this test bundle has the overload without a live session.
extension MediaBridge {
    @MainActor
    static func saveToPhotos(item: VaultItem, main: URL, companion: URL?) async throws {
        try await saveToPhotos(item: item, main: main, companion: companion) {
            guard FileManager.default.fileExists(atPath: main.path) else { throw VaultError.missing }
        }
    }
}

/// These assets exist only in the disposable CI simulator's Photos library.
/// The source vault and source file are removed before recovery/export so the
/// archive, rather than a surviving original, must supply bytes and chronology.
@MainActor
final class PhotosRestoreTests: XCTestCase {
    private var root: URL!
    private let secret = "disposable media recovery password"
    private let latitude = 37.3317
    private let longitude = -122.0301
    private let captured = ISO8601DateFormatter().date(from: "2001-02-03T04:05:06Z")!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testPhotoCaptureDateAndLocationSurviveBackupRestoreAndSaveToPhotos() async throws {
        let file = try photo()
        let details = await MediaBridge.metadata(file, type: UTType.jpeg.identifier)
        try assertDetails(details)
        try await roundTrip(file, type: UTType.jpeg.identifier, details: details, importIntoNewVault: false)
    }

    func testVideoCaptureDateAndLocationSurviveBackupReencryptionAndSaveToPhotos() async throws {
        let file = try await video()
        let details = await MediaBridge.metadata(file, type: UTType.quickTimeMovie.identifier)
        try assertDetails(details)
        try await roundTrip(file, type: UTType.quickTimeMovie.identifier, details: details, importIntoNewVault: true)
    }

    func test4KMovieSurvivesEncryptedRecoveryAndPhotoKitImport() async throws {
        let file = try await video(width: 3840, height: 2160)
        let tracks = try await AVURLAsset(url: file).loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let size = try await track.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 3840, height: 2160))
        let details = await MediaBridge.metadata(file, type: UTType.quickTimeMovie.identifier)
        try assertDetails(details)
        try await roundTrip(file, type: UTType.quickTimeMovie.identifier, details: details, importIntoNewVault: true)
    }

    /// Use a playable movie in the real encrypted store. A consent decision for
    /// another page or an earlier session can never start decoding this movie.
    func testHiddenMovieStopsOnPagingAndDeactivationBeforeBackground() async throws {
        let movie = try await video()
        let original = try Data(contentsOf: movie)
        let engine = VaultEngine(root: root.appendingPathComponent("playback"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let first = try await engine.add(data: original, name: "sample.mov", contentType: UTType.quickTimeMovie.identifier)
        let id = try XCTUnwrap(first.first?.id)
        _ = try await engine.add(data: Data(contentsOf: photo()), name: "neighbor.jpg", contentType: UTType.jpeg.identifier)
        let notices = NotificationCenter()
        let vault = VaultModel(engine: engine, privacyNotifications: notices)
        vault.items = try await engine.setPreviewHidden(ids: [id], enabled: true)
        vault.unlocked = true
        let hidden = try XCTUnwrap(vault.items.first { $0.id == id })
        let neighbor = try XCTUnwrap(vault.items.first { $0.id != id })
        let pages = [hidden, neighbor]
        let visit = RevealVisit(itemID: id, generation: vault.generation)
        let store = MediaPreviewStore()
        defer { store.clear() }
        for permission: RevealVisit? in [nil, RevealVisit(itemID: id, generation: UUID()),
                                        RevealVisit(itemID: neighbor.id, generation: vault.generation)] {
            store.focus(0, items: pages, vault: vault, approved: permission)
            let blocked = store.asset(for: hidden)
            blocked.preparePlayer()
            XCTAssertNil(store.activeID)
            XCTAssertNil(blocked.operation)
            XCTAssertNil(blocked.url)
            XCTAssertNil(blocked.player)
        }
        for deactivate in [false, true] {
            store.focus(0, items: pages, vault: vault, approved: visit)
            let asset = store.asset(for: hidden)
            await asset.operation?.value
            let url = try XCTUnwrap(asset.url)
            XCTAssertEqual(try Data(contentsOf: url), original)
            XCTAssertTrue(asset.revealed)
            XCTAssertNil(store.image(for: id))
            asset.preparePlayer()
            let player = try XCTUnwrap(asset.player)
            XCTAssertFalse(player.allowsExternalPlayback)
            let item = try XCTUnwrap(player.currentItem)
            let deadline = ProcessInfo.processInfo.systemUptime + 10
            while item.status == .unknown, ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertEqual(item.status, .readyToPlay)
            player.playImmediately(atRate: 1)
            XCTAssertGreaterThan(player.rate, 0)
            if deactivate {
                vault.rememberReveal(generation: visit.generation)
                XCTAssertTrue(vault.revealForSession)
                notices.post(name: UIScene.willDeactivateNotification, object: nil)
                XCTAssertFalse(vault.unlocked)
                XCTAssertFalse(vault.revealForSession)
                XCTAssertNotEqual(visit.generation, vault.generation)
                XCTAssertNil(store.activeID)
            } else {
                store.focus(1, items: pages, vault: vault)
                XCTAssertEqual(store.activeID, neighbor.id)
            }
            // Check synchronously, without sending a background notification.
            XCTAssertEqual(player.rate, 0)
            XCTAssertNil(player.currentItem)
            XCTAssertNil(asset.player)
            XCTAssertNil(asset.url)
            XCTAssertFalse(asset.revealed)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
            try await Task.sleep(for: .milliseconds(250))
            asset.preparePlayer()
            XCTAssertNil(asset.player)
            XCTAssertNil(asset.image)
            XCTAssertNil(asset.url)
        }
    }

    func testNearFullStorageRejectsStagingBeforeWriting() throws {
        let size: Int64 = 5 * 1024 * 1024 * 1024
        let required = StorageBudget.required(sourceBytes: size, copies: 1)
        for free in [0, size, required - 1] {
            XCTAssertThrowsError(try StoragePreflight.require(bytes: size, available: free)) { error in
                XCTAssertEqual((error as NSError).code, NSFileWriteOutOfSpaceError)
            }
        }
        XCTAssertNoThrow(try StoragePreflight.require(bytes: size, available: required))
    }

    func testPhotosAlreadyStagedDoNotNeedAnotherTemporaryCopy() throws {
        let movie = 4_302_307_451
        let pending = try StorageBudget.stagedPhoto(primary: movie, thumbnail: 12_000)
        let required = pending + StorageBudget.reserve
        XCTAssertThrowsError(try StoragePreflight.require(bytes: pending, available: required - 1)) { error in
            XCTAssertEqual((error as NSError).code, NSFileWriteOutOfSpaceError)
        }
        XCTAssertNoThrow(try StoragePreflight.require(bytes: pending, available: required))
        XCTAssertThrowsError(try StoragePreflight.require(bytes: Int64(movie) * 2, available: required))
    }

    func testLegacyPhotoUsesEmbeddedCaptureDateAfterRestoreAndSaveToPhotos() async throws {
        // Older archives may retain original EXIF bytes without manifest fields.
        try await roundTrip(photo(), type: UTType.jpeg.identifier, details: .init(), importIntoNewVault: false)
    }

    func testAdjustedCaptureDateOverridesOriginalEXIFAfterRestoreAndSaveToPhotos() async throws {
        let file = try photo()
        let embedded = await MediaBridge.metadata(file, type: UTType.jpeg.identifier)
        try assertDetails(embedded)
        let adjusted = MediaDetails(captured: captured.addingTimeInterval(86_400),
                                    latitude: latitude, longitude: longitude)
        try await roundTrip(file, type: UTType.jpeg.identifier, details: adjusted, importIntoNewVault: true)
    }

    func testPhotoSubmissionRechecksSessionAndItemAfterMetadata() async throws {
        let source = try photo()
        let engine = VaultEngine(root: root.appendingPathComponent("before-submit"))
        _ = try await engine.create(password: secret)
        let initial = try await engine.add(data: Data(contentsOf: source), name: "seed.jpg", contentType: UTType.jpeg.identifier)
        let item = try XCTUnwrap(initial.first)
        let concealed = try await engine.setPreviewHidden(ids: [item.id], enabled: true)
        let vault = VaultModel(engine: engine, privacyNotifications: NotificationCenter())
        enum Change: CaseIterable { case removed, hidden, locked, newSession }
        for change in Change.allCases {
            vault.items = initial
            vault.unlocked = true
            let ticket = vault.generation
            var read = false
            do {
                try await MediaBridge.submitPhotoSave(metadata: {
                    let details = await MediaBridge.detailsForPhotoSave(item: item, original: source)
                    read = true
                    switch change {
                    case .removed: vault.items = []
                    case .hidden: vault.items = concealed
                    case .locked: vault.unlocked = false
                    case .newSession:
                        vault.lock()
                        vault.items = initial
                        vault.unlocked = true
                    }
                    return details
                }, validate: {
                    try PhotosExportBatch.requireCurrent(item, vault: vault, generation: ticket)
                }) { _ in XCTFail("A stale export reached the Photos submission step") }
                XCTFail("Expected to reject \(change)")
            } catch VaultError.locked {}
            XCTAssertTrue(read)
            XCTAssertFalse(Task.isCancelled)
        }
        await engine.lock()
    }

    func testPhotoSubmissionKeepsAnAlreadySubmittedSave() async throws {
        let source = try photo()
        let engine = VaultEngine(root: root.appendingPathComponent("after-submit"))
        _ = try await engine.create(password: secret)
        let vault = VaultModel(engine: engine, privacyNotifications: NotificationCenter())
        vault.items = try await engine.add(data: Data(contentsOf: source), name: "seed.jpg", contentType: UTType.jpeg.identifier)
        vault.unlocked = true
        let item = try XCTUnwrap(vault.items.first)
        let ticket = vault.generation
        var saved = 0
        try await PhotosExportBatch.saveRemaining(total: 1, saved: 0) { _ in
            try await MediaBridge.submitPhotoSave(metadata: {
                await MediaBridge.detailsForPhotoSave(item: item, original: source)
            }, validate: {
                try PhotosExportBatch.requireCurrent(item, vault: vault, generation: ticket)
            }) { details in
                XCTAssertNotNil(details.captured)
                vault.lock()
                await Task.yield()
            }
        } didSave: { saved = $0 }
        XCTAssertFalse(vault.unlocked)
        XCTAssertEqual(saved, 1)
        await engine.lock()
    }

    func testPendingExportCleansOnlyUnclaimedFolders() throws {
        func stage(_ name: String, share: Bool) throws -> MediaExport {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("seed.txt")
            try Data([1]).write(to: file)
            return MediaExport(urls: [file], share: share, folder: folder)
        }
        func exists(_ name: String) -> Bool {
            FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path)
        }
        let shareRequest = try stage("share", share: true)
        let filesRequest = try stage("files", share: false)
        let share = ActivitySheet(export: shareRequest) { _ in }.makeCoordinator()
        let files = DocumentsExportSheet(export: filesRequest) { _ in }.makeCoordinator()
        shareRequest.discardIfPending()
        filesRequest.discardIfPending()
        for mode in [true, false] {
            do {
                let pending = try stage("pending", share: mode)
                XCTAssertTrue(pending.pending)
                withExtendedLifetime(pending) { XCTAssertTrue(exists("pending")) }
                if mode { pending.discardIfPending() }
            }
            XCTAssertFalse(exists("pending"))
            XCTAssertTrue(exists("share"))
            XCTAssertTrue(exists("files"))
        }
        share.finish(false)
        XCTAssertFalse(exists("share"))
        XCTAssertTrue(exists("files"))
        files.finish(true)
        XCTAssertFalse(exists("files"))
    }

    func testCancelledPhotosBatchKeepsCommittedCopyAndOnlySavesRemainingItems() async throws {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw fixtureError("The preceding UI journey must grant Photos full access before testing Photos export.")
        }
        let repository = VaultRepository(root: root.appendingPathComponent("export-source"))
        try repository.create(password: secret)
        let entries = try (0..<2).map { _ in
            let file = try photo()
            let name = "calc84-partial-" + UUID().uuidString + ".jpg"
            let item = try repository.add(file: file, name: name, contentType: UTType.jpeg.identifier)
            return (item: item, file: file)
        }
        let names = Set(entries.map { $0.item.name })
        func savedCopies() -> [String: Int] {
            var counts: [String: Int] = [:]
            PHAsset.fetchAssets(with: nil).enumerateObjects { asset, _, _ in
                if let name = PHAssetResource.assetResources(for: asset).map(\.originalFilename).first(where: names.contains) {
                    counts[name, default: 0] += 1
                }
            }
            return counts
        }
        var saved = 0
        let interrupted = Task {
            try await PhotosExportBatch.saveRemaining(total: entries.count, saved: saved) { index in
                let entry = entries[index]
                try await MediaBridge.saveToPhotos(item: entry.item, main: entry.file, companion: nil)
                // Cancel after PhotoKit commits and before the batch records the result.
                withUnsafeCurrentTask { $0?.cancel() }
            } didSave: { count in
                saved = count
            }
        }
        do {
            try await interrupted.value
            XCTFail("Cancellation should stop the batch before saving its second item.")
        } catch is CancellationError {}
        XCTAssertEqual(saved, 1)
        XCTAssertEqual(savedCopies(), [entries[0].item.name: 1])

        try await PhotosExportBatch.saveRemaining(total: entries.count, saved: saved) { index in
            let entry = entries[index]
            try await MediaBridge.saveToPhotos(item: entry.item, main: entry.file, companion: nil)
        } didSave: { count in
            saved = count
        }
        XCTAssertEqual(saved, entries.count)
        XCTAssertEqual(savedCopies(), [entries[0].item.name: 1, entries[1].item.name: 1])
    }

    private func assertDetails(_ details: MediaDetails) throws {
        XCTAssertEqual(try XCTUnwrap(details.captured).timeIntervalSince1970, captured.timeIntervalSince1970, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(details.latitude), latitude, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(details.longitude), longitude, accuracy: 0.00001)
    }

    private func roundTrip(_ original: URL, type: String, details: MediaDetails, importIntoNewVault: Bool) async throws {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw fixtureError("The preceding UI journey must grant Photos full access before native restoration tests; status=\(PHPhotoLibrary.authorizationStatus(for: .readWrite).rawValue)")
        }
        let originalBytes = try Data(contentsOf: original)
        let name = "calc84-restore-" + UUID().uuidString + "." + original.pathExtension
        let sourceRoot = root.appendingPathComponent("source")
        let source = VaultRepository(root: sourceRoot)
        try source.create(password: secret)
        let first = try source.add(file: original, name: name, contentType: type, details: details)
        let archive = root.appendingPathComponent("media.c84backup")
        try source.exportBackup(to: archive)
        source.lock()
        try FileManager.default.removeItem(at: sourceRoot)
        try FileManager.default.removeItem(at: original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourceRoot.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))

        let restored = VaultRepository(root: root.appendingPathComponent("restored"))
        try restored.restore(from: archive, password: secret)
        let exportRepository: VaultRepository
        if importIntoNewVault {
            let destination = VaultRepository(root: root.appendingPathComponent("new-library"))
            try destination.create(password: "different disposable destination password")
            let result = try destination.importBackup(restored, selected: [first.id])
            XCTAssertEqual(result.added, 1)
            XCTAssertNotEqual(try XCTUnwrap(result.items.first).id, first.id)
            let credential = try destination.credential()
            destination.lock(); try destination.unlock(credential: credential)
            exportRepository = destination
        } else { exportRepository = restored }
        let item = try XCTUnwrap(exportRepository.items.first { $0.visible })
        if let originalDate = details.captured {
            XCTAssertEqual(try XCTUnwrap(item.captured).timeIntervalSince1970, originalDate.timeIntervalSince1970, accuracy: 0.01)
            XCTAssertEqual(item.chronologicalDate, originalDate)
        } else { XCTAssertNil(item.captured) }
        let output = root.appendingPathComponent("export." + original.pathExtension)
        try exportRepository.materialize(id: item.id, to: output)
        XCTAssertEqual(try Data(contentsOf: output), originalBytes)

        let before = assetIdentifiers()
        try await MediaBridge.saveToPhotos(item: item, main: output, companion: nil)
        let newAssets = PHAsset.fetchAssets(with: nil)
        var matches: [PHAsset] = []
        newAssets.enumerateObjects { asset, _, _ in
            if !before.contains(asset.localIdentifier),
               PHAssetResource.assetResources(for: asset).contains(where: { $0.originalFilename == name }) {
                matches.append(asset)
            }
        }
        XCTAssertEqual(matches.count, 1)
        let saved = try XCTUnwrap(matches.first)
        let expectedDate = details.captured ?? captured
        XCTAssertEqual(try XCTUnwrap(saved.creationDate).timeIntervalSince1970, expectedDate.timeIntervalSince1970, accuracy: 0.01)
        if details.latitude != nil, details.longitude != nil {
            let location = try XCTUnwrap(saved.location)
            XCTAssertEqual(location.coordinate.latitude, latitude, accuracy: 0.00001)
            XCTAssertEqual(location.coordinate.longitude, longitude, accuracy: 0.00001)
        }
        // Legacy nil location has no explicit GPS assignment; Photos may itself
        // interpret original-file metadata. This test does not claim GPS removal.
        XCTAssertEqual(saved.mediaType, UTType(type)?.conforms(to: .movie) == true ? .video : .image)
        if saved.mediaType == .video { XCTAssertGreaterThan(saved.duration, 0) }
        XCTAssertEqual(try Data(contentsOf: output), originalBytes, "Saving to Photos must not rewrite the exported original")
    }

    private func assetIdentifiers() -> Set<String> {
        var ids = Set<String>()
        PHAsset.fetchAssets(with: nil).enumerateObjects { asset, _, _ in ids.insert(asset.localIdentifier) }
        return ids
    }

    private func photo() throws -> URL {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.orange.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let url = root.appendingPathComponent(UUID().uuidString + ".jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2001:02:03 04:05:06", "OffsetTimeOriginal" as CFString: "+00:00"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: latitude, kCGImagePropertyGPSLatitudeRef: "N",
                                          kCGImagePropertyGPSLongitude: abs(longitude), kCGImagePropertyGPSLongitudeRef: "W"]
        ]
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func video(width: Int = 64, height: Int = 64) async throws -> URL {
        let url = root.appendingPathComponent(UUID().uuidString + ".mov")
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
        NSError(domain: "Calc84.PhotosRestoreTests", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }
}
