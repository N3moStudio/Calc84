import XCTest
import Photos
import PhotosUI
#if canImport(_PhotosUI_SwiftUI)
import _PhotosUI_SwiftUI
#endif
import UIKit
import SwiftUI
import Security
import Combine
import CalcCore
@testable import Calc84

@MainActor
final class PhotoImportInterruptionTests: XCTestCase {
    private let code = "275184"

    private struct Library {
        let root: URL
        let service: String
        let engine: VaultEngine
        let priorID: UUID
        var journal: URL { root.appendingPathComponent("photo-import.enc") }
        var folder: URL { root.deletingLastPathComponent() }
        var original: URL { folder.appendingPathComponent("original.png") }
    }

    private func waitUntilIdle(_ model: VaultModel) async throws {
        for _ in 0..<600 where model.busy { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(model.busy)
    }

    private func disposableLibrary() async throws -> Library {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Disposable simulator fixtures only.")
        #else
        let service = "studio.n3mo.calc84.photo-recovery-tests." + UUID().uuidString
        let access = DeviceAccess(service: service)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(query as CFDictionary)
            try? FileManager.default.removeItem(at: folder)
        }
        let url = folder.appendingPathComponent("Library")
        let initial = VaultEngine(root: url)
        _ = try await initial.create(password: VaultCode.generateRecovery())
        let prior = try await initial.add(data: Data([1, 2, 3]), name: "previous.txt", contentType: "public.plain-text")
        let priorID = try XCTUnwrap(prior.first?.id)
        _ = try await initial.setDeletionProtection(ids: [priorID], enabled: true)
        try await access.enroll(code: code, credential: initial.credential())
        return Library(root: url, service: service, engine: initial, priorID: priorID)
        #endif
    }

    /// Lock the library between the actual media commit and acknowledgment of
    /// its slot. A picker can supply no durable PhotoKit identifiers at all.
    private func incompleteSelection() async throws -> (Library, PhotoImportQueue, UUID) {
        let library = try await disposableLibrary()
        let png = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { renderer in
            UIColor.systemTeal.setFill()
            renderer.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        try png.write(to: library.original)
        let batch = try await library.engine.startPhotoImport([nil, nil, nil])
        let slot = try XCTUnwrap(batch.remaining.first)
        _ = try await library.engine.addPhoto(slot, batchID: batch.id, file: library.original,
                                              name: library.original.lastPathComponent, contentType: "public.png")
        await library.engine.lock()
        return (library, batch, slot.id)
    }

    private func unlockFresh(_ library: Library, center: NotificationCenter = NotificationCenter()) async throws -> VaultModel {
        let model = VaultModel(engine: VaultEngine(root: library.root), deviceAccess: DeviceAccess(service: library.service),
                               privacyNotifications: center)
        XCTAssertFalse(model.unlocked)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.photoProgress)
        XCTAssertNil(model.photoImportIssue)
        XCTAssertFalse(model.photoReselectionRequired)
        let accepted = await model.enter(code: code)
        XCTAssertTrue(accepted)
        return model
    }

    private func checkSavedCopies(_ model: VaultModel, _ library: Library, photoID: UUID) async throws {
        let prior = try await model.engine.contents(id: library.priorID)
        XCTAssertEqual(prior, Data([1, 2, 3]))
        XCTAssertEqual(model.items.first(where: { $0.id == library.priorID })?.deletionProtected, true)
        let bytes = try await model.engine.contents(id: photoID)
        XCTAssertEqual(bytes, try Data(contentsOf: library.original))
        XCTAssertEqual(model.items.filter { $0.name == library.original.lastPathComponent }.count, 1)
    }

