import XCTest
import UIKit
import SwiftUI
import CalcCore
@testable import Calc84

@MainActor
final class MemoryGridTests: XCTestCase {
    private func contrast(_ ink: UIColor, _ surface: UIColor, traits: UITraitCollection) -> Double {
        func luminance(_ color: UIColor) -> Double {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a))
            XCTAssertEqual(a, 1, accuracy: 0.001, "Foreground and background must be opaque")
            func linear(_ component: CGFloat) -> Double {
                let c = Double(component)
                return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
        let a = luminance(ink), b = luminance(surface)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testSelectionContrastSurvivesReuse() throws {
        let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: 110, height: 177))
        cell.clear()
        for theme in Calc84Theme.allCases {
            cell.setSelection(true, selecting: true, theme: theme)
            let badge = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UIImageView }
                .first { !$0.isHidden && $0.image != nil })
            let backing = try XCTUnwrap(badge.backgroundColor)
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                XCTAssertGreaterThanOrEqual(contrast(badge.tintColor, backing, traits: traits), 4.5, theme.rawValue)
            }
            XCTAssertTrue(cell.accessibilityTraits.contains(.selected))
            cell.setSelection(false, selecting: true, theme: theme)
            XCTAssertFalse(badge.isHidden)
            XCTAssertEqual(try XCTUnwrap(badge.backgroundColor).cgColor.alpha, 0.35, accuracy: 0.001)
            XCTAssertFalse(cell.accessibilityTraits.contains(.selected))
            cell.setSelection(true, selecting: true, theme: theme)
            cell.prepareForReuse()
            XCTAssertTrue(badge.isHidden)
            XCTAssertNil(badge.image)
            XCTAssertFalse(cell.accessibilityTraits.contains(.selected))
        }
    }

    func testCancelSelectionClearsTappedCellAndPreservesModelDrivenSelection() throws {
        let groups = sections(try [item(added: 2), item(added: 1)])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        var taps: [UUID] = []
        func model(_ selection: Set<UUID>, selecting: Bool) -> MemoryGrid {
            MemoryGrid(sections: groups, engine: engine, columns: 5, style: .photoLibrary, grouping: "Snaps",
                       selection: selection, selecting: selecting, busy: false, setSelection: { _ in },
                       identity: "library", open: { taps.append($0.id) }, action: { _, _ in })
        }
        let controller = MemoryGridController(model([], selecting: true), typeSize: .large)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { controller.tearDown(); window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let grid = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let first = IndexPath(item: 0, section: 0)
        let second = IndexPath(item: 1, section: 0)
        let cell = try XCTUnwrap(grid.cellForItem(at: first))
        let other = try XCTUnwrap(grid.cellForItem(at: second))
        let ids = groups[0].items.map(\.id)
        func tap(_ path: IndexPath) {
            // Programmatic selection sets UIKit's state without calling the delegate.
            grid.selectItem(at: path, animated: false, scrollPosition: [])
            XCTAssertTrue(grid.indexPathsForSelectedItems?.contains(path) == true)
            controller.collectionView(grid, didSelectItemAt: path)
        }
        tap(first)
        controller.update(model([ids[0]], selecting: true), typeSize: .large)
        XCTAssertTrue(cell.accessibilityTraits.contains(.selected))
        controller.update(model([], selecting: false), typeSize: .large)
        XCTAssertTrue((grid.indexPathsForSelectedItems ?? []).isEmpty)
        XCTAssertFalse(cell.isSelected)
        XCTAssertFalse(cell.accessibilityTraits.contains(.selected))
        XCTAssertEqual(cell.accessibilityHint, "Double-tap to open.")

        // A long press selects the first tile through the model. Tapping the
        // second must preserve both marks until selection is cancelled.
        controller.update(model([ids[0]], selecting: true), typeSize: .large)
        tap(second)
        controller.update(model(Set(ids), selecting: true), typeSize: .large)
        XCTAssertTrue(cell.accessibilityTraits.contains(.selected))
        XCTAssertTrue(other.accessibilityTraits.contains(.selected))
        controller.update(model([], selecting: false), typeSize: .large)
        XCTAssertFalse(cell.accessibilityTraits.contains(.selected))
        XCTAssertFalse(other.accessibilityTraits.contains(.selected))
        tap(first)
        XCTAssertEqual(taps, [ids[0], ids[1], ids[0]])
        XCTAssertFalse(cell.isSelected)
        XCTAssertFalse(cell.accessibilityTraits.contains(.selected))
    }

    func testLibrarySearchPromptContrast() throws {
        let scope = "Search names, albums, tags or text"
        for theme in Calc84Theme.allCases {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                let ink = Calc84Palette.ui(.muted, theme: theme)
                let surface = Calc84Palette.ui(.surface, theme: theme)
                XCTAssertGreaterThanOrEqual(contrast(ink, surface, traits: traits), 4.5, theme.rawValue)
                for large in [false, true] {
                    // Check the actual prompt against the expected ink. A default
                    // inherited foreground would disappear on this backdrop.
                    let prompt = LibraryView.searchPrompt(scope: scope, largeText: large, theme: theme)
                    @MainActor func render(_ text: Text) throws -> Data {
                        let sample = text.font(.body).fixedSize()
                            .foregroundStyle(Color(uiColor: surface)).background(Color(uiColor: surface))
                            .environment(\.colorScheme, style == .dark ? .dark : .light)
                        return try XCTUnwrap(ImageRenderer(content: sample).uiImage?.pngData())
                    }
                    let expected: Text = Text(large ? "Search" : scope).foregroundColor(Color(uiColor: ink))
                    XCTAssertEqual(try render(prompt), try render(expected), theme.rawValue)
                }
            }
        }
    }

    func testImportInsertsIntoExistingMonthAndAddsNewMonth() throws {
        let oldest = try item(added: 0)
        let newest = try item(added: 20)
        let between = try item(added: 10)
        let nextMonth = try item(added: 40 * 86400)
        let before = sections([oldest, newest])
        let after = sections([oldest, newest, between, nextMonth])

        let update = try XCTUnwrap(MemoryGridInsertions(from: before, to: after))
        XCTAssertEqual(update.sections, IndexSet(integer: 0))
        XCTAssertEqual(update.items, [IndexPath(item: 1, section: 1)])
    }

    private func photo(_ day: Double, hidden: Bool = false) throws -> VaultItem {
        var values: [String: Any] = ["id": UUID().uuidString, "name": "Sample.jpg",
                                     "contentType": "public.jpeg", "byteCount": 12, "added": day * 86_400]
        if hidden { values["previewHidden"] = true }
        return try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: values))
    }

    func testOverviewDatesExcludeHiddenMonthsAndCountsWithoutReordering() throws {
        let hiddenYear = try photo(400, hidden: true)
        let hiddenMonth = try photo(100, hidden: true)
        let ordinary = try photo(50)
        let covered = try photo(18, hidden: true)
        let visible = try photo(15)
        let ordered = [hiddenYear, hiddenMonth, ordinary, covered, visible]
        let groups = sections(ordered)
        let months = groups.compactMap(LibraryOverviewMonth.init)
        XCTAssertEqual(months.map(\.id), groups.suffix(2).map(\.id))
        XCTAssertEqual(months.map(\.count), [1, 1])
        XCTAssertEqual(months.map(\.countLabel), ["1 item", "\(1.formatted()) visible"])
        XCTAssertTrue(sections([covered, hiddenYear]).compactMap(LibraryOverviewMonth.init).isEmpty)
        XCTAssertNil(LibraryOverviewMonth(try XCTUnwrap(groups.first)))
        let mixed = try XCTUnwrap(groups.last)
        XCTAssertEqual(LibraryOverviewMonth(mixed)?.count, 1)
        let expected = mixed.date.formatted(.dateTime.month(.wide).year())
        XCTAssertEqual(LibraryOverviewMonth.scrubberLabel(mixed, item: 1), expected)
        XCTAssertEqual(LibraryOverviewMonth.scrubberLabel(mixed, item: 0), "Hidden")
        XCTAssertNil(LibraryOverviewMonth.scrubberLabel(mixed, item: 2))
        XCTAssertNil(LibraryOverviewMonth.headerDate(groups[0]) { _ in true })
        XCTAssertEqual(LibraryOverviewMonth.headerDate(mixed) { $0 == visible.id }, mixed.date)
        XCTAssertNil(LibraryOverviewMonth.headerDate(mixed) { _ in false })
        XCTAssertEqual(groups.flatMap(\.items), ordered)
    }

    func testPhotoLibraryUsesRequestedSquareColumnsAndFullWidthRows() throws {
        let records = try (0..<12).map { try item(added: 86_400 + Double($0)) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        for columns in [5, 3, 2] {
            let model = MemoryGrid(sections: sections(records), engine: VaultEngine(root: root), columns: columns,
                                   style: .photoLibrary, grouping: "Snaps", selection: [], selecting: false, busy: false,
                                   setSelection: { _ in }, identity: "library", open: { _ in }, action: { _, _ in })
            let controller = MemoryGridController(model, typeSize: columns == 2 ? .accessibility3 : .large)
            window.rootViewController = controller
            window.isHidden = false
            defer { controller.tearDown(); window.isHidden = true; window.rootViewController = nil }
            window.layoutIfNeeded()
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            let grid = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
            let top = try XCTUnwrap(grid.visibleCells.map { $0.frame.minY }.min())
            let row = grid.visibleCells.filter { abs($0.frame.minY - top) < 1 }.sorted { $0.frame.minX < $1.frame.minX }
            XCTAssertEqual(row.count, columns)
            XCTAssertEqual(try XCTUnwrap(row.first).frame.minX, 0, accuracy: 1)
            XCTAssertEqual(try XCTUnwrap(row.last).frame.maxX, grid.bounds.width, accuracy: 1)
            for (index, cell) in row.enumerated() {
                XCTAssertEqual(cell.frame.height, cell.frame.width, accuracy: 1)
                XCTAssertEqual(cell.contentView.layer.cornerRadius, 3)
                if index > 0 { XCTAssertEqual(cell.frame.minX - row[index - 1].frame.maxX, 2, accuracy: 1) }
            }
            let month = try XCTUnwrap(grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader,
                                                            at: IndexPath(item: 0, section: 0)))
            let label = try XCTUnwrap(month.subviews.compactMap { $0 as? UILabel }.first { $0.text != nil })
            XCTAssertEqual(label.frame.minX, 16, accuracy: 1)
            XCTAssertEqual(label.frame.maxX, grid.bounds.width - 16, accuracy: 1)
        }
    }

    func testTwoRetainedRowsRestoreEveryHiddenCoverBeforeDisplayAndAfterScrolling() throws {
        let records = try (0..<66).map { try photo(1 + Double($0) / 100, hidden: true) }
        let groups = sections(records)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = VaultModel(engine: VaultEngine(root: root))
        vault.items = records; vault.unlocked = true
        let model = MemoryGrid(sections: groups, engine: vault.engine, columns: 3, style: .photoLibrary,
                               grouping: "Snaps", selection: [groups[0].items[4].id], selecting: true,
                               busy: false, setSelection: { _ in }, identity: "hidden",
                               open: { _ in }, action: { _, _ in }, viewerVault: vault)
        let controller = MemoryGridController(model, typeSize: .large)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { controller.tearDown(); window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let grid = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        func checkCover(_ cell: MemoryCell, at path: IndexPath) throws {
            let id = groups[path.section].items[path.item].id
            XCTAssertEqual(cell.itemID, id)
            XCTAssertEqual(cell.accessibilityLabel, "Hidden photo")
            XCTAssertEqual(cell.accessibilityTraits.contains(.selected), model.selection.contains(id))
            let cover = try XCTUnwrap(cell.transitionView as? HiddenCoverView)
            XCTAssertFalse(cover.isHidden)
            XCTAssertTrue(cover.isOpaque)
            XCTAssertFalse(cover.bounds.isEmpty)
            XCTAssertEqual(cover.frame, cell.contentView.bounds)
            let glyph = try XCTUnwrap(cover.subviews.compactMap { $0 as? UIImageView }.first)
            XCTAssertNotNil(glyph.image)
            XCTAssertFalse(glyph.bounds.isEmpty)
        }
        // Reproduce UIKit retaining the middle two rows. No prepareForReuse,
        // dequeue, second data-source call or run-loop turn between callbacks.
        let paths = (3..<9).map { IndexPath(item: $0, section: 0) }
        let cells = try paths.map { try XCTUnwrap(grid.cellForItem(at: $0) as? MemoryCell) }
        for (path, cell) in zip(paths, cells) {
            controller.collectionView(grid, didEndDisplaying: cell, forItemAt: path)
            XCTAssertNil(cell.itemID)
            XCTAssertNil(cell.accessibilityLabel)
            XCTAssertTrue(cell.transitionView is HiddenCoverView)
        }
        for (path, cell) in zip(paths, cells) {
            controller.collectionView(grid, willDisplay: cell, forItemAt: path)
            try checkCover(cell, at: path)
        }
        for row in [60, 18, 0, 39, 0] {
            grid.scrollToItem(at: IndexPath(item: row, section: 0), at: .top, animated: false)
            grid.layoutIfNeeded()
            XCTAssertFalse(grid.indexPathsForVisibleItems.isEmpty)
            for path in grid.indexPathsForVisibleItems {
                try checkCover(XCTUnwrap(grid.cellForItem(at: path) as? MemoryCell), at: path)
            }
        }
    }

    func testPreparedCellRetainsValidPixelsButCannotResurrectAfterInterruption() throws {
        let records = try [item(added: 2), photo(0, hidden: true)]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = VaultModel(engine: VaultEngine(root: root))
        vault.items = records; vault.unlocked = true
        let model = MemoryGrid(sections: sections(records), engine: vault.engine, columns: 5, style: .photoLibrary,
                               grouping: "Snaps", selection: [], selecting: false, busy: false,
                               setSelection: { _ in }, identity: "library", open: { _ in }, action: { _, _ in },
                               viewerVault: vault, documentSession: vault.generation)
        let controller = MemoryGridController(model, typeSize: .large)
        defer { controller.tearDown() }
        let grid = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: 80, height: 80))
        let first = IndexPath(item: 0, section: 0)
        let hidden = IndexPath(item: 1, section: 0)
        controller.collectionView(grid, willDisplay: cell, forItemAt: first)
        let image = try XCTUnwrap(UIImage(systemName: "photo"))
        cell.prepareTransition(image)
        let preview = try XCTUnwrap(cell.transitionView as? UIImageView)
        let prepared = try XCTUnwrap(preview.image)
        controller.collectionView(grid, willDisplay: cell, forItemAt: first)
        XCTAssertTrue(preview.image === prepared)
        controller.collectionView(grid, willDisplay: cell, forItemAt: hidden)
        XCTAssertNil(preview.image)
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        controller.collectionView(grid, willDisplay: cell, forItemAt: first)
        cell.prepareTransition(image)
        XCTAssertFalse(grid.visibleCells.contains(cell))
        vault.lock()
        XCTAssertNil(preview.image)
        XCTAssertNil(cell.itemID)
        XCTAssertNil(cell.accessibilityLabel)
        controller.collectionView(grid, willDisplay: cell, forItemAt: first)
        XCTAssertNil(cell.itemID)
        XCTAssertNil(cell.accessibilityHint)
    }

    func testAlbumCoverScrollsUpdatesAndRetiresOnPrivacyChanges() throws {
        let records = try (0..<36).map { try item(added: 86_400 + Double($0)) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = VaultModel(engine: VaultEngine(root: root))
        vault.items = records; vault.unlocked = true
        let groups = sections(records)
        var model = MemoryGrid(sections: groups, engine: vault.engine, columns: 3, style: .photoLibrary,
                               grouping: "Snaps", selection: [], selecting: false, busy: false, setSelection: { _ in },
                               identity: "album", open: { _ in }, action: { _, _ in }, viewerVault: vault,
                               albumCover: .init(name: "Coast", count: records.count, tiles: [records[0]]))
        let controller = MemoryGridController(model, typeSize: .large)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { controller.tearDown(); window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        let grid = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        let start = IndexPath(item: 0, section: 0)
        let header = try XCTUnwrap(grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: start))
        func cover() -> UIView? { header.subviews.first { $0.accessibilityIdentifier == "library.albumCover" } }
        let banner = try XCTUnwrap(cover())
        let month = try XCTUnwrap(header.subviews.compactMap { $0 as? UILabel }.first { $0.text != nil })
        XCTAssertTrue(header.accessibilityLabel?.contains("Coast, 36 Snaps") == true)
        XCTAssertEqual(banner.frame.width, grid.bounds.width, accuracy: 1)
        XCTAssertGreaterThan(banner.frame.height, 160)
        XCTAssertEqual(banner.frame.maxY, month.frame.minY, accuracy: 1)
        grid.setContentOffset(CGPoint(x: 0, y: 60), animated: false)
        grid.layoutIfNeeded()
        XCTAssertLessThan(header.convert(header.bounds, to: controller.view).minY, -50)
        grid.setContentOffset(.zero, animated: false)
        grid.layoutIfNeeded()

        // Cover updates do not need a change in the underlying grid revision.
        model.albumCover = .init(name: "Garden", count: records.count, tiles: Array(records.prefix(4)))
        controller.update(model, typeSize: .large)
        XCTAssertTrue(header.accessibilityLabel?.contains("Garden") == true)
        XCTAssertNil(banner.superview)
        XCTAssertNotNil(cover())
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(records[0])) as? [String: Any])
        fields["previewHidden"] = true
        let hidden = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: fields))
        vault.items = [hidden] + records.dropFirst()
        XCTAssertNil(cover())
        XCTAssertNil(header.accessibilityLabel)
        model.albumCover = .init(name: "Garden", count: records.count, tiles: [hidden])
        controller.update(model, typeSize: .large)
        XCTAssertNotNil(cover())
        XCTAssertFalse(header.accessibilityLabel?.contains(hidden.name) == true)
        vault.lock()
        XCTAssertNil(cover())
        XCTAssertNil(header.accessibilityLabel)
    }

    func testChronologicalGridStartsAtLatestAndPreservesBrowsingAndFocus() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        var snaps = try (1...120).map { try item(added: Double($0)) }
        func snapshot(_ originals: [VaultItem], key: String = "All", reverse: Bool = false,
                      focus: LibraryTimeline.Focus? = nil) -> MemoryGrid {
            MemoryGrid(sections: sections(originals, newestFirst: reverse), engine: engine, columns: 5,
                       style: .photoLibrary, grouping: "Snaps", selection: [], selecting: false, busy: false,
                       setSelection: { _ in }, identity: key, open: { _ in }, action: { _, _ in },
                       newestAtBottom: !reverse, floatingDock: true, focus: focus)
        }
        for initiallyEmpty in [true, false] {
            let controller = MemoryGridController(snapshot(initiallyEmpty ? [] : snaps), typeSize: .large)
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = controller
            window.isHidden = false
            defer { controller.tearDown(); window.isHidden = true; window.rootViewController = nil }
            window.layoutIfNeeded()
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            let grid = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
            func end() -> CGFloat { grid.contentSize.height - grid.bounds.height + grid.contentInset.bottom }
            func expectLatest(line: UInt = #line) throws {
                grid.layoutIfNeeded()
                XCTAssertGreaterThan(end(), 0, line: line)
                XCTAssertEqual(grid.contentOffset.y, end(), accuracy: 1, line: line)
                let cell = try XCTUnwrap(grid.visibleCells.compactMap { $0 as? MemoryCell }.first { $0.itemID == snaps.last?.id })
                let bottom = cell.convert(cell.bounds, to: window).maxY
                XCTAssertGreaterThanOrEqual(window.bounds.height - bottom, 94, line: line)
            }
            if initiallyEmpty { controller.update(snapshot(snaps), typeSize: .large) }
            try expectLatest()
            snaps.append(try item(added: Double(snaps.count + 1)))
            controller.update(snapshot(snaps), typeSize: .large)
            try expectLatest()

            let previous = end() / 3
            grid.setContentOffset(CGPoint(x: 0, y: previous), animated: false)
            grid.layoutIfNeeded()
            snaps.append(try item(added: Double(snaps.count + 1)))
            controller.update(snapshot(snaps), typeSize: .large)
            XCTAssertEqual(grid.contentOffset.y, previous, accuracy: 1)
            let target = LibraryTimeline.Focus(item: snaps[75].id)
            let focused = snapshot(snaps, focus: target)
            controller.update(focused, typeSize: .large)
            XCTAssertTrue(grid.indexPathsForVisibleItems.contains(IndexPath(item: 75, section: 0)))
            grid.setContentOffset(.zero, animated: false)
            controller.update(focused, typeSize: .large)
            XCTAssertEqual(grid.contentOffset.y, 0, accuracy: 1, "A prior day tap must not override the user's next scroll")
            controller.update(snapshot(snaps, key: "Photos"), typeSize: .large)
            try expectLatest()
            controller.update(snapshot(snaps, key: "Photos", reverse: true), typeSize: .large)
            XCTAssertEqual(grid.contentOffset.y, 0, accuracy: 1)
            controller.update(snapshot(snaps, key: "Photos"), typeSize: .large)
            try expectLatest()
        }
    }

    func testDockOnlyMinimizesWhenScrollingAwayFromLatestAndCanExpandInPlace() {
        for bottom in [true, false] {
            var motion = LibraryDockMotion()
            func y(_ distance: CGFloat) -> CGFloat { bottom ? 900 - distance : distance }
            func scroll(_ distance: CGFloat, compact: Bool) -> Bool? {
                motion.update(offset: y(distance), end: 900, newestAtBottom: bottom, compact: compact)
            }
            motion.begin(at: y(0))
            XCTAssertNil(scroll(8, compact: false))
            XCTAssertEqual(scroll(19, compact: false), true)
            XCTAssertNil(scroll(80, compact: true))
            motion.begin(at: y(80))
            XCTAssertNil(scroll(80, compact: false))
            XCTAssertNil(scroll(69, compact: false))
            XCTAssertEqual(scroll(88, compact: false), true)
            XCTAssertNil(scroll(8, compact: true))
            XCTAssertEqual(scroll(5, compact: true), false)
        }
        var timeline = LibraryTimeline()
        XCTAssertEqual(LibraryTimeline.Level.allCases.map(\.rawValue), ["Years", "Months", "All"])
        XCTAssertFalse(timeline.compact)
        XCTAssertEqual(timeline.level, .all)
        let date = Date(), id = UUID()
        timeline.show(.years)
        XCTAssertTrue(timeline.compact)
        timeline.show(.months, month: date)
        XCTAssertEqual(timeline.month, date)
        timeline.show(.all, item: id)
        XCTAssertEqual(timeline.focus?.item, id)
        let request = timeline.focus?.request
        timeline.show(.all, item: id)
        XCTAssertNotEqual(timeline.focus?.request, request)
    }

    func testMonthScrubberTracksDatesAndClearsForPrivacy() async throws {
        var dates = (0..<8).map { Double($0) * 40 * 86_400 }
        dates.append(contentsOf: (1...30).map { Double($0) })
        let groups = sections(try dates.map { try item(added: $0) })
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var leading: [Int] = []
        let model = MemoryGrid(sections: groups, engine: VaultEngine(root: root), columns: 3, style: .clearGlass,
                               grouping: "Snaps", selection: [], selecting: false, busy: false,
                               setSelection: { _ in }, identity: "months", open: { _ in }, action: { _, _ in },
                               leadingSectionChanged: { leading.append($0) })
        let controller = MemoryGridController(model, typeSize: .large)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { controller.tearDown(); window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()

        let children = controller.view.subviews
        let grid = try XCTUnwrap(children.compactMap { $0 as? UICollectionView }.first)
        let rail = try XCTUnwrap(children.compactMap { $0 as? MonthScrubber }.first)
        let badge = try XCTUnwrap(children.first { $0.accessibilityIdentifier == "library.monthBadge" } as? UILabel)
        let headerKind = UICollectionView.elementKindSectionHeader
        let header = try XCTUnwrap(grid.supplementaryView(forElementKind: headerKind, at: IndexPath(item: 0, section: 0)))
        XCTAssertEqual(header.accessibilityLabel, groups[0].date.formatted(.dateTime.month(.wide).year()))
        XCTAssertTrue(header.accessibilityTraits.contains(.header))
        XCTAssertFalse(rail.isHidden)
        XCTAssertEqual(badge.alpha, 0)
        for (fraction, index) in [(0.0, 0), (1.0, groups.count - 1)] {
            rail.changed?(fraction)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertEqual(leading.last, grid.indexPathsForVisibleItems.map(\.section).min())
            XCTAssertEqual(badge.text, groups[index].date.formatted(.dateTime.month(.wide).year()))
            XCTAssertEqual(rail.accessibilityValue, badge.text)
            XCTAssertEqual(badge.alpha, 1)
            XCTAssertEqual(badge.frame.midY, rail.thumbCenter, accuracy: 1)
            XCTAssertTrue(controller.view.bounds.contains(badge.frame))
            XCTAssertLessThan(badge.frame.maxX, controller.view.bounds.maxX - 12)
            XCTAssertTrue(rail.bounds.contains(rail.dragTarget))
            XCTAssertEqual(rail.accessibilityFrame.size, CGSize(width: 44, height: 64))
            XCTAssertEqual(rail.accessibilityFrame.midY, rail.convert(rail.dragTarget, to: window).midY, accuracy: 1)
            XCTAssertFalse(rail.point(inside: CGPoint(x: rail.bounds.midX, y: rail.thumbCenter), with: nil))
        }
        // Moving beyond the final month should leave its last row in view.
        let bottom = grid.contentOffset
        rail.accessibilityIncrement()
        XCTAssertEqual(grid.contentOffset, bottom)
        rail.accessibilityDecrement()
        XCTAssertEqual(badge.text, groups[groups.count - 2].date.formatted(.dateTime.month(.wide).year()))
        rail.accessibilityIncrement()
        XCTAssertEqual(badge.text, groups[groups.count - 1].date.formatted(.dateTime.month(.wide).year()))
        controller.scrollViewWillBeginDragging(grid)
        controller.scrollViewDidScroll(grid)
        XCTAssertEqual(badge.alpha, 0)
        let headers = grid.visibleSupplementaryViews(ofKind: headerKind)
        XCTAssertFalse(headers.isEmpty)
        controller.clearImages()
        XCTAssertNil(badge.text)
        XCTAssertTrue(rail.isHidden)
        XCTAssertNil(rail.accessibilityValue)
        XCTAssertTrue(headers.allSatisfy { $0.accessibilityLabel == nil })
    }

    func testReviewDatesRespectConcealedDuplicatesAcrossRowsAndFilters() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = VaultRepository(root: root.appendingPathComponent("source"))
        try source.create(password: VaultCode.generateRecovery())
        func photo(_ byte: UInt8, _ instant: Double) throws -> VaultItem {
            try source.add(data: Data([byte]), name: "sample.jpg", contentType: "public.jpeg",
                           details: .init(captured: Date(timeIntervalSinceReferenceDate: instant)))
        }
        let day = 86_400.0
        let hiddenCopy = try photo(1, 2 * day)
        _ = try photo(1, 2 * day)
        let hidden = try photo(2, day + 100)
        let visible = try photo(3, day)
        _ = try photo(4, 0)
        try source.setPreviewHidden(ids: [hiddenCopy.id, hidden.id], enabled: true)
        let input = try ReviewSource(id: UUID(), root: source.root, credential: source.credential())
        source.lock()
        let engine = VaultEngine(root: root.appendingPathComponent("destination"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let plan = try await engine.reviewBackups([input])
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let rows = BackupReviewGrid.rows(plan.matches, columns: 1, selected: plan.suggested, calendar: calendar) { _ in true }
        XCTAssertEqual(rows.flatMap(\.groups).map(\.id), plan.matches.map(\.id))
        XCTAssertEqual(rows.map(\.count), [2, 1, 1, 1])
        XCTAssertEqual(rows.map(\.startsDay), [true, true, false, true])
        XCTAssertEqual(rows.map(\.date), [nil, Date(timeIntervalSinceReferenceDate: day), nil, Date(timeIntervalSinceReferenceDate: 0)])
        XCTAssertEqual(rows.map(\.importing), [1, 2, 0, 1])
        let filtered = BackupReviewGrid.rows(plan.matches, columns: 2, selected: plan.incoming, calendar: calendar) {
            !$0.copies.contains { $0.item.id == visible.id }
        }
        XCTAssertEqual(filtered.map(\.date), [nil, nil, Date(timeIntervalSinceReferenceDate: 0)])
        XCTAssertEqual(filtered.map(\.importing), [2, 1, 1])
    }

    func testRemovalEditAndReorderFallBackToReload() throws {
        let oldest = try item(added: 0)
        let newest = try item(added: 20)
        let before = sections([oldest, newest])
        var renamed = oldest
        renamed.name = "Renamed"

        XCTAssertNil(MemoryGridInsertions(from: before, to: sections([newest])))
        XCTAssertNil(MemoryGridInsertions(from: before, to: sections([renamed, newest])))
        XCTAssertNil(MemoryGridInsertions(from: before, to: sections([oldest, newest], newestFirst: false)))
    }

    func testFirstImportInsertsSectionsWithoutDuplicateItemInsertions() throws {
        let initial = sections([try item(added: 0), try item(added: 40 * 86400)])
        let update = try XCTUnwrap(MemoryGridInsertions(from: [], to: initial))
        XCTAssertEqual(update.sections, IndexSet(integersIn: 0..<2))
        XCTAssertTrue(update.items.isEmpty)
    }

    func testFilePlaceholderIsBoundedAndPrivacyClearRemovesContent() throws {
        let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: 110, height: 177))
        let engine = VaultEngine(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        cell.configure(try item(added: 0), engine: engine, cache: NSCache<NSUUID, UIImage>())
        cell.layoutIfNeeded()

        let photo = try XCTUnwrap(cell.transitionView as? UIImageView)
        XCTAssertNil(photo.image)
        let placeholder = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UIImageView }
            .first { !$0.isHidden && $0.image != nil })
        XCTAssertLessThanOrEqual(placeholder.frame.width, 32)
        XCTAssertLessThanOrEqual(placeholder.frame.height, 32)
        XCTAssertEqual(placeholder.center.x, cell.bounds.midX, accuracy: 0.5)
        XCTAssertEqual(placeholder.center.y, cell.bounds.midY, accuracy: 0.5)
        XCTAssertEqual(placeholder.contentMode, .scaleAspectFit)

        cell.clear()
        XCTAssertNil(cell.itemID)
        XCTAssertNil(cell.accessibilityLabel)
        XCTAssertNil(photo.image)
        XCTAssertTrue(placeholder.isHidden)
        XCTAssertNil(placeholder.image)
    }

    func testCompactIndicatorsAndDurationStayInsideSquareWhenSelecting() throws {
        let engine = VaultEngine(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        var video = try item(added: 0)
        video.favorite = true
        video.duration = 850
        let cache = NSCache<NSUUID, UIImage>()
        cache.setObject(try XCTUnwrap(UIImage(systemName: "film")), forKey: video.id as NSUUID)
        for side in [CGFloat(62), 74, 86, 130] {
            let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: side, height: side))
            cell.configure(video, engine: engine, cache: cache)
            cell.configureTypography(.large)
            cell.setSelection(true, selecting: true, theme: .defaultStyle)
            for state in [BackupIndicators.State.waiting, .transferring] {
                cell.showBackup(state, excluded: [.mega])
                cell.layoutIfNeeded()
                let marks = cell.contentView.subviews.filter { !$0.isHidden && $0 !== cell.transitionView }
                XCTAssertGreaterThanOrEqual(marks.count, 5)
                for (index, mark) in marks.enumerated() {
                    XCTAssertTrue(cell.bounds.contains(mark.frame))
                    XCTAssertFalse(marks.prefix(index).contains { $0.frame.intersects(mark.frame) })
                }
            }
        }
    }

    func testDocumentCaptionBelongsOnlyToTheCurrentVisibleLibraryCell() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = VaultEngine(root: root)
        let vault = VaultModel(engine: engine)
        let original = try item(added: 0)
        let cache = NSCache<NSUUID, UIImage>()
        let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: 110, height: 176))
        let ticket = vault.generation
        vault.items = [original]; vault.unlocked = true
        func show(_ record: VaultItem, session: UUID?) {
            cell.configure(record, engine: engine, cache: cache, vault: vault, documentSession: session)
            cell.configureTypography(.large)
            cell.setSelection(true, selecting: true, theme: .defaultStyle)
            cell.setNeedsLayout()
            cell.layoutIfNeeded()
        }
        show(original, session: ticket)
        let caption = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UILabel }
            .first { $0.text == original.name })
        XCTAssertFalse(caption.isHidden)
        XCTAssertFalse(caption.isAccessibilityElement)
        XCTAssertTrue(cell.accessibilityLabel?.contains(original.name) == true)
        let icon = try XCTUnwrap(cell.contentView.subviews.compactMap { $0 as? UIImageView }
            .first { !$0.isHidden && $0.image != nil && $0.contentMode == .scaleAspectFit })
        XCTAssertGreaterThanOrEqual(icon.frame.minY, 28)
        XCTAssertGreaterThan(caption.frame.minY, icon.frame.maxY)
        XCTAssertLessThanOrEqual(caption.frame.maxY, cell.bounds.height - 40)
        for theme in Calc84Theme.allCases {
            cell.setSelection(true, selecting: true, theme: theme)
            for style in [UIUserInterfaceStyle.light, .dark] {
                let traits = UITraitCollection(userInterfaceStyle: style)
                let surface = try XCTUnwrap(cell.contentView.backgroundColor)
                XCTAssertGreaterThanOrEqual(contrast(caption.textColor, surface, traits: traits), 4.5)
            }
        }

        cell.frame.size = CGSize(width: 68, height: 68)
        cell.setNeedsLayout(); cell.layoutIfNeeded()
        XCTAssertTrue(caption.isHidden)
        for side in [CGFloat(74), 86] {
            cell.frame.size = CGSize(width: side, height: side)
            cell.setNeedsLayout(); cell.layoutIfNeeded()
            XCTAssertFalse(caption.isHidden)
            XCTAssertGreaterThan(caption.frame.minY, icon.frame.maxY)
            XCTAssertLessThanOrEqual(caption.frame.maxY, side - 24)
            XCTAssertTrue(cell.bounds.contains(caption.frame))
        }
        cell.frame.size = CGSize(width: 110, height: 176)
        cell.prepareForReuse()
        XCTAssertNil(caption.text)
        show(original, session: nil)
        XCTAssertNil(caption.text)
        show(original, session: ticket)
        var renamed = original
        renamed.name = "Renamed.txt"
        vault.items = [renamed]
        XCTAssertNil(caption.text)
        show(original, session: ticket)
        XCTAssertNil(caption.text)
        show(renamed, session: ticket)
        XCTAssertEqual(caption.text, renamed.name)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(renamed)) as? [String: Any])
        fields["previewHidden"] = true
        let hidden = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: fields))
        vault.items = [hidden]
        XCTAssertNil(caption.text)
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertFalse(cell.accessibilityLabel?.contains(renamed.name) == true)
        show(hidden, session: ticket)
        XCTAssertNil(caption.text)
        vault.items = [original]
        show(original, session: ticket)
        XCTAssertEqual(caption.text, original.name)
        vault.lock()
        XCTAssertNil(caption.text)
        XCTAssertNil(cell.accessibilityLabel)
        vault.items = [original]; vault.unlocked = true
        show(original, session: ticket)
        XCTAssertNil(caption.text)
        XCTAssertNil(cell.itemID)
        vault.lock()
    }

    func testHiddenPreviewRejectsCachedPixelsTransitionAndStaleResults() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let pixels = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 30)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 30, height: 30))
        }
        let items = try await engine.add(data: XCTUnwrap(pixels.pngData()), name: "fixture.png", contentType: "public.png")
        let item = try XCTUnwrap(items.first)
        let vault = VaultModel(engine: engine)
        vault.items = items; vault.unlocked = true
        let cell = MemoryCell(frame: CGRect(x: 0, y: 0, width: 100, height: 160))
        let cache = NSCache<NSUUID, UIImage>()
        cache.setObject(pixels, forKey: item.id as NSUUID)
        cell.configure(item, engine: engine, cache: cache, vault: vault)
        let displayed = try XCTUnwrap(cell.transitionView as? UIImageView)
        XCTAssertNotNil(displayed.image)
        let pending = MemoryCell(frame: cell.frame)
        pending.configure(item, engine: engine, cache: NSCache<NSUUID, UIImage>(), vault: vault)
        vault.items = try await engine.setPreviewHidden(ids: [item.id], enabled: true)
        let hidden = try XCTUnwrap(vault.items.first)
        // Before any grouped grid reload, both the cached and decoding cells
        // must reject the previous transition source.
        cell.prepareTransition(pixels)
        XCTAssertNil(displayed.image)
        XCTAssertNil(cache.object(forKey: item.id as NSUUID))
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertTrue(pending.transitionView is HiddenCoverView)
        XCTAssertEqual(cell.accessibilityLabel, "Hidden photo")
        cache.setObject(pixels, forKey: item.id as NSUUID)
        cell.configure(hidden, engine: engine, cache: cache, vault: vault)
        cell.prepareTransition(pixels)
        XCTAssertNil(cache.object(forKey: item.id as NSUUID))
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertEqual(cell.accessibilityLabel, "Hidden photo")
        cell.setNeedsLayout()
        cell.layoutIfNeeded()
        let cover = try XCTUnwrap(cell.transitionView as? HiddenCoverView)
        let glyph = try XCTUnwrap(cover.subviews.compactMap { $0 as? UIImageView }.first)
        XCTAssertNotNil(glyph.image)
        XCTAssertTrue(cover.isOpaque)
        XCTAssertTrue(cover.accessibilityElementsHidden)
        XCTAssertFalse(cover.isUserInteractionEnabled)
        XCTAssertFalse(cover.layer.sublayers?.contains { $0 is CAGradientLayer } == true)
        guard !cover.bounds.isEmpty else { return XCTFail("Missing transition cover") }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(bounds: cover.bounds, format: format)
        // No underlying pixels may affect the cover, including around the glyph.
        func rendered(over backing: UIColor) -> Data {
            renderer.pngData { context in
                backing.setFill()
                context.fill(cover.bounds)
                cover.layer.render(in: context.cgContext)
            }
        }
        for theme in Calc84Theme.allCases {
            cell.setSelection(false, selecting: false, theme: theme)
            for style in [UIUserInterfaceStyle.light, .dark] {
                cover.overrideUserInterfaceStyle = style
                cover.layoutIfNeeded()
                let traits = UITraitCollection(userInterfaceStyle: style)
                let background = try XCTUnwrap(cover.backgroundColor)
                XCTAssertEqual(background.resolvedColor(with: traits),
                               Calc84Palette.ui(.surface, theme: theme).resolvedColor(with: traits), theme.rawValue)
                XCTAssertEqual(glyph.tintColor.resolvedColor(with: traits),
                               Calc84Palette.ui(.muted, theme: theme).resolvedColor(with: traits), theme.rawValue)
                XCTAssertGreaterThanOrEqual(contrast(glyph.tintColor, background, traits: traits), 4.5, theme.rawValue)
                XCTAssertEqual(rendered(over: .red), rendered(over: .blue), theme.rawValue)
            }
        }
        let store = MediaPreviewStore()
        store.focus(0, items: [hidden], vault: vault)
        XCTAssertNil(store.activeID)
        XCTAssertNil(store.asset(for: hidden).operation)
        store.focus(0, items: [hidden], vault: vault, approved: RevealVisit(itemID: hidden.id, generation: UUID()))
        XCTAssertNil(store.activeID)
        store.focus(0, items: [hidden], vault: vault, approved: RevealVisit(itemID: UUID(), generation: vault.generation))
        XCTAssertNil(store.activeID)
        let visit = RevealVisit(itemID: hidden.id, generation: vault.generation)
        store.focus(0, items: [hidden], vault: vault, approved: visit)
        let asset = store.asset(for: hidden)
        await asset.operation?.value
        XCTAssertNotNil(asset.image)
        XCTAssertNil(store.image(for: hidden.id))
        vault.lock()
        XCTAssertNil(store.activeID)
        XCTAssertNil(asset.image)
        XCTAssertNil(asset.url)
        XCTAssertFalse(asset.revealed)
        XCTAssertTrue(pending.transitionView is HiddenCoverView)
        vault.items = [hidden]; vault.unlocked = true
        store.focus(0, items: [hidden], vault: vault, approved: visit)
        XCTAssertNil(store.activeID)
        XCTAssertNil(store.asset(for: hidden).operation)
        store.clear()
        vault.lock()
        cell.clear()
        cell.prepareTransition(pixels)
        XCTAssertNil(displayed.image)
        XCTAssertNil(cell.accessibilityLabel)
    }

    func testTemporaryAccessRebindsVisibleGalleryAndClearsMediaOnTheSameTurn() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let pixels = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image { ctx in
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 28, height: 28))
        }
        let bytes = try XCTUnwrap(pixels.pngData())
        let photoURL = root.appendingPathComponent("test.png")
        try bytes.write(to: photoURL)
        let items = try await engine.add(file: photoURL, name: "test.png", contentType: "public.png", thumbnail: bytes)
        let id = try XCTUnwrap(items.first { $0.visible }?.id)
        let vault = VaultModel(engine: engine)
        vault.items = try await engine.setPreviewHidden(ids: [id], enabled: true)
        let hidden = try XCTUnwrap(vault.items.first { $0.id == id })
        vault.unlocked = true
        let ticket = vault.generation
        let model = MemoryGrid(sections: sections([hidden]), engine: engine, columns: 3, style: .photoLibrary,
                               grouping: "Snaps", selection: [], selecting: false,
                               busy: false, setSelection: { _ in }, identity: "preview",
                               open: { _ in }, action: { _, _ in }, viewerVault: vault)
        let controller = MemoryGridController(model, typeSize: .large)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.isHidden = false
        defer { controller.tearDown(); window.isHidden = true; window.rootViewController = nil; vault.lock() }
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        let grid = try XCTUnwrap(controller.view.subviews.compactMap { $0 as? UICollectionView }.first)
        grid.layoutIfNeeded()
        let path = IndexPath(item: 0, section: 0)
        let cell = try XCTUnwrap(grid.cellForItem(at: path) as? MemoryCell)
        let store = MediaPreviewStore()
        defer { store.clear() }
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertFalse(vault.startPreviewAccess(.showPreviews, until: .distantPast, generation: ticket))
        XCTAssertFalse(vault.startPreviewAccess(.showPreviews, until: nil, generation: UUID()))
        XCTAssertTrue(vault.startPreviewAccess(.skipPrompts, until: nil, generation: ticket))
        XCTAssertTrue(vault.permitsHiddenVisit(id, generation: ticket))
        XCTAssertFalse(vault.permitsThumbnail(id, generation: ticket))
        store.focus(0, items: [hidden], vault: vault, initialThumbnail: pixels)
        let first = store.asset(for: hidden)
        XCTAssertNil(first.image, "A prompts-only visit must not reuse a grid image")
        await first.operation?.value
        XCTAssertNotNil(first.image)
        XCTAssertNil(first.grantedThumbnail)
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        vault.endPreviewAccess()
        XCTAssertNil(first.image)
        XCTAssertNil(first.url)
        XCTAssertNil(store.activeID)

        XCTAssertTrue(vault.startPreviewAccess(.showPreviews, until: nil, generation: ticket))
        XCTAssertTrue(vault.permitsThumbnail(id, generation: ticket))
        XCTAssertFalse(vault.permitsOverview(id, generation: ticket))
        XCTAssertNil(vault.wallpaperItem(id, generation: ticket))
        for _ in 0..<200 where cell.thumbnail(for: id) == nil { try await Task.sleep(for: .milliseconds(10)) }
        let displayed = try XCTUnwrap(cell.thumbnail(for: id))
        XCTAssertTrue(grid.cellForItem(at: path) === cell)
        XCTAssertTrue(cell.accessibilityLabel?.hasPrefix("Photo, ") == true)
        store.focus(0, items: [hidden], vault: vault, initialThumbnail: displayed)
        let current = store.asset(for: hidden)
        XCTAssertTrue(current.image === displayed, "The first frame is the authorized thumbnail")
        await current.operation?.value
        let file = try XCTUnwrap(current.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNotNil(current.grantedThumbnail)
        XCTAssertNil(store.image(for: id))
        vault.endPreviewAccess()
        XCTAssertNil(store.activeID)
        XCTAssertNil(current.image)
        XCTAssertNil(current.grantedThumbnail)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(cell.thumbnail(for: id))
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertEqual(cell.accessibilityLabel, "Hidden photo")
        XCTAssertTrue(vault.items.contains { $0.id == id && $0.isPreviewHidden })

        XCTAssertTrue(vault.startPreviewAccess(.showPreviews, until: Date.now.addingTimeInterval(0.25), generation: ticket))
        store.focus(0, items: [hidden], vault: vault, initialThumbnail: pixels)
        let timed = store.asset(for: hidden)
        for _ in 0..<200 where vault.previewAccess != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(vault.previewAccess)
        XCTAssertNil(timed.image)
        XCTAssertNil(timed.url)
        XCTAssertNil(cell.thumbnail(for: id))
        XCTAssertTrue(cell.transitionView is HiddenCoverView)
        XCTAssertFalse(vault.permitsHiddenVisit(id, generation: ticket))
    }

    func testPreviewDecoderBoundsGridAndFilmstripAndHonorsCancellation() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1024, height: 512)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.85))
        for target: MediaPreviewDecoder.Size in [.filmstrip, .grid, .album] {
            let result = await MediaPreviewDecoder.decode(.data(data), size: target)
            let pixels = try XCTUnwrap(result?.cgImage)
            XCTAssertEqual(pixels.width, target.rawValue)
            XCTAssertEqual(pixels.height, target.rawValue / 2)
        }
        let unreadable = await MediaPreviewDecoder.decode(.data(Data()), size: .album)
        XCTAssertNil(unreadable)
        let pending = Task { @MainActor in
            await MediaPreviewDecoder.decode(.data(data), size: .grid)
        }
        pending.cancel()
        let result = await pending.value
        XCTAssertNil(result)
    }

    func testViewerBorrowsOnlyCurrentOrdinaryGridThumbnails() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = VaultModel(engine: VaultEngine(root: root), privacyNotifications: NotificationCenter())
        let visible = try photo(3), neighbor = try photo(2), hidden = try photo(1, hidden: true)
        let originals = [visible, neighbor, hidden]
        vault.items = originals
        vault.unlocked = true
        let store = MediaPreviewStore()
        let cache = NSCache<NSUUID, UIImage>()
        let current = UIImage(), next = UIImage()
        cache.setObject(current, forKey: visible.id as NSUUID)
        cache.setObject(next, forKey: neighbor.id as NSUUID)
        cache.setObject(UIImage(), forKey: hidden.id as NSUUID)
        store.useGridThumbnails(cache, in: vault)
        XCTAssertTrue(store.cachedThumbnail(for: visible, in: vault) === current)
        XCTAssertNil(store.cachedThumbnail(for: hidden, in: vault))
        store.focus(0, items: originals, vault: vault)
        XCTAssertTrue(store.asset(for: visible).thumbnailImage === current)
        XCTAssertTrue(store.asset(for: neighbor).thumbnailImage === next)
        XCTAssertNil(store.asset(for: neighbor).operation, "A cached neighbor needs no second thumbnail read")
        vault.rememberReveal(generation: vault.generation)
        XCTAssertTrue(vault.permitsThumbnail(hidden.id, generation: vault.generation))
        XCTAssertNil(store.cachedThumbnail(for: hidden, in: vault))
        var concealed = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(neighbor)) as? [String: Any])
        concealed["previewHidden"] = true
        vault.items[1] = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: concealed))
        XCTAssertNil(store.cachedThumbnail(for: neighbor, in: vault), "Ignore the stale visible record")
        XCTAssertNil(store.asset(for: vault.items[1]).thumbnailImage)
        vault.items.remove(at: 1)
        XCTAssertNil(store.cachedThumbnail(for: neighbor, in: vault))
        cache.removeObject(forKey: visible.id as NSUUID)
        XCTAssertTrue(store.cachedThumbnail(for: visible, in: vault) === current, "The active page still has its poster")
        store.clear()
        XCTAssertNil(store.cachedThumbnail(for: visible, in: vault))
        store.focus(0, items: [visible], vault: vault, initialThumbnail: current)
        XCTAssertTrue(store.cachedThumbnail(for: visible, in: vault) === current, "Opening without a grid reuses the poster")
        let other = VaultModel(engine: VaultEngine(root: root.appendingPathComponent("Other")), privacyNotifications: NotificationCenter())
        other.items = originals
        other.unlocked = true
        XCTAssertNil(store.cachedThumbnail(for: visible, in: other))
        other.lock()
        store.clear()
        cache.setObject(current, forKey: visible.id as NSUUID)
        XCTAssertNil(store.cachedThumbnail(for: visible, in: vault))
        store.useGridThumbnails(cache, in: vault)
        vault.lock()
        vault.items = originals
        vault.unlocked = true
        XCTAssertNil(store.cachedThumbnail(for: visible, in: vault), "A new session cannot reuse an old grid")
        vault.lock()
    }

    func testViewerLookupRefreshesForReorderingConcealmentAndRemovedPages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = VaultModel(engine: VaultEngine(root: root), privacyNotifications: NotificationCenter())
        let rows = try (0..<180).map { try photo(Double($0), hidden: $0.isMultiple(of: 3)) }
        let first = rows[0], last = rows[179]
        vault.items = rows
        XCTAssertNil(vault.visibleItem(last.id))
        vault.unlocked = true
        let session = vault.generation
        for row in rows {
            XCTAssertEqual(vault.visibleItem(row.id), row)
            XCTAssertEqual(vault.permitsOverview(row.id, generation: session), !row.isPreviewHidden)
        }
        vault.items.reverse()
        XCTAssertEqual(vault.visibleItem(first.id), first)
        XCTAssertEqual(vault.visibleItem(last.id), last)
        var concealed = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(last)) as? [String: Any])
        concealed["previewHidden"] = true
        let copy = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: concealed))
        vault.items[0] = copy
        XCTAssertEqual(vault.visibleItem(last.id), copy)
        XCTAssertFalse(vault.permitsThumbnail(last.id, generation: session))
        vault.rememberReveal(generation: session)
        XCTAssertTrue(vault.permitsThumbnail(last.id, generation: session))
        XCTAssertFalse(vault.permitsOverview(last.id, generation: session))
        vault.items.append(last)
        XCTAssertNil(vault.visibleItem(last.id), "Ambiguous identity must not resolve to the unprotected copy")
        XCTAssertFalse(vault.permitsThumbnail(last.id, generation: session))
        vault.items.removeLast()
        XCTAssertEqual(vault.visibleItem(last.id), copy)
        vault.items.removeFirst()
        XCTAssertNil(vault.visibleItem(last.id))
        XCTAssertFalse(vault.permitsThumbnail(last.id, generation: session))
        XCTAssertEqual(vault.visibleItem(first.id), first)
        vault.lock()
        XCTAssertNil(vault.visibleItem(first.id))
    }

    func testPreviewGrantDoesNotCrossPrivacyChangesOrNewImports() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notifications = NotificationCenter()
        let vault = VaultModel(engine: VaultEngine(root: root), privacyNotifications: notifications)
        let old = try photo(100, hidden: true)
        let incoming = try photo(99, hidden: true)
        vault.items = [old]; vault.unlocked = true
        let ticket = vault.generation
        vault.rememberReveal(generation: ticket)
        vault.items.append(incoming)
        XCTAssertTrue(vault.permitsHiddenVisit(old.id, generation: ticket))
        XCTAssertFalse(vault.permitsHiddenVisit(incoming.id, generation: ticket))
        XCTAssertFalse(vault.permitsThumbnail(incoming.id, generation: ticket))
        XCTAssertFalse(vault.permitsThumbnail(old.id, generation: UUID()))
        notifications.post(name: UIScene.willDeactivateNotification, object: nil)
        XCTAssertNil(vault.previewAccess)
        XCTAssertFalse(vault.permitsThumbnail(old.id, generation: ticket))
        XCTAssertFalse(vault.startPreviewAccess(.showPreviews, until: nil, generation: ticket))
    }

    func testPagingRevokesVisitAndWallpaperRejectsIneligibleSources() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        // Metadata-only fixtures. No decoder or player is required for this policy test.
        let movieItems = try await engine.add(data: Data([1]), name: "fixture.mov", contentType: "com.apple.quicktime-movie")
        var movie = try XCTUnwrap(movieItems.first)
        let vault = VaultModel(engine: engine)
        vault.items = movieItems; vault.unlocked = true
        let ticket = vault.generation
        XCTAssertNotNil(vault.wallpaperItem(movie.id, generation: ticket))
        XCTAssertNil(vault.wallpaperItem(movie.id, generation: UUID()))
        movie.deletedAt = Date()
        vault.items = [movie]
        XCTAssertNil(vault.wallpaperItem(movie.id, generation: ticket))
        _ = try await engine.add(data: Data([2]), name: "fixture.txt", contentType: "public.plain-text")
        vault.items = try await engine.setPreviewHidden(ids: [movie.id], enabled: true)
        let hidden = try XCTUnwrap(vault.items.first { $0.id == movie.id })
        let next = try XCTUnwrap(vault.items.first { $0.id != movie.id })
        XCTAssertNil(vault.wallpaperItem(hidden.id, generation: ticket))
        XCTAssertNil(vault.wallpaperItem(next.id, generation: ticket))
        let store = MediaPreviewStore()
        let pages = [hidden, next]
        store.focus(0, items: pages, vault: vault, approved: RevealVisit(itemID: hidden.id, generation: ticket))
        let asset = store.asset(for: hidden)
        XCTAssertTrue(asset.revealed)
        store.focus(1, items: pages, vault: vault)
        XCTAssertFalse(asset.revealed)
        XCTAssertNil(asset.operation)
        XCTAssertNil(asset.url)
        store.focus(0, items: pages, vault: vault)
        XCTAssertNil(store.activeID)
        XCTAssertFalse(asset.revealed)
        vault.lock()
    }

    private func sections(_ items: [VaultItem], newestFirst: Bool = true) -> [LibrarySection] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return LibraryPresentation.sections(items, source: .imported, newestFirst: newestFirst, calendar: calendar)
    }

    private func item(added: Double) throws -> VaultItem {
        let values: [String: Any] = ["id": UUID().uuidString, "name": "Sample.txt",
                                     "contentType": "public.plain-text", "byteCount": 12, "added": added]
        return try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: values))
    }
}
