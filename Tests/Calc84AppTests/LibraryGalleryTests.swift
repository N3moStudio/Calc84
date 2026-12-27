import XCTest
import SwiftUI
import UIKit
import Security
import CalcCore
@testable import Calc84

@MainActor
final class LibraryGalleryTests: XCTestCase {
    func testLibraryGallery() async throws {
        #if targetEnvironment(simulator)
        let resource = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Scenery", withExtension: "jpg"))
        let sheet = try XCTUnwrap(UIImage(contentsOfFile: resource.path)?.cgImage)
        let side = min(sheet.width, sheet.height) / 3
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let engine = VaultEngine(root: root.appendingPathComponent("Library"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let vault = VaultModel(engine: engine)
        defer { vault.lock() }

        // Keep the same row order for captured and imported date sorting.
        var ids: [Int: UUID] = [:]
        var thumbnails = Set<Data>()
        for index in (0..<9).reversed() {
            let tile = CGRect(x: index % 3 * sheet.width / 3, y: index / 3 * sheet.height / 3,
                              width: side, height: side)
            let image = UIImage(cgImage: try XCTUnwrap(sheet.cropping(to: tile)))
            let original = try XCTUnwrap(image.jpegData(compressionQuality: 0.95))
            let file = root.appendingPathComponent("Scenery-\(index).jpg")
            try original.write(to: file)
            let preview = await MediaBridge.thumbnail(file, type: "public.jpeg")
            let thumbnail = try XCTUnwrap(preview)
            guard thumbnails.insert(thumbnail).inserted else { return XCTFail("Repeated gallery tile") }
            let date = Date(timeIntervalSince1970: 1_781_265_600 - Double(index))
            let records = try await engine.add(file: file, name: file.lastPathComponent, contentType: "public.jpeg",
                                               details: .init(captured: date), thumbnail: thumbnail)
            try files.removeItem(at: file)
            let photo = try XCTUnwrap(records.first { $0.visible && $0.name == file.lastPathComponent })
            let previewID = try XCTUnwrap(photo.thumbnailID)
            let saved = try await engine.contents(id: previewID)
            guard saved == thumbnail else { return XCTFail("Stored gallery thumbnail changed") }
            ids[index] = photo.id
            if index == 0 || index == 7 { _ = try await engine.update(id: photo.id, favorite: true) }
        }
        let hiddenID = try XCTUnwrap(ids[1])
        vault.items = try await engine.setPreviewHidden(ids: [hiddenID], enabled: true)
        vault.unlocked = true
        let originals = vault.items.filter(\.visible)
        guard originals.count == 9, originals.filter({ $0.favorite == true }).count == 2,
              originals.filter(\.isPreviewHidden).map(\.id) == [hiddenID] else {
            return XCTFail("Incomplete gallery library")
        }

        // The legacy shared-backup model has a fixed location. Require an empty
        // simulator inbox before creating it. Stage no files in the app inbox.
        let support = try XCTUnwrap(files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
        if files.fileExists(atPath: support.path) {
            for folder in try files.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)
                where folder.lastPathComponent.hasSuffix("IncomingBackup") {
                guard try files.contentsOfDirectory(atPath: folder.path).isEmpty else {
                    return XCTFail("Gallery requires an empty backup inbox")
                }
            }
        }
        let shared = SharedBackupModel()
        let suite = "studio.n3mo.calc84.gallery-test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let sharedFiles = SharedFilesModel(inboxRoot: root.appendingPathComponent("Inbox"), keychainService: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: suite, kSecAttrAccount as String: "inbox"]
            SecItemDelete(query as CFDictionary)
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let states: [(String, Calc84Theme, DynamicTypeSize)] = [
            ("review-gallery-bloom", .bloom, .large),
            ("review-gallery-afterhours", .afterhours, .large),
            ("review-gallery-accessibility", .afterhours, .accessibility5)
        ]
        for (name, theme, size) in states {
            defaults.set(theme.rawValue, forKey: Calc84Palette.themeKey)
            let content = LibraryView(close: { XCTFail("Unexpected library dismissal") })
                .environmentObject(vault).environmentObject(vault.cloud)
                .environmentObject(shared).environmentObject(sharedFiles)
                .modifier(AppearanceRoot())
                .defaultAppStorage(defaults)
                .environment(\.dynamicTypeSize, size)
            let host = UIHostingController(rootView: content)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true; window.rootViewController = nil }

            func gallery(in view: UIView) -> UICollectionView? {
                guard !view.isHidden, view.alpha > 0.01 else { return nil }
                if let grid = view as? UICollectionView, grid.dataSource is MemoryGridController,
                   grid.convert(grid.bounds, to: window).intersects(window.bounds) { return grid }
                for child in view.subviews {
                    if let grid = gallery(in: child) { return grid }
                }
                return nil
            }
            func loaded() -> Bool {
                guard let grid = gallery(in: host.view) else { return false }
                let cells = grid.visibleCells.compactMap { $0 as? MemoryCell }
                guard cells.count >= (size.isAccessibilitySize ? 2 : originals.count),
                      let top = cells.map({ $0.frame.minY }).min(),
                      cells.filter({ abs($0.frame.minY - top) < 1 }).count == (size.isAccessibilitySize ? 2 : 3),
                      cells.contains(where: { $0.itemID == hiddenID }) else { return false }
                return cells.allSatisfy { cell in
                    guard let id = cell.itemID, ids.values.contains(id), !cell.transitionView.isHidden,
                          !cell.transitionView.bounds.isEmpty else { return false }
                    if id == hiddenID {
                        guard let cover = cell.transitionView as? HiddenCoverView, cover.isOpaque,
                              cell.accessibilityLabel == "Hidden photo" else { return false }
                        let traits = cover.traitCollection
                        return cover.backgroundColor?.resolvedColor(with: traits) ==
                            Calc84Palette.ui(.surface, theme: theme).resolvedColor(with: traits)
                    }
                    return (cell.transitionView as? UIImageView)?.image != nil
                }
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            var consecutive = 0
            repeat {
                try await Task.sleep(for: .milliseconds(125))
                host.view.layoutIfNeeded()
                consecutive = loaded() ? consecutive + 1 : 0
            } while consecutive < 4 && ContinuousClock.now < deadline
            guard consecutive == 4, vault.unlocked, vault.message == nil, !vault.busy,
                  shared.entry == nil, shared.error == nil, !shared.working, !sharedFiles.hasPending,
                  host.presentedViewController == nil, window.bounds.height > window.bounds.width else {
                return XCTFail("No settled synthetic gallery for \(name)")
            }

            // Draw only this test's window. Never capture the host app or system UI.
            var drawn = false
            let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
                drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard drawn, loaded(), let raster = UIImage(data: png)?.cgImage,
                  CGFloat(raster.width) == window.bounds.width * window.screen.scale,
                  CGFloat(raster.height) == window.bounds.height * window.screen.scale else {
                return XCTFail("Incomplete gallery window for \(name)")
            }
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        #else
        throw XCTSkip("The synthetic gallery is simulator-only.")
        #endif
    }
}