    func testStopPhotoImportKeepsCommittedCopiesAndPendingFiles() async throws {
        let (library, batch, photoID) = try await incompleteSelection()
        let model = try await unlockFresh(library)
        let pending = try XCTUnwrap(model.photoProgress)
        XCTAssertEqual(pending.id, batch.id)
        XCTAssertEqual(pending.completed, 1)
        XCTAssertEqual(pending.remaining, Array(batch.remaining.dropFirst()))
        XCTAssertNil(model.photoImportIssue)
        XCTAssertTrue(model.photoReselectionRequired)
        XCTAssertEqual(model.photoPickerForRetry(), batch.id)
        XCTAssertEqual(model.failedImportCount, 2)
        try await checkSavedCopies(model, library, photoID: photoID)

        // Use the normal Cancel action once Files has expanded the selection.
        // No missing paths or permissions are needed to generate a real retry.
        let file = library.folder.appendingPathComponent("notes.txt")
        let notes = Data("keep this original".utf8)
        try notes.write(to: file)
        let cancel = model.$importCount.filter { $0 == "1 of 1" }.prefix(1).sink { _ in
            model.cancelImport()
        }
        model.importFiles([file])
        try await waitUntilIdle(model)
        cancel.cancel()
        XCTAssertEqual(model.fileImportReview?.imported, 0)
        XCTAssertEqual(model.fileImportReview?.requested, 1)
        model.fileImportReview = nil
        XCTAssertTrue(model.hasFailedFileImports)
        XCTAssertEqual(model.failedImportCount, 1)
        XCTAssertEqual(model.photoProgress, pending)
        XCTAssertNil(model.photoPickerForRetry())
        XCTAssertNil(model.photoPickerForRetry(UUID()))
        XCTAssertEqual(model.photoPickerForRetry(batch.id), batch.id)
        model.stopPhotoImport(id: UUID())
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.photoProgress, pending)

        model.stopPhotoImport(id: batch.id)
        try await waitUntilIdle(model)
        XCTAssertNil(model.photoProgress)
        XCTAssertNil(model.photoImportReview)
        XCTAssertFalse(model.photoReselectionRequired)
        XCTAssertTrue(model.hasFailedFileImports)
        XCTAssertEqual(model.failedImportCount, 1)
        XCTAssertEqual(try Data(contentsOf: file), notes)
        model.retryImports()
        try await waitUntilIdle(model)
        let review = try XCTUnwrap(model.fileImportReview)
        XCTAssertEqual(review.imported, 1)
        XCTAssertEqual(review.requested, 1)
        let fileID = try XCTUnwrap(review.originals.first?.vaultID)
        XCTAssertFalse(model.hasFailedFileImports)
        XCTAssertEqual(model.failedImportCount, 0)
        model.lock()
        XCTAssertNil(model.fileImportReview)
        await model.engine.lock()

