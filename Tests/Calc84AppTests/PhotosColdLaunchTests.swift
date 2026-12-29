#if os(iOS) && targetEnvironment(simulator)
import XCTest
import CryptoKit
import Photos
import UIKit
import CalcCore
@testable import Calc84

/// Hosted checks on either side of a real process termination in XCUITest.
@MainActor
final class PhotosColdLaunchTests: XCTestCase {
    private struct Copy: Codable {
        let id: UUID
        let name: String
        let assetID: String
        let digest: Data
    }
    private struct Witness: Codable {
        let library: UUID
        let copies: [Copy]
    }
    private var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    private var witness: URL { support.appendingPathComponent("PhotosColdLaunch.json") }

    private func openLibrary() async throws -> (VaultEngine, UUID, [VaultItem]) {
        let env = ProcessInfo.processInfo.environment
        guard let device = env["CALC84_REVIEW_DEVICE"], UUID(uuidString: device) != nil,
              env["SIMULATOR_UDID"] == device, Bundle.main.bundleIdentifier == "studio.n3mo.calc84",
              PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
            throw MediaBridge.failure("Requires the authorized disposable Photos simulator.")
        }
        // Authenticate normally, but inspect the journal before VaultModel
        // could acknowledge and clear a completed selection during unlock.
        print("QA_COLD authorized")
        let engine = VaultEngine(root: support.appendingPathComponent("Calc84Library", isDirectory: true))
        let id = try await engine.identifier()
        guard let credential = try await DeviceAccess().unlock(code: "963852", id: id) else { throw VaultError.locked }
        let items = try await engine.unlock(credential: credential)
        guard try await engine.photoImportStatus(acknowledge: false) == nil else {
            throw MediaBridge.failure("Unexpected unfinished Photos selection.")
        }
        print("QA_COLD unlocked")
        return (engine, id, items.filter(\.visible))
    }

    private func original(_ resource: PHAssetResource) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try await PhotoResource.write(resource, to: url)
        return try Data(contentsOf: url)
    }

    private func seedCopy(_ item: VaultItem, in engine: VaultEngine) async throws -> Copy {
        let bytes = try await engine.contents(id: item.id)
        let hash = Data(SHA256.hash(data: bytes))
        // The picker can supply a temporary name. Match the actual seed by
        // bytes even if the stored name or simulator's original name changed.
        let known = hash.map { String(format: "%02x", $0) }.joined() ==
            "034ce3f386c5ed3e3360ab10d16e7acf13623fb8cc5f94b1debadaeb44088c5b" // Icons/Classic.png
        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        var matches = [String]()
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            guard let photo = PHAssetResource.assetResources(for: asset).first(where: { $0.type == .photo }),
                  photo.originalFilename == "Classic.png" || (known && asset.pixelWidth == 1024 && asset.pixelHeight == 1024)
            else { continue }
            if try await original(photo) == bytes { matches.append(asset.localIdentifier) }
        }
        guard matches.count == 1, let id = matches.first else { throw MediaBridge.failure("Missing unique Classic seed.") }
        return Copy(id: item.id, name: item.name, assetID: id, digest: hash)
    }

    func testStageRealPhotosForColdLaunch() async throws {
        let (engine, library, items) = try await openLibrary()
        guard !FileManager.default.fileExists(atPath: witness.path), items.count == 1,
              let prior = items.first, prior.deletedAt == nil else { throw VaultError.changed }
        let first = try await seedCopy(prior, in: engine)
        print("QA_COLD seed")
        let tag = "cold-" + UUID().uuidString
        let names = (0..<3).map { "\(tag)-\($0).png" }
        let images = [UIColor.red, .green, .blue].map { color in
            UIGraphicsImageRenderer(size: CGSize(width: 48, height: 48)).pngData { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
            }
        }
        try await PHPhotoLibrary.shared().performChanges {
            for index in images.indices {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = names[index]
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: images[index], options: options)
            }
        }
        let assets = PHAsset.fetchAssets(with: .image, options: nil)
        var created = [String: String]()
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            for resource in PHAssetResource.assetResources(for: asset) where names.contains(resource.originalFilename) {
                created[resource.originalFilename] = asset.localIdentifier
            }
        }
        let ids = try names.map { try XCTUnwrap(created[$0]) }
        guard Set(ids).count == 3 else { throw VaultError.changed }
        let queue = try await engine.startPhotoImport(ids)
        print("QA_COLD queued")
        let slots = queue.remaining
        guard queue.completed == 0, slots.map(\.assetID) == ids.map(Optional.some) else { throw VaultError.changed }
        let added = images.indices.map { index in
            Copy(id: slots[index].id, name: names[index], assetID: ids[index], digest: Data(SHA256.hash(data: images[index])))
        }
        try JSONEncoder().encode(Witness(library: library, copies: [first] + added))
            .write(to: witness, options: [.atomic, .completeFileProtection])
        await engine.lock()
    }

    func testVerifyRealPhotosAfterColdLaunch() async throws {
        let (engine, library, items) = try await openLibrary()
        let expected = try JSONDecoder().decode(Witness.self, from: Data(contentsOf: witness))
        let copies = expected.copies
        guard library == expected.library, copies.count == 4, items.count == 4,
              Set(copies.map(\.id)).count == 4, Set(copies.map(\.digest)).count == 4,
              Set(copies.map(\.assetID)).count == 4 else { throw VaultError.changed }
        let assets = MediaBridge.selectedAssets(copies.map(\.assetID))
        print("QA_COLD checking")
        for copy in copies {
            let item = try XCTUnwrap(items.first { $0.id == copy.id })
            XCTAssertTrue(item.name == copy.name && item.deletedAt == nil)
            let bytes = try await engine.contents(id: item.id)
            XCTAssertEqual(item.byteCount, bytes.count)
            XCTAssertTrue(Data(SHA256.hash(data: bytes)) == copy.digest)
            let asset = try XCTUnwrap(assets[copy.assetID])
            let photo = try XCTUnwrap(PHAssetResource.assetResources(for: asset).first { $0.type == .photo })
            let source = try await original(photo)
            XCTAssertTrue(source == bytes)
        }
        await engine.lock()
        try FileManager.default.removeItem(at: witness)
    }
}
#endif
