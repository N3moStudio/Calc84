import XCTest
import SwiftUI
import UIKit
import Security
import CalcCore
@testable import Calc84

#if targetEnvironment(simulator)
// The normal UI journey taps Delete and then cancels or confirms. This
// separate fixture presents that same review for a larger selection without
// sending gestures to the app or capturing another window.
@MainActor
private final class GalleryReviewRequest: ObservableObject {
    @Published var pending: LibraryDeletion?
}

private struct GalleryReview: ViewModifier {
    @ObservedObject var request: GalleryReviewRequest
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.libraryDeletionAlert($request.pending) {
                XCTFail("The review fixture must not approve a deletion")
            }
        } else { content }
    }
}
#endif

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
            _ = try await importPhoto(index, date: baseDate.addingTimeInterval(-Double(index) * 86_400))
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
            ("review-gallery-locks", .dark, .large),
            ("review-gallery-latest", .dark, .large),
            ("review-gallery-month", .dark, .large),
            ("review-gallery-years", .dark, .large),
            ("review-gallery-months", .dark, .large)
        ]
        for (name, theme, size) in states {
            let scrub = name == "review-gallery-month"
            let latest = name == "review-gallery-latest"
            let timeline: LibraryTimeline.Level = name == "review-gallery-years" ? .years :
                name == "review-gallery-months" ? .months : .all
            let history = latest || scrub || timeline != .all
            let locks = name == "review-gallery-locks"
            let review = GalleryReviewRequest()
            if locks {
                _ = try await importPhoto(33, date: baseDate.addingTimeInterval(-9))
                let protected = try Set([0, 1, 2].map { try XCTUnwrap(ids[$0]) })
                let both = try Set([2, 3].map { try XCTUnwrap(ids[$0]) })
                let partial = try XCTUnwrap(ids[4])
                vault.items = try await engine.setDeletionProtection(ids: protected, enabled: true)
                try await engine.setCloudPolicy(.init(blocked: [partial]), provider: .mega)
                vault.cloudPreferences = try await engine.setCloudLock(ids: both, enabled: true)
                originals = vault.items.filter(\.visible)
                XCTAssertEqual(originals.count, 10)
            }
            if latest {
                // Use full five-item rows from several years rather than making
                // every month end in the middle of a row.
                _ = try await engine.setDeletionProtection(ids: Set(originals.filter(\.isDeletionProtected).map(\.id)), enabled: false)
                for provider in CloudProvider.backupProviders {
                    try await engine.setCloudPolicy(.init(), provider: provider)
                }
                vault.cloudPreferences = try await engine.cloudPreferences()
                _ = try await engine.remove(id: XCTUnwrap(ids.removeValue(forKey: 33)))
                var expanded = [VaultItem]()
                for position in (0..<35).reversed() {
                    let index = position + (position >= 24 ? 10 : 9)
                    let date = try XCTUnwrap(Calendar.current.date(byAdding: .month,
                        value: -[1, 2, 3, 5, 8, 12, 18][position / 5], to: baseDate))
                    let capture = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: position % 5 * 3, to: date))
                    expanded = try await importPhoto(index, date: capture)
                }
                vault.items = expanded
                originals = vault.items.filter(\.visible)
                guard originals.count == 44 else { return XCTFail("Incomplete monthly gallery") }
            }
            defaults.set(theme.rawValue, forKey: Calc84Palette.themeKey)
            let initial = LibraryTimeline(level: timeline, compact: timeline != .all)
            let content = LibraryView(close: { XCTFail("Unexpected library dismissal") }, timeline: initial)
                .modifier(GalleryReview(request: review, enabled: locks))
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
            // The sample JPEGs are colorful. Empty tile placeholders and the
            // date labels are gray. Check the rendered window, not just its index.
            func highlightsLoaded() -> Bool {
                let width = 44, height = 96
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let bounds = CGRect(x: 0, y: 0, width: width, height: height)
                let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { context in
                    context.cgContext.scaleBy(x: bounds.width / window.bounds.width, y: bounds.height / window.bounds.height)
                    _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                guard let cg = image.cgImage,
                      let buffer = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                      let data = buffer.data?.assumingMemoryBound(to: UInt8.self) else { return false }
                buffer.draw(cg, in: bounds)
                var color = 0
                for i in stride(from: 0, to: width * height * 4, by: 4) {
                    let r = data[i], g = data[i + 1], b = data[i + 2]
                    if max(r, g, b) - min(r, g, b) > 16 { color += 1 }
                }
                return color > width * height / 5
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
                if timeline != .all {
                    let groups = LibraryPresentation.sections(originals, source: .captured, newestFirst: false)
                    let index = LibraryHighlights(sections: groups, source: .captured) { _ in true }
                    guard index.years.count == 3, index.months.count == 8,
                          index.months.allSatisfy({ month in
                              month.others.count == 3 && ([month.cover] + month.others).allSatisfy {
                                  $0.id != hiddenID && vault.permitsOverview($0.id, generation: vault.generation)
                              }
                          }) else { return ("Unsafe or incomplete highlights", #line) }
                    guard highlightsLoaded() else { return ("Highlight covers did not render", #line) }
                    return nil
                }
                guard let grid = gallery(in: host.view) else { return ("No visible gallery", #line) }
                if size.isAccessibilitySize && grid.traitCollection.preferredContentSizeCategory != size.nativeCategory {
                    return ("Grid did not inherit accessibility XXXL", #line)
                }
                let cells = grid.visibleCells.compactMap { $0 as? MemoryCell }
                guard let top = cells.map({ $0.frame.minY }).min() else { return ("No visible cells", #line) }
                guard cells.count >= (size.isAccessibilitySize ? 2 : history ? 6 : originals.count) else {
                    return ("Too few gallery cells", #line)
                }
                if !history {
                    let columns = cells.filter { abs($0.frame.minY - top) < 1 }.count
                    guard columns == (size.isAccessibilitySize ? 2 : 5) else {
                        return ("Wrong gallery column count", #line)
                    }
                }
                guard cells.allSatisfy({ abs($0.frame.width - $0.frame.height) < 2 && $0.frame.width >= 44 }) else {
                    return ("Unexpected square tile geometry", #line)
                }
                if latest {
                    let end = grid.contentSize.height - grid.bounds.height + grid.contentInset.bottom
                    guard grid.numberOfSections == 8, end > 0, abs(grid.contentOffset.y - end) < 1,
                          let newest = cells.first(where: { $0.itemID == ids[0] }),
                          window.bounds.maxY - newest.convert(newest.bounds, to: window).maxY >= 94
                    else { return ("Newest photo is not clear of the dock", #line) }
                }
                if scrub {
                    let siblings = grid.superview?.subviews ?? []
                    guard grid.numberOfSections == 8, grid.contentOffset.y > 0,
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
            } while consecutive < (timeline == .all ? 4 : 12) && ContinuousClock.now < deadline
            guard consecutive == (timeline == .all ? 4 : 12) else {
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
            if locks {
                try await captureProtectionReview(grid: XCTUnwrap(gallery(in: host.view)), window: window,
                    request: review, vault: vault, originals: originals, ids: ids)
            }
        }
        try await captureGalleryViewers(sheet: sheet, scene: scene, root: root, vault: vault, ids: ids)
        #else
        throw XCTSkip("The synthetic gallery is simulator-only.")
        #endif
    }

    #if targetEnvironment(simulator)
    private func captureProtectionReview(grid: UICollectionView, window: UIWindow, request: GalleryReviewRequest,
                                         vault: VaultModel, originals: [VaultItem], ids: [Int: UUID]) async throws {
        let controller = try XCTUnwrap(grid.dataSource as? MemoryGridController)
        let host = try XCTUnwrap(window.rootViewController)
        func cells() -> [MemoryCell] { grid.visibleCells.compactMap { $0 as? MemoryCell } }
        func tile(_ index: Int) throws -> MemoryCell {
            let id = try XCTUnwrap(ids[index])
            return try XCTUnwrap(cells().first { $0.itemID == id })
        }
        let first = try tile(0)
        XCTAssertTrue(first.accessibilityLabel?.contains("Photo Lock") == true)
        XCTAssertTrue(try tile(1).transitionView is HiddenCoverView)
        XCTAssertEqual(try tile(1).accessibilityLabel, "Hidden photo")
        XCTAssertTrue(try tile(2).accessibilityLabel?.contains("Photo Lock") == true)
        for index in [2, 3] { XCTAssertTrue(try tile(index).accessibilityValue?.contains("Cloud Lock") == true) }
        XCTAssertEqual(try tile(4).accessibilityValue, "Never upload to MEGA")

        func settle(_ condition: () -> Bool, line: UInt = #line) async throws {
            let limit = ContinuousClock.now.advanced(by: .seconds(8))
            var stable = 0
            repeat {
                try await Task.sleep(for: .milliseconds(100))
                window.layoutIfNeeded()
                stable = condition() ? stable + 1 : 0
            } while stable < 4 && ContinuousClock.now < limit
            _ = try XCTUnwrap(stable == 4 ? stable : nil, "Gallery review did not settle", line: line)
        }
        func selection() -> Set<UUID> {
            Set(cells().filter { $0.accessibilityTraits.contains(.selected) }.compactMap(\.itemID))
        }
        let action = try XCTUnwrap(first.accessibilityCustomActions?.first { $0.name == "Select Snap" })
        let start = try XCTUnwrap(action.actionHandler)
        let initial = try XCTUnwrap(first.itemID)
        XCTAssertTrue(start(action))
        try await settle { selection() == [initial] }
        for id in originals.map(\.id) where id != initial {
            let cell = try XCTUnwrap(cells().first { $0.itemID == id })
            let path = try XCTUnwrap(grid.indexPath(for: cell))
            controller.collectionView(grid, didSelectItemAt: path)
            try await settle { selection().contains(id) }
        }
        let all = Set(originals.map(\.id))
        try await settle { selection() == all }
        func capture(_ name: String) throws {
            guard vault.unlocked, !vault.busy, vault.message == nil,
                  vault.items.filter(\.visible) == originals, host.view.window === window,
                  selection() == all, all.count == 10, try tile(1).transitionView is HiddenCoverView else {
                return XCTFail("Unexpected mixed selection before capture")
            }
            var drawn = false
            let png = UIGraphicsImageRenderer(bounds: window.bounds).pngData { _ in
                drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard drawn else { return XCTFail("Could not render the selection window") }
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertNil(host.presentedViewController)
        try capture("review-gallery-selection")
        let selected = selection()
        let plan = LibraryDeletion(items: originals.filter { selected.contains($0.id) },
                                   generation: vault.generation, permanently: false)
        XCTAssertEqual(plan.title, "Delete 7 of 10?")
        XCTAssertEqual(plan.reviewAction, "Review 3 Locked")
        XCTAssertEqual(plan.confirmAction, "Move 7 to Recently Deleted")
        XCTAssertTrue(plan.matches(vault.items, session: vault.generation))
        request.pending = plan
        try await settle {
            guard let sheet = host.presentedViewController else { return false }
            return !sheet.isBeingPresented && sheet.viewIfLoaded?.window === window
        }
        try capture("review-gallery-delete")
        request.pending = nil
        try await settle { host.presentedViewController == nil && selection() == all }
    }
    #endif
}