        let fresh = try await unlockFresh(library)
        XCTAssertNil(fresh.photoProgress)
        XCTAssertNil(fresh.photoImportIssue)
        XCTAssertNil(fresh.fileImportReview)
        XCTAssertEqual(Set(fresh.items.filter(\.visible).map(\.id)), [library.priorID, photoID, fileID])
        try await checkSavedCopies(fresh, library, photoID: photoID)
        let savedFile = try await fresh.engine.contents(id: fileID)
        XCTAssertEqual(savedFile, notes)
        XCTAssertEqual(try Data(contentsOf: file), notes)
        let queue = try await fresh.engine.pendingPhotoImport()
        XCTAssertNil(queue)
        fresh.lock()
    }

    func testRetryKeepsMissingMiddleItemWhenPicksDoNotMatch() async throws {
        let library = try await disposableLibrary()
        let ids = (0..<4).map { _ in UUID().uuidString + "/L0/001" }
        let original = try await library.engine.startPhotoImport(Array(ids.prefix(3)))
        for index in [0, 2] {
            let data = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { context in
                (index == 0 ? UIColor.systemPink : UIColor.systemTeal).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            }
            try data.write(to: library.original)
            _ = try await library.engine.addPhoto(original.remaining[index], batchID: original.id,
                file: library.original, name: "saved-\(index).png", contentType: "public.png")
        }
        await library.engine.lock()
        let model = try await unlockFresh(library)
        let pending = try XCTUnwrap(model.photoProgress)
        XCTAssertEqual(pending.completed, 2)
        XCTAssertEqual(pending.remaining, [original.remaining[1]])
        let before = Set(model.items.map(\.id))
        model.importPhotos([]) // The user cancelled the picker.
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.message)
        for (index, note) in [(3, "No items matched"), (0, "already saved")] {
            model.importPhotos([PhotosPickerItem(itemIdentifier: ids[index])])
            try await waitUntilIdle(model)
            XCTAssertTrue(model.message?.contains(note) == true)
            model.message = nil
            XCTAssertNil(model.photoImportReview)
            XCTAssertEqual(model.photoProgress, pending)
            XCTAssertEqual(Set(model.items.map(\.id)), before)
        }
        model.lock()
        let fresh = try await unlockFresh(library)
        XCTAssertNil(fresh.message)
        XCTAssertEqual(fresh.photoProgress, pending)
        XCTAssertEqual(Set(fresh.items.map(\.id)), before)
        fresh.lock()
    }

    func testUnreadablePhotoSelectionRequiresFreshConfirmationAfterRelock() async throws {
        let (library, _, photoID) = try await incompleteSelection()
        // Simulate a truncated write to this disposable selection only.
        let damaged = Data(try Data(contentsOf: library.journal).dropLast())
        try damaged.write(to: library.journal, options: .atomic)
        func savedLists() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: library.root, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "saved" }
        }
        let model = try await unlockFresh(library)
        let first = try XCTUnwrap(model.photoImportIssue)
        guard case .unreadable = first else { return XCTFail("Expected a recoverable selection") }
        XCTAssertNil(model.photoProgress)
        XCTAssertNil(model.photoImportReview)
        XCTAssertFalse(model.photoReselectionRequired)
        try await checkSavedCopies(model, library, photoID: photoID)
        model.resolvePhotoImportIssue(first)
        try await waitUntilIdle(model)
        XCTAssertEqual(model.photoImportIssue, first)
        XCTAssertNotNil(model.message)
        XCTAssertTrue(try savedLists().isEmpty)
        XCTAssertEqual(try Data(contentsOf: library.journal), damaged)
        model.lock()
        XCTAssertNil(model.photoImportIssue)
        XCTAssertNil(model.message)
        XCTAssertTrue(model.items.isEmpty)
        model.resolvePhotoImportIssue(first, setAside: true)
        XCTAssertFalse(model.busy)

        let accepted = await model.enter(code: code)
        XCTAssertTrue(accepted)
        let current = try XCTUnwrap(model.photoImportIssue)
        guard case .unreadable = current else { return XCTFail("Missing fresh confirmation") }
        XCTAssertNotEqual(current, first)
        model.resolvePhotoImportIssue(first, setAside: true)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.photoImportIssue, current)
        XCTAssertTrue(try savedLists().isEmpty)
        XCTAssertEqual(try Data(contentsOf: library.journal), damaged)
        model.resolvePhotoImportIssue(current, setAside: true)
        try await waitUntilIdle(model)
        XCTAssertNil(model.photoProgress)
        XCTAssertNil(model.photoImportIssue)
        XCTAssertNil(model.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.journal.path))
        let saved = try savedLists()
        XCTAssertEqual(saved.count, 1)
        let copy = try XCTUnwrap(saved.first)
        XCTAssertEqual(try Data(contentsOf: copy), damaged)
        XCTAssertEqual(try copy.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        model.lock()
        await model.engine.lock()

        let fresh = try await unlockFresh(library)
        XCTAssertNil(fresh.photoProgress)
        XCTAssertNil(fresh.photoImportIssue)
        XCTAssertEqual(Set(fresh.items.filter(\.visible).map(\.id)), [library.priorID, photoID])
        try await checkSavedCopies(fresh, library, photoID: photoID)
        XCTAssertEqual(try Data(contentsOf: copy), damaged)
        fresh.lock()
    }

    func testPhotoImportBannerFitsCompactAndAccessibilityText() async throws {
        let (library, _, _) = try await incompleteSelection()
        let model = try await unlockFresh(library)
        XCTAssertEqual(model.photoProgress?.completed, 1)
        XCTAssertTrue(model.photoReselectionRequired)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            model.lock()
        }
        let phone = CGSize(width: 440, height: 956)
        func measureBanner(at size: DynamicTypeSize) -> CGFloat {
            let banner = PhotoImportBanner { _ in XCTFail("Measuring cannot resume an import") }
                .environmentObject(model)
                .environment(\.dynamicTypeSize, size)
                .fixedSize(horizontal: false, vertical: true)
            let host = UIHostingController(rootView: banner)
            host.safeAreaRegions = []
            window.rootViewController = host
            window.isHidden = false
            host.view.layoutIfNeeded()
            let fitted = host.sizeThatFits(in: phone)
            XCTAssertEqual(fitted.width, phone.width, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(fitted.height, 44 + 24 + 16 - 0.5)
            XCTAssertLessThan(fitted.height, phone.height * 0.6)
            return fitted.height
        }
        let compact = measureBanner(at: .xSmall)
        let standard = measureBanner(at: .large)
        let accessible = measureBanner(at: .accessibility5)
        XCTAssertLessThanOrEqual(compact, 120)
        XCTAssertGreaterThanOrEqual(standard, compact)
        XCTAssertGreaterThan(accessible, standard + 44)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.photoProgress?.remaining.count, 2)
    }

    func testPhotoPickerCancellationAndLockRetireDeferredSelections() async throws {
        let (library, batch, photoID) = try await incompleteSelection()
        let center = NotificationCenter()
        let model = try await unlockFresh(library, center: center)
        let session = model.generation
        let pending = try XCTUnwrap(model.photoProgress)
        let picks = [PhotosPickerItem(itemIdentifier: UUID().uuidString + "/L0/001")]
        let cancelled = try XCTUnwrap(model.beginPhotoPicker(session: session))
        XCTAssertTrue(model.awaitingPhotoPicker)
        model.photoPickerDismissed(cancelled)
        XCTAssertFalse(model.awaitingPhotoPicker)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.beginPhotoPicker(session: session, retry: UUID()))
        let retry = try XCTUnwrap(model.beginPhotoPicker(session: session, retry: batch.id))
        model.pickedPhotos(picks, for: cancelled)
        model.photoPickerDismissed(retry)
        XCTAssertFalse(model.awaitingPhotoPicker)
        XCTAssertFalse(model.busy)

        let token = model.beginOperation()
        model.pickedPhotos(picks, for: retry)
        XCTAssertTrue(model.awaitingPhotoPicker)
        XCTAssertNil(model.beginPhotoPicker(session: session))
        center.post(name: UIScene.willDeactivateNotification, object: nil)
        XCTAssertFalse(model.unlocked)
        XCTAssertFalse(model.awaitingPhotoPicker)
        XCTAssertTrue(model.busy)
        center.post(name: UIScene.didActivateNotification, object: nil)
        model.endOperation(token)
        let accepted = await model.enter(code: code)
        XCTAssertTrue(accepted)
        XCTAssertNil(model.beginPhotoPicker(session: session))
        model.pickedPhotos(picks, for: retry)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.awaitingPhotoPicker)
        XCTAssertNil(model.photoImportReview)
        XCTAssertEqual(model.photoProgress, pending)
        try await checkSavedCopies(model, library, photoID: photoID)

        // A delayed callback must not create a new import after Stop Import.
        let stopped = try XCTUnwrap(model.beginPhotoPicker(session: model.generation, retry: batch.id))
        model.photoPickerDismissed(stopped)
        model.stopPhotoImport(id: batch.id)
        try await waitUntilIdle(model)
        model.pickedPhotos(picks, for: stopped)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.photoProgress)
        XCTAssertNil(model.photoImportReview)
        XCTAssertNotNil(model.message)
        let progress = try await model.engine.pendingPhotoImport()
        XCTAssertNil(progress)
        model.lock()
    }

    #if targetEnvironment(simulator)
    private func seedPhotos() async throws -> (String, [Data], [String]) {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw MediaBridge.failure("The disposable media journey must grant Photos access before recovery testing.")
        }
        let tag = UUID().uuidString
        let sources = [UIColor.systemPink, UIColor.systemBlue, UIColor.systemGreen].map { color in
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            }
        }
        let date = Date(timeIntervalSince1970: 1_725_000_000)
        try await PHPhotoLibrary.shared().performChanges {
            for (index, data) in sources.enumerated() {
                let request = PHAssetCreationRequest.forAsset()
                request.creationDate = date.addingTimeInterval(Double(index))
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = "\(tag)-\(index).png"
                request.addResource(with: .photo, data: data, options: options)
            }
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                                        date as NSDate, date.addingTimeInterval(3) as NSDate)
        var identifiers = [String: String]()
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            if let file = PHAssetResource.assetResources(for: asset).first?.originalFilename, file.hasPrefix(tag) {
                identifiers[file] = asset.localIdentifier
            }
        }
        let ids = try sources.indices.map { try XCTUnwrap(identifiers["\(tag)-\($0).png"]) }
        return (tag, sources, ids)
    }
    #endif

    func testManualRetryPrioritizesUnidentifiedAndExactPicksInEitherOrder() async throws {
        let library = try await disposableLibrary()
        let batch = try await library.engine.startPhotoImport([nil, "B"])
        let slots = batch.remaining
        // PhotosPickerItem's public initializer requires a non-nil ID. Exercise
        // the same ordering and matching with an actual unidentified slot.
        let cases: [([String?], [Int])] = [
            (["C", nil, "B"], [1, 2, 0]),
            ([nil, "C", "B"], [0, 2, 1]),
            (["B", "C", nil], [0, 2, 1])
        ]
        for (picks, expected) in cases {
            let order = VaultModel.photoRetryOrder(picks, remaining: slots)
            XCTAssertEqual(order, expected)
            let matches = batch.match(order.map { picks[$0] })
            for (index, match) in zip(order, matches) {
                switch picks[index] {
                case nil: XCTAssertEqual(match, slots[0])
                case "B": XCTAssertEqual(match, slots[1])
                default: XCTAssertNil(match)
                }
            }
        }
        XCTAssertEqual(VaultModel.photoRetryOrder(["C", "B", "D"], remaining: slots), [1, 0, 2])
        await library.engine.lock()
    }

    func testPhotoPickerWaitsForIdleOnNewAndReselectedImports() async throws {
        #if targetEnvironment(simulator)
        let library = try await disposableLibrary()
        let (tag, sources, ids) = try await seedPhotos()
        await library.engine.lock()
        let model = try await unlockFresh(library)
        func waitForImport() async throws {
            for _ in 0..<600 where model.awaitingPhotoPicker || model.busy {
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTAssertFalse(model.awaitingPhotoPicker || model.busy)
            XCTAssertEqual(model.photoImportReview?.imported, 1)
            XCTAssertEqual(model.photoImportReview?.requested, 1)
            XCTAssertNil(model.photoProgress)
        }
        let first = try XCTUnwrap(model.beginPhotoPicker(session: model.generation))
        let owner = model.beginOperation()
        model.pickedPhotos([PhotosPickerItem(itemIdentifier: ids[0])], for: first)
        model.photoPickerDismissed(first)
        // A second callback must never replace a confirmed selection.
        model.pickedPhotos([PhotosPickerItem(itemIdentifier: ids[2])], for: first)
        XCTAssertTrue(model.awaitingPhotoPicker)
        XCTAssertFalse(model.importing)
        XCTAssertNil(model.photoImportReview)
        model.endOperation(owner)
        try await waitForImport()
        let item = try XCTUnwrap(model.items.first { $0.name == "\(tag)-0.png" })
        let bytes = try await model.engine.contents(id: item.id)
        XCTAssertEqual(bytes, sources[0])
        let firstReview = try XCTUnwrap(model.photoImportReview)
        XCTAssertEqual(firstReview.originals.map { $0.source.identifier }, [ids[0]])
        XCTAssertEqual(firstReview.originals.map(\.vaultID), [item.id])

        // Resume an anonymous slot, with dismissal arriving before the result.
        model.photoImportReview = nil
        let batch = try await model.engine.startPhotoImport([nil])
        model.lock()
        let accepted = await model.enter(code: code)
        XCTAssertTrue(accepted)
        XCTAssertEqual(model.photoPickerForRetry(batch.id), batch.id)
        let retry = try XCTUnwrap(model.beginPhotoPicker(session: model.generation, retry: batch.id))
        model.photoPickerDismissed(retry)
        let other = model.beginOperation()
        model.pickedPhotos([PhotosPickerItem(itemIdentifier: ids[1])], for: retry)
        XCTAssertTrue(model.awaitingPhotoPicker)
        XCTAssertEqual(model.photoProgress, batch)
        XCTAssertFalse(model.importing)
        model.endOperation(other)
        try await waitForImport()
        let slot = try XCTUnwrap(batch.remaining.first)
        let retried = try await model.engine.contents(id: slot.id)
        XCTAssertEqual(retried, sources[1])
        let retryReview = try XCTUnwrap(model.photoImportReview)
        XCTAssertTrue(retryReview.originals.isEmpty)
        XCTAssertEqual(retryReview.retainedReasons, [.copyUnavailable])
        XCTAssertEqual(retryReview.keptCount, 1)
        XCTAssertEqual(Set(model.items.filter(\.visible).map(\.id)), [library.priorID, item.id, slot.id])
        XCTAssertEqual(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).count, 3)
        model.lock()
        #else
        throw XCTSkip("Disposable simulator fixtures only.")
        #endif
    }

    func testPhotoImportRecoversAfterDeactivationAndFreshLibraryUnlock() async throws {
        #if targetEnvironment(simulator)
        let library = try await disposableLibrary()
        let initial = library.engine
        let access = DeviceAccess(service: library.service)
        await initial.lock()
        let (tag, sources, ids) = try await seedPhotos()
        let center = NotificationCenter()
        let model = VaultModel(engine: initial, deviceAccess: access, privacyNotifications: center)
        let opened = await model.enter(code: code)
        XCTAssertTrue(opened)
        // The second import starts only after the first authenticated commit.
        // Exercise a focus loss without requiring a background notification.
        let watch = model.$importCount.filter { $0 == "2 of 3" }.prefix(1).sink { _ in
            center.post(name: UIScene.willDeactivateNotification, object: nil)
        }
        model.importPhotos(ids.map { PhotosPickerItem(itemIdentifier: $0) })
        try await waitUntilIdle(model)
        watch.cancel()
        XCTAssertFalse(model.unlocked)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertNil(model.photoImportReview)
        XCTAssertNil(model.photoProgress)
        XCTAssertNil(model.photoImportIssue)
        XCTAssertFalse(model.photoReselectionRequired)
        XCTAssertEqual(model.failedImportCount, 0)
        center.post(name: UIScene.didActivateNotification, object: nil)
        XCTAssertFalse(model.unlocked)
        await initial.lock()

        let fresh = VaultEngine(root: library.root)
        let reopened = VaultModel(engine: fresh, deviceAccess: DeviceAccess(service: library.service), privacyNotifications: center)
        XCTAssertNil(reopened.photoProgress)
        let accepted = await reopened.enter(code: code)
        XCTAssertTrue(accepted)
        let queue = try XCTUnwrap(reopened.photoProgress)
        XCTAssertNil(reopened.photoImportIssue)
        XCTAssertFalse(reopened.photoReselectionRequired)
        XCTAssertNil(reopened.photoPickerForRetry(queue.id))
        XCTAssertFalse(reopened.hasFailedFileImports)
        XCTAssertEqual(reopened.failedImportCount, 2)
        XCTAssertEqual(queue.total, 3)
        XCTAssertEqual(queue.completed, 1)
        XCTAssertEqual(queue.remaining.map(\.assetID), ids.dropFirst().map(Optional.some))
        XCTAssertNil(reopened.photoImportReview)
        XCTAssertEqual(reopened.items.filter(\.visible).count, 2)
        reopened.continuePhotoImport(id: UUID())
        XCTAssertFalse(reopened.busy)
        reopened.continuePhotoImport(id: queue.id)
        try await waitUntilIdle(reopened)
        let review = try XCTUnwrap(reopened.photoImportReview)
        XCTAssertEqual(review.imported, 2, review.importError ?? "")
        XCTAssertEqual(review.requested, 2)
        XCTAssertFalse(review.originals.contains { $0.source.identifier == ids[0] })
        XCTAssertNil(reopened.photoProgress)
        XCTAssertEqual(reopened.items.filter(\.visible).count, 4)
        XCTAssertEqual(reopened.items.first(where: { $0.id == library.priorID })?.deletionProtected, true)
        for (index, data) in sources.enumerated() {
            let copies = reopened.items.filter { $0.name == "\(tag)-\(index).png" }
            XCTAssertEqual(copies.count, 1)
            let stored = try await fresh.contents(id: XCTUnwrap(copies.first).id)
            XCTAssertEqual(data, stored)
        }
        XCTAssertEqual(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).count, 3)
        let pending = try await fresh.pendingPhotoImport()
        XCTAssertNil(pending)
        reopened.lock()
        #else
        throw XCTSkip("Disposable simulator fixtures only.")
        #endif
    }
}
