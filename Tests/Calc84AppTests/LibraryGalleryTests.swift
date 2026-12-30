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

        // Keep the same initial nine tiles for both capture and import sorting.
        var ids: [Int: UUID] = [:]
        var thumbnails = Set<Data>()
        @MainActor func importPhoto(_ index: Int, date: Date) async throws -> [VaultItem] {
            let position = index % 9
            let inset = CGFloat(index / 9 * side / 12)
            let tile = CGRect(x: position % 3 * sheet.width / 3, y: position / 3 * sheet.height / 3,
                              width: side, height: side).insetBy(dx: inset, dy: inset)
            let image = UIImage(cgImage: try XCTUnwrap(sheet.cropping(to: tile)))
            let original = try XCTUnwrap(image.jpegData(compressionQuality: 0.95))
            let file = root.appendingPathComponent("Scenery-\(index).jpg")
            try original.write(to: file)
            let preview = await MediaBridge.thumbnail(file, type: "public.jpeg")
            let thumbnail = try XCTUnwrap(preview)
            XCTAssertTrue(thumbnails.insert(thumbnail).inserted, "Repeated gallery tile")
            let records = try await engine.add(file: file, name: file.lastPathComponent, contentType: "public.jpeg",
                                               details: .init(captured: date), thumbnail: thumbnail)
            try files.removeItem(at: file)
            let photo = try XCTUnwrap(records.first { $0.visible && $0.name == file.lastPathComponent })
            let previewID = try XCTUnwrap(photo.thumbnailID)
            let saved = try await engine.contents(id: previewID)
            XCTAssertTrue(saved == thumbnail, "Stored gallery thumbnail changed")
            ids[index] = photo.id
            if index == 0 || index == 7 { return try await engine.update(id: photo.id, favorite: true) }
            return records
        }
        let baseDate = Date(timeIntervalSince1970: 1_781_265_600)
        for index in (0..<9).reversed() {
            _ = try await importPhoto(index, date: baseDate.addingTimeInterval(-Double(index)))
        }
        let hiddenID = try XCTUnwrap(ids[1])
        vault.items = try await engine.setPreviewHidden(ids: [hiddenID], enabled: true)
        vault.unlocked = true
        var originals = vault.items.filter(\.visible)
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
            ("review-gallery-light", .light, .large),
            ("review-gallery-dark", .dark, .large),
            ("review-gallery-accessibility", .dark, .accessibility5),
            ("review-gallery-month", .dark, .large)
        ]
        for (name, theme, size) in states {
            let scrub = name == "review-gallery-month"
            if scrub {
                // Only the final window needs a scrollable library. Import unique
                // close-ups in eight older months through the regular vault path.
                var expanded = [VaultItem]()
                for index in (9..<33).reversed() {
                    let date = try XCTUnwrap(Calendar.current.date(byAdding: .month,
                        value: -1 - (index - 9) / 3, to: baseDate))
                    expanded = try await importPhoto(index, date: date.addingTimeInterval(-Double(index)))
                }
                vault.items = expanded
                originals = vault.items.filter(\.visible)
                guard originals.count == 33 else { return XCTFail("Incomplete monthly gallery") }
            }
            defaults.set(theme.rawValue, forKey: Calc84Palette.themeKey)
            let content = LibraryView(close: { XCTFail("Unexpected library dismissal") })
                .environmentObject(vault).environmentObject(vault.cloud)
                .environmentObject(shared).environmentObject(sharedFiles)
                .modifier(AppearanceRoot())
                .defaultAppStorage(defaults)
                .environment(\.dynamicTypeSize, size)
            let host = UIHostingController(rootView: content)
            let window = UIWindow(windowScene: scene)
            // TabView, NavigationStack and the collection view cross UIKit
            // hosting boundaries. Give those roots the same original category
            // as SwiftUI before the first layout, without changing the device.
            window.traitOverrides.preferredContentSizeCategory = size.nativeCategory
            host.traitOverrides.preferredContentSizeCategory = size.nativeCategory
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
            // The filtered report preserves source lines. Keep each cause distinct.
            func issue() -> (reason: String, line: UInt)? {
                guard vault.unlocked, !vault.busy, vault.items.filter(\.visible) == originals else {
                    return ("Gallery library changed", #line)
                }
                guard vault.message == nil, vault.photoImportReview == nil, vault.fileImportReview == nil,
                      vault.pendingBackup == nil, host.presentedViewController == nil else {
                    return ("Unexpected modal state", #line)
                }
                guard shared.entry == nil, shared.error == nil, !shared.working, !sharedFiles.hasPending else {
                    return ("Unexpected incoming items", #line)
                }
                guard window.bounds.height > window.bounds.width, host.view.window === window else {
                    return ("Detached or nonportrait window", #line)
                }
                guard window.traitCollection.preferredContentSizeCategory == size.nativeCategory else {
                    return ("Wrong window text category", #line)
                }
                guard host.traitCollection.preferredContentSizeCategory == size.nativeCategory else {
                    return ("Wrong hosting controller text category", #line)
                }
                guard let grid = gallery(in: host.view) else { return ("No visible gallery", #line) }
                if size.isAccessibilitySize && grid.traitCollection.preferredContentSizeCategory != size.nativeCategory {
                    return ("Grid did not inherit accessibility XXXL", #line)
                }
                let cells = grid.visibleCells.compactMap { $0 as? MemoryCell }
                guard let top = cells.map({ $0.frame.minY }).min() else { return ("No visible cells", #line) }
                guard cells.count >= (size.isAccessibilitySize ? 2 : scrub ? 6 : originals.count) else {
                    return ("Too few gallery cells", #line)
                }
                if !scrub {
                    let columns = cells.filter { abs($0.frame.minY - top) < 1 }.count
                    guard columns == (size.isAccessibilitySize ? 2 : 5) else {
                        return ("Wrong gallery column count", #line)
                    }
                }
                guard cells.allSatisfy({ abs($0.frame.width - $0.frame.height) < 2 && $0.frame.width >= 44 }) else {
                    return ("Unexpected square tile geometry", #line)
                }
                if scrub {
                    let siblings = grid.superview?.subviews ?? []
                    guard grid.numberOfSections == 9, grid.contentOffset.y > 0,
                          let rail = siblings.compactMap({ $0 as? MonthScrubber }).first, !rail.isHidden,
                          let badge = siblings.first(where: { $0.accessibilityIdentifier == "library.monthBadge" }) as? UILabel,
                          badge.alpha == 1, badge.text != nil, badge.text == rail.accessibilityValue,
                          abs(badge.frame.midY - rail.thumbCenter) < 1,
                          grid.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader)
                            .contains(where: { $0.accessibilityLabel == badge.text }) else {
                        return ("Missing month or misplaced badge", #line)
                    }
                }
                let hiddenVisible = cells.contains(where: { $0.itemID == hiddenID })
                guard scrub || hiddenVisible else { return ("Hidden item offscreen", #line) }
                guard cells.filter({ $0.transitionView is HiddenCoverView }).count == (hiddenVisible ? 1 : 0) else {
                    return ("Unexpected cover count", #line)
                }
                for cell in cells {
                    guard let id = cell.itemID, ids.values.contains(id) else { return ("Unexpected cell", #line) }
                    guard !cell.transitionView.isHidden, !cell.transitionView.bounds.isEmpty else {
                        return ("Missing transition surface", #line)
                    }
                    if id == hiddenID {
                        guard let cover = cell.transitionView as? HiddenCoverView, cover.isOpaque,
                              cell.accessibilityLabel == "Hidden photo" else { return ("Invalid cover", #line) }
                        let traits = cover.traitCollection
                        guard cover.backgroundColor?.resolvedColor(with: traits) ==
                                Calc84Palette.ui(.surface, theme: theme).resolvedColor(with: traits) else {
                            return ("Wrong cover palette", #line)
                        }
                    } else if (cell.transitionView as? UIImageView)?.image == nil {
                        return ("Unloaded gallery thumbnail", #line)
                    }
                }
                return nil
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(12))
            var consecutive = 0
            var lastIssue: (reason: String, line: UInt)?
            repeat {
                try await Task.sleep(for: .milliseconds(125))
                window.layoutIfNeeded()
                host.view.layoutIfNeeded()
                if scrub, let grid = gallery(in: host.view),
                   let rail = grid.superview?.subviews.compactMap({ $0 as? MonthScrubber }).first {
                    rail.changed?(0.66)
                }
                if let problem = issue() {
                    lastIssue = problem
                    consecutive = 0
                } else { consecutive += 1 }
            } while consecutive < 4 && ContinuousClock.now < deadline
            guard consecutive == 4 else {
                if let lastIssue { return XCTFail("\(name) \(lastIssue.reason)", line: lastIssue.line) }
                return XCTFail("Gallery did not settle")
            }

            // Draw only this test's window. Never capture the host app or system UI.
            if let problem = issue() { return XCTFail(problem.reason, line: problem.line) }
            var drawn = false
            let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
                drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            if let problem = issue() { return XCTFail(problem.reason, line: problem.line) }
            guard drawn, let raster = UIImage(data: png)?.cgImage,
                  CGFloat(raster.width) == window.bounds.width * window.screen.scale,
                  CGFloat(raster.height) == window.bounds.height * window.screen.scale else {
                return XCTFail("Incomplete gallery window for \(name)")
            }
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        try await captureGalleryViewers(sheet: sheet, scene: scene, root: root, vault: vault, ids: ids)
        #else
        throw XCTSkip("The synthetic gallery is simulator-only.")
        #endif
    }
}
