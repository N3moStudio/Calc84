import XCTest
import Photos
import PhotosUI
#if canImport(_PhotosUI_SwiftUI)
import _PhotosUI_SwiftUI
#endif
import UIKit
import Security
import Combine
import CalcCore
@testable import Calc84

@MainActor
final class PhotoImportInterruptionTests: XCTestCase {
    private func waitUntilIdle(_ model: VaultModel) async throws {
        for _ in 0..<600 where model.busy { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(model.busy)
    }

    func testPhotoImportRecoversAfterDeactivationAndFreshLibraryUnlock() async throws {
        #if targetEnvironment(simulator)
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            XCTFail("The disposable media journey must grant Photos access before recovery testing.")
            return
        }
        let service = "studio.n3mo.calc84.photo-recovery-tests." + UUID().uuidString
        let access = DeviceAccess(service: service)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(query as CFDictionary)
            try? FileManager.default.removeItem(at: url)
        }
        let code = "275184"
        let initial = VaultEngine(root: url)
        _ = try await initial.create(password: VaultCode.generateRecovery())
        let prior = try await initial.add(data: Data([1, 2, 3]), name: "previous.txt", contentType: "public.plain-text")
        let priorID = try XCTUnwrap(prior.first?.id)
        _ = try await initial.setDeletionProtection(ids: [priorID], enabled: true)
        try await access.enroll(code: code, credential: initial.credential())
        await initial.lock()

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
        XCTAssertEqual(model.failedImportCount, 0)
        center.post(name: UIScene.didActivateNotification, object: nil)
        XCTAssertFalse(model.unlocked)
        await initial.lock()

        let fresh = VaultEngine(root: url)
        let reopened = VaultModel(engine: fresh, deviceAccess: DeviceAccess(service: service), privacyNotifications: center)
        XCTAssertNil(reopened.photoProgress)
        let accepted = await reopened.enter(code: code)
        XCTAssertTrue(accepted)
        let queue = try XCTUnwrap(reopened.photoProgress)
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
        XCTAssertEqual(reopened.items.first(where: { $0.id == priorID })?.deletionProtected, true)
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
