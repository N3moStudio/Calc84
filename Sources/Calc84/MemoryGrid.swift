#if os(iOS)
import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers
import CalcCore

/// Reusable native cells keep a long library scrollable without loading every image.
struct BackupIndicators: Equatable {
    enum State { case none, waiting, transferring }
    var enabled = false
    var verified = Set<UUID>()
    var transferring: UUID?
    var approved = Set<CloudProvider>()
    var excluded: [CloudProvider: Set<UUID>] = [:]

    func exclusions(_ id: UUID) -> [CloudProvider] {
        CloudProvider.backupProviders.filter { excluded[$0]?.contains(id) == true }
    }
    func status(_ id: UUID) -> State {
        guard enabled else { return .none }
        if id == transferring { return .transferring }
        if !approved.isEmpty && approved.allSatisfy({ excluded[$0]?.contains(id) == true }) { return .none }
        return verified.contains(id) ? .none : .waiting
    }
}

/// Keep section identity and chronological order. Only uncovered items can
/// supply a date or contribute to a dated overview count.
struct LibraryOverviewMonth: Identifiable {
    let id: String
    let date: Date
    let count: Int
    let countLabel: String

    init?(_ section: LibrarySection) {
        guard !section.isCustomOrder else { return nil }
        let visible = section.items.reduce(into: 0) { if !$1.isPreviewHidden { $0 += 1 } }
        guard visible > 0 else { return nil }
        id = section.id
        date = section.date
        count = visible
        if visible < section.items.count {
            countLabel = "\(visible.formatted()) visible"
        } else {
            countLabel = visible == 1 ? "1 item" : "\(visible.formatted()) items"
        }
    }

    // Called while scrolling. Look at just the leading cell, even in a mixed month.
    static func scrubberLabel(_ section: LibrarySection, item: Int) -> String? {
        guard section.items.indices.contains(item) else { return nil }
        if section.isCustomOrder { return "Custom Order" }
        if section.items[item].isPreviewHidden { return "Hidden" }
        return section.date.formatted(.dateTime.month(.wide).year())
    }

    // The title can outlive a grid update. Check one uncovered item against
    // the current session before sharing its month with the header.
    static func headerDate(_ section: LibrarySection, permits: (UUID) -> Bool) -> Date? {
        guard !section.isCustomOrder, let item = section.items.first(where: { !$0.isPreviewHidden }),
              permits(item.id) else { return nil }
        return section.date
    }
}

struct GridAlbumCover: Equatable {
    let name: String
    let count: Int
    let tiles: [VaultItem]

    var countLabel: String { count == 1 ? "1 Snap" : "\(count.formatted()) Snaps" }
}

struct MemoryGrid: UIViewControllerRepresentable {
    let sections: [LibrarySection]
    let engine: VaultEngine
    let columns: Int
    let style: GalleryStyle
    let grouping: String
    let selection: Set<UUID>
    let selecting: Bool
    let busy: Bool
    let setSelection: (Set<UUID>) -> Void
    let identity: String
    let open: (VaultItem) -> Void
    let action: (String, VaultItem) -> Void
    var viewerVault: VaultModel? = nil
    var documentSession: UUID? = nil
    var contentRevision: UUID? = nil
    var beginSelection: ((VaultItem) -> Void)? = nil
    var theme: Calc84Theme = .defaultStyle
    var indicators = BackupIndicators()
    var albumCover: GridAlbumCover? = nil
    var leadingSectionChanged: ((Int) -> Void)? = nil
    var newestAtBottom = false
    var floatingDock = false
    var focus: LibraryTimeline.Focus? = nil
    var compactDock = false
    var requestDock: ((Bool) -> Void)? = nil
    func makeUIViewController(context: Context) -> MemoryGridController { MemoryGridController(self, typeSize: context.environment.dynamicTypeSize) }
    func updateUIViewController(_ controller: MemoryGridController, context: Context) { controller.update(self, typeSize: context.environment.dynamicTypeSize) }
    static func dismantleUIViewController(_ controller: MemoryGridController, coordinator: ()) { controller.tearDown() }
}

final class MemoryGridController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private var model: MemoryGrid
    private var typeSize: DynamicTypeSize
    private lazy var layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
        self?.makeSection(index, environment: environment)
    }
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let images = NSCache<NSUUID, UIImage>()
    // UIKit can prepare a cell before it enters visibleCells. A privacy
    // interruption must also cancel those reads and purge their pixels.
    private let preparedCells = NSHashTable<MemoryCell>.weakObjects()
    private let scrubber = MonthScrubber()
    private let month = UILabel()
    private var hideMonth: DispatchWorkItem?
    private var lastWidth: CGFloat = 0
    private var needsLatestPosition: Bool
    private var appliedFocus: UUID?
    private var dockMotion = LibraryDockMotion()
    private var pendingDock: Bool?
    private var currentSection = 0
    private var leadingSection: Int?
    private var measuredMonth: Date?
    private var measuredMonthFont: UIFont?
    private var measuredMonthSize = CGSize.zero
    private var restoredVisibility = true
    private var lockObserver: AnyCancellable?
    private var accessObserver: AnyCancellable?
    private var dragSelection: GridDragSelection?
    private var mediaHost: MediaViewerController?
    init(_ model: MemoryGrid, typeSize: DynamicTypeSize) {
        self.model = model
        self.typeSize = typeSize
        needsLatestPosition = model.newestAtBottom
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { NotificationCenter.default.removeObserver(self) }
    override func viewDidLoad() {
        super.viewDidLoad()
        observeLock()
        for name in [UIScene.willDeactivateNotification, UIApplication.willResignActiveNotification,
                     UIApplication.protectedDataWillBecomeUnavailableNotification,
                     UIScene.didEnterBackgroundNotification, UIApplication.didEnterBackgroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(coverPrivateContent), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(resumeVisibleContent), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(releaseCache), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        view.backgroundColor = .clear
        images.totalCostLimit = 32 * 1024 * 1024
        grid.backgroundColor = .clear
        grid.dataSource = self; grid.delegate = self
        grid.alwaysBounceVertical = true; grid.showsVerticalScrollIndicator = false
        grid.contentInsetAdjustmentBehavior = .never
        grid.register(MemoryCell.self, forCellWithReuseIdentifier: "photo")
        grid.register(MonthHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "month")
        view.addSubview(grid); view.addSubview(scrubber); view.addSubview(month)
        scrubber.attach(to: grid)
        dragSelection = GridDragSelection(grid: grid) { [weak self] selection in
            guard let self else { return }
            self.refreshSelection(selection)
            self.model.setSelection(selection)
        }
        configureDragSelection()
        grid.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(holdToSelect(_:))))
        applyDateStyle()
        month.adjustsFontSizeToFitWidth = true; month.minimumScaleFactor = 0.6
        month.textAlignment = .center; month.clipsToBounds = true
        month.accessibilityIdentifier = "library.monthBadge"
        month.isUserInteractionEnabled = false; month.isAccessibilityElement = false; month.alpha = 0
        scrubber.changed = { [weak self] fraction in
            guard let self, self.restoredVisibility, !self.scrubber.isHidden else { return }
            let offset = LibraryScrollPosition.offset(fraction: fraction, content: Double(self.grid.contentSize.height), viewport: Double(self.usableHeight))
            let oldOffset = self.grid.contentOffset.y
            self.grid.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
            self.grid.layoutIfNeeded()
            self.dockMotion.begin(at: oldOffset)
            self.updateDock()
            self.updateDate(show: true)
        }
        scrubber.ended = { [weak self] in self?.scheduleHide() }
        scrubber.step = { [weak self] delta in self?.stepMonth(delta) }
    }
    // Scroll the actual thumbnails underneath the glass while leaving space
    // to see and select every pixel of the last row at the end of the list.
    private var bottomClearance: CGFloat {
        if model.floatingDock, let window = view.window {
            let gap = max(0, window.bounds.maxY - view.convert(view.bounds, to: window).maxY)
            let dock = max(80, 50 + window.safeAreaInsets.bottom)
            return max(0, dock - gap) + 16
        }
        if model.grouping == "Snaps" { return 0 }
        return model.style == .clearGlass && !model.selecting ? 88 : 8
    }
    private var usableHeight: CGFloat {
        max(0, grid.bounds.height - grid.contentInset.bottom)
    }
    private var endOffset: CGFloat { max(0, grid.contentSize.height - usableHeight) }
    private var atLatestEnd: Bool {
        model.newestAtBottom && !model.sections.isEmpty && usableHeight > 0 &&
            grid.contentOffset.y >= endOffset - 1 && !grid.isDragging && !grid.isDecelerating && !scrubber.isDragging
    }
    private func positionLatestIfReady() {
        guard needsLatestPosition, model.newestAtBottom, !model.sections.isEmpty,
              grid.bounds.width > 0, usableHeight > 0, grid.contentSize.height > 0 else { return }
        needsLatestPosition = false
        grid.setContentOffset(CGPoint(x: 0, y: endOffset), animated: false)
        grid.layoutIfNeeded()
    }
    private func focusDayIfReady() {
        guard let focus = model.focus, appliedFocus != focus.request, isViewLoaded,
              grid.bounds.width > 0, usableHeight > 0, !model.sections.isEmpty else { return }
        guard let index = path(for: focus.item), let item = item(at: index), !item.isPreviewHidden,
              let frame = layout.layoutAttributesForItem(at: index)?.frame else { return }
        appliedFocus = focus.request
        needsLatestPosition = false
        let y = min(endOffset, max(0, frame.midY - usableHeight * 0.5))
        grid.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        grid.layoutIfNeeded()
        updateDate(show: false)
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bottom = bottomClearance
        if (grid.bounds.size != view.bounds.size || grid.contentInset.bottom != bottom) && atLatestEnd {
            needsLatestPosition = true
        }
        grid.frame = view.bounds
        if grid.contentInset.bottom != bottom { grid.contentInset.bottom = bottom }
        scrubber.frame = CGRect(x: max(0, view.bounds.width - 44), y: 0, width: 44, height: usableHeight)
        if lastWidth != grid.bounds.width {
            dragSelection?.cancel()
            lastWidth = grid.bounds.width
            layout.invalidateLayout()
        }
        grid.layoutIfNeeded()
        positionLatestIfReady()
        focusDayIfReady()
        updateDate(show: false)
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        restoreVisibleContent()
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        dragSelection?.cancel()
        // The native zoom needs its source thumbnail while the viewer is open.
        // Privacy/lock and teardown still purge synchronously.
        if mediaHost == nil { clearImages() }
    }
    @objc private func coverPrivateContent() { clearImages() }
    private func observeLock() {
        lockObserver = model.viewerVault?.$unlocked.dropFirst().sink { [weak self] unlocked in
            if !unlocked { self?.clearImages() }
        }
        accessObserver = model.viewerVault?.$previewAccess.dropFirst().sink { [weak self] access in
            // Individual cells synchronously drop exposed images on revocation.
            // Rebind only the affected cells once @Published has stored its value.
            // Reloading the collection would flash every row and move the scroll position.
            let token = access?.id
            DispatchQueue.main.async { [weak self] in
                guard let self, let vault = self.model.viewerVault, vault.unlocked,
                      self.restoredVisibility, vault.previewAccess?.id == token else { return }
                self.refreshCoveredItems()
            }
        }
    }
    private func refreshCoveredItems() {
        UIView.performWithoutAnimation {
            for path in grid.indexPathsForVisibleItems where item(at: path)?.isPreviewHidden == true {
                if let cell = grid.cellForItem(at: path) as? MemoryCell { bind(cell, at: path) }
            }
        }
    }
    @objc private func resumeVisibleContent() {
        guard viewIfLoaded?.window != nil else { return }
        restoreVisibleContent()
    }
    private func restoreVisibleContent() {
        guard !restoredVisibility, model.viewerVault?.unlocked != false else { return }
        restoredVisibility = true
        UIView.performWithoutAnimation {
            grid.reloadData()
            grid.layoutIfNeeded()
        }
        view.setNeedsLayout()
    }
    @objc private func releaseCache() { images.removeAllObjects() }
    func tearDown() {
        // SwiftUI calls this while destroying its view graph. Purge private
        // content synchronously without publishing back into that same graph.
        mediaHost?.closeForPrivacy(); mediaHost = nil
        lockObserver = nil; accessObserver = nil
        clearImages()
        NotificationCenter.default.removeObserver(self)
    }
    func clearImages() {
        restoredVisibility = false
        dragSelection?.cancel()
        clearDate()
        for header in grid.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader) {
            (header as? MonthHeader)?.clear()
        }
        grid.layer.removeAllAnimations(); grid.alpha = 1
        images.removeAllObjects()
        for cell in preparedCells.allObjects { cell.clear() }
    }
    func update(_ next: MemoryGrid, typeSize: DynamicTypeSize) {
        let typeChanged = self.typeSize != typeSize; self.typeSize = typeSize
        let newContent: Bool
        if let previous = model.contentRevision, let revision = next.contentRevision { newContent = previous != revision }
        else { newContent = model.sections != next.sections }
        let coverChanged = model.albumCover != next.albumCover
        let coverLayoutChanged = (model.albumCover == nil) != (next.albumCover == nil)
        let newLayout = typeChanged || model.columns != next.columns || model.style != next.style ||
            model.grouping != next.grouping || coverLayoutChanged
        let vaultChanged = model.viewerVault !== next.viewerVault
        let reset = model.identity != next.identity || model.documentSession != next.documentSession || vaultChanged ||
            model.newestAtBottom != next.newestAtBottom
        let dockChanged = model.floatingDock != next.floatingDock
        if model.compactDock != next.compactDock || next.requestDock == nil || reset {
            pendingDock = nil
            if isViewLoaded { dockMotion.begin(at: grid.contentOffset.y) }
        }
        if reset || model.sections.isEmpty || next.sections.isEmpty ||
            (isViewLoaded && (newContent || newLayout || dockChanged) && atLatestEnd) {
            needsLatestPosition = next.newestAtBottom
        }
        if newContent || reset || next.leadingSectionChanged == nil { leadingSection = nil }
        // An insertion ahead of the first section also moves its cover to the new month.
        let movesCover = next.albumCover != nil && model.sections.first?.id != next.sections.first?.id
        let insertions = newContent && !newLayout && !reset && !movesCover
            ? MemoryGridInsertions(from: model.sections, to: next.sections) : nil
        let modeChanged = model.selecting != next.selecting
        let selectionChanged = model.indicators != next.indicators || model.selection != next.selection || modeChanged
        let themeChanged = model.theme != next.theme
        let anchorPath = (newContent || newLayout) ? grid.indexPathsForVisibleItems.sorted().first : nil
        let anchor = anchorPath.flatMap { item(at: $0)?.id }
        let relativeTop = anchorPath.flatMap { layout.layoutAttributesForItem(at: $0)?.frame.minY }.map { $0 - grid.contentOffset.y }
        if newContent || newLayout || reset { dragSelection?.cancel(); clearDate() }
        // Establish the old collection counts before changing the data source.
        if insertions != nil, isViewLoaded { grid.layoutIfNeeded() }
        model = next
        guard isViewLoaded else { return }
        if vaultChanged { observeLock() }
        if dockChanged || modeChanged || newLayout { view.setNeedsLayout() }
        if themeChanged || typeChanged { applyDateStyle() }
        if newContent {
            for section in model.sections {
                for item in section.items where item.isPreviewHidden { images.removeObject(forKey: item.id as NSUUID) }
            }
            configureDragSelection()
        }
        else { dragSelection?.update(selection: model.selection, enabled: model.selecting && !model.busy) }
        if newContent || newLayout || reset {
            let change = {
                if let insertions {
                    self.grid.performBatchUpdates {
                        self.grid.insertSections(insertions.sections)
                        self.grid.insertItems(at: insertions.items)
                    }
                    self.refreshSelection(self.model.selection)
                } else {
                    self.grid.reloadData()
                }
                self.layout.invalidateLayout(); self.grid.layoutIfNeeded()
                if self.needsLatestPosition { self.positionLatestIfReady() }
                else if reset { self.grid.setContentOffset(.zero, animated: false) }
                else if let anchor, let relativeTop, let path = self.path(for: anchor),
                        let frame = self.layout.layoutAttributesForItem(at: path)?.frame {
                    let offset = LibraryViewportAnchor.offset(itemTop: Double(frame.minY), relativeTop: Double(relativeTop),
                        minimum: Double(-self.grid.adjustedContentInset.top),
                        maximum: Double(self.grid.contentSize.height - self.grid.bounds.height + self.grid.adjustedContentInset.bottom))
                    self.grid.setContentOffset(CGPoint(x: 0, y: offset), animated: false)
                }
            }
            if newLayout && !newContent && !coverChanged && !reset && restoredVisibility &&
                view.window != nil && !grid.visibleCells.isEmpty && mediaHost == nil && !UIAccessibility.isReduceMotionEnabled {
                UIView.transition(with: grid, duration: 0.15, options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState], animations: change)
            } else { UIView.performWithoutAnimation(change) }
        } else if selectionChanged || themeChanged {
            refreshSelection(model.selection)
        }
        if newContent || newLayout || reset || themeChanged || coverChanged {
            for path in grid.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
                if let header = grid.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: path) as? MonthHeader {
                    configureHeader(header, at: path)
                }
            }
        }
        if newContent || newLayout || reset || modeChanged { updateDate(show: false) }
        focusDayIfReady()
    }
    private func path(for id: UUID) -> IndexPath? {
        for (section, group) in model.sections.enumerated() {
            if let row = group.items.firstIndex(where: { $0.id == id }) { return IndexPath(item: row, section: section) }
        }
        return nil
    }
    private func open(_ item: VaultItem) {
        guard !model.selecting, let vault = model.viewerVault else { model.open(item); return }
        guard vault.unlocked, mediaHost == nil, presentedViewController == nil, view.window != nil else { return }
        dragSelection?.cancel()
        let thumbnail = path(for: item.id).flatMap { grid.cellForItem(at: $0) as? MemoryCell }?.thumbnail(for: item.id)
        let host = MediaViewerController(items: model.sections.flatMap(\.items), initial: item.id, vault: vault,
            initialThumbnail: thumbnail, gridImages: model.engine === vault.engine ? images : nil,
            sourceView: { [weak self] id, preview in self?.transitionSource(id: id, preview: preview) },
            closed: { [weak self, weak vault] id in
                guard let self else { return }
                self.mediaHost = nil
                if vault?.unlocked == true {
                    self.refreshCoveredItems()
                    // The iOS 17/Reduce Motion fallback also returns to the current
                    // item, although it doesn't ask for a native zoom source.
                    _ = self.transitionSource(id: id, preview: nil)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, vault?.unlocked == true, self.view.window != nil else { return }
                        let cell = self.path(for: id).flatMap { self.grid.cellForItem(at: $0) }
                        UIAccessibility.post(notification: .screenChanged, argument: cell)
                    }
                } else { self.clearImages() }
            })
        mediaHost = host
        present(host, animated: !UIAccessibility.isReduceMotionEnabled)
    }
    private func transitionSource(id: UUID, preview: UIImage?) -> UIView? {
        guard model.viewerVault?.unlocked == true, let path = path(for: id) else { return nil }
        restoreVisibleContent()
        if !grid.indexPathsForVisibleItems.contains(path) { grid.scrollToItem(at: path, at: .centeredVertically, animated: false) }
        grid.layoutIfNeeded()
        guard let cell = grid.cellForItem(at: path) as? MemoryCell, cell.itemID == id else { return nil }
        cell.prepareTransition(preview)
        return cell.transitionView
    }
    private func configureDragSelection() {
        dragSelection?.configure(sections: model.sections.map { $0.items.map(\.id) },
                                 selection: model.selection, enabled: model.selecting && !model.busy)
    }
    private func refreshSelection(_ selection: Set<UUID>) {
        for cell in grid.visibleCells.compactMap({ $0 as? MemoryCell }) {
            if let id = cell.itemID {
                cell.setSelection(selection.contains(id), selecting: model.selecting, theme: model.theme)
                cell.showBackup(model.indicators.status(id), excluded: model.indicators.exclusions(id))
            }
        }
    }
    func numberOfSections(in collectionView: UICollectionView) -> Int { model.sections.count }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { model.sections[section].items.count }
    private func item(at path: IndexPath) -> VaultItem? {
        guard model.sections.indices.contains(path.section), model.sections[path.section].items.indices.contains(path.item) else { return nil }
        return model.sections[path.section].items[path.item]
    }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: path) as! MemoryCell
        bind(cell, at: path)
        return cell
    }
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt path: IndexPath) {
        // A cell cleared by didEndDisplaying can reappear without another
        // dequeue. Restore its cover synchronously, before the first frame.
        guard let cell = cell as? MemoryCell else { return }
        bind(cell, at: path)
    }
    private func bind(_ cell: MemoryCell, at path: IndexPath) {
        guard restoredVisibility, model.viewerVault?.unlocked != false, let item = item(at: path),
              model.documentSession == nil || model.documentSession == model.viewerVault?.generation else {
            cell.clear()
            return
        }
        // Preserve a valid prefetched thumbnail or in-flight read. The
        // selection, theme and backup indicators may have changed offscreen.
        let covered = item.isPreviewHidden && !mayShowThumbnail(item)
        if cell.itemID != item.id || cell.isCovered != covered {
            preparedCells.add(cell)
            cell.configure(item, engine: model.engine, cache: images, vault: model.viewerVault,
                           documentSession: model.documentSession)
            guard cell.itemID == item.id else { return }
            cell.configureTypography(typeSize)
            cell.contentView.layer.cornerRadius = model.style == .photoLibrary ? 3 :
                (model.style == .nightroom || model.style == .timeline ? 12 : 0)
            cell.contentView.layer.cornerCurve = .continuous
            cell.accessibilityCustomActions = model.beginSelection == nil ? nil : [UIAccessibilityCustomAction(name: "Select Snap", actionHandler: { [weak self] _ in
                guard let self, !self.model.busy else { return false }
                self.model.beginSelection?(item); return true
            })]
        }
        cell.showBackup(model.indicators.status(item.id), excluded: model.indicators.exclusions(item.id))
        cell.setSelection((dragSelection?.selection ?? model.selection).contains(item.id),
                          selecting: model.selecting, theme: model.theme)
    }
    private func mayShowThumbnail(_ item: VaultItem) -> Bool {
        guard let vault = model.viewerVault, vault.engine === model.engine else { return false }
        return vault.permitsThumbnail(item.id, generation: vault.generation)
    }
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        // A tap only activates the tile. The model owns selection by UUID,
        // so UIKit must not keep the last tapped index selected after Cancel.
        collectionView.deselectItem(at: path, animated: false)
        if let item = item(at: path) { open(item) }
    }
    private func makeSection(_ index: Int, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let style = model.style
        let inset = CGFloat(style.inset)
        let gap = CGFloat(style.gap)
        let available = max(1, environment.container.effectiveContentSize.width - inset * 2)
        let group: NSCollectionLayoutGroup
        if style == .timeline {
            let height = available * 0.61
            let hero = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(0.61), heightDimension: .fractionalHeight(1)))
            let small = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(0.5)))
            let side = NSCollectionLayoutGroup.vertical(layoutSize: .init(widthDimension: .fractionalWidth(0.39), heightDimension: .fractionalHeight(1)), repeatingSubitem: small, count: 2)
            side.interItemSpacing = .fixed(gap)
            group = .horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)), subitems: [hero, side])
            group.interItemSpacing = .fixed(gap)
            // Fractional widths include the gap. Flexible side width avoids overflow.
            hero.contentInsets.trailing = gap
            group.interItemSpacing = .fixed(0)
        } else {
            let count = max(2, model.columns)
            let width = max(1, (available - CGFloat(count - 1) * gap) / CGFloat(count))
            let height = width / style.aspectRatio
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(count)), heightDimension: .fractionalHeight(1)))
            group = .horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)), repeatingSubitem: item, count: count)
            group.interItemSpacing = .fixed(gap)
        }
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = gap
        section.contentInsets = .init(top: 0, leading: inset, bottom: model.grouping == "Snaps" ? gap : style == .timeline ? 18 : 12, trailing: inset)
        let hasCover = index == 0 && model.albumCover != nil && model.viewerVault != nil
        let bannerHeight: CGFloat = hasCover ? min(320, max(typeSize.isAccessibilitySize ? 266 : 196, available * 0.62)) : 0
        let height = MonthHeader.height(style: style, typeSize: typeSize, snaps: model.grouping == "Snaps") + bannerHeight
        let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)), elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
        header.pinToVisibleBounds = !hasCover && (style == .contactSheet || style == .photoLibrary)
        section.boundarySupplementaryItems = [header]
        return section
    }
    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at path: IndexPath) -> UICollectionReusableView {
        let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "month", for: path) as! MonthHeader
        configureHeader(header, at: path)
        return header
    }
    private func configureHeader(_ header: MonthHeader, at path: IndexPath) {
        guard restoredVisibility, model.viewerVault?.unlocked != false, model.sections.indices.contains(path.section) else {
            header.clear()
            return
        }
        let section = model.sections[path.section]
        let snaps = model.grouping == "Snaps"
        let summary = LibraryOverviewMonth(section)
        let format: Date.FormatStyle = model.grouping == "Years" ? .dateTime.year() : model.grouping == "Days" ? .dateTime.month(.wide).day().year() : .dateTime.month(.wide).year()
        let heading = section.isCustomOrder ? "Custom Order" : (summary?.date.formatted(format) ?? "Hidden")
        header.configure(heading, count: snaps ? nil : summary?.countLabel,
                         style: model.style, theme: model.theme, typeSize: typeSize, snaps: snaps,
                         cover: path.section == 0 ? model.albumCover : nil, vault: model.viewerVault)
    }
    func collectionView(_ collectionView: UICollectionView, didEndDisplayingSupplementaryView view: UICollectionReusableView,
                        forElementOfKind elementKind: String, at indexPath: IndexPath) {
        (view as? MonthHeader)?.clear()
    }
    func collectionView(_ collectionView: UICollectionView, willDisplaySupplementaryView view: UICollectionReusableView,
                        forElementKind elementKind: String, at indexPath: IndexPath) {
        if let header = view as? MonthHeader, header.accessibilityLabel == nil { configureHeader(header, at: indexPath) }
    }
    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let cell = cell as? MemoryCell else { return }
        // Drop the identity and media immediately. A generic opaque cover
        // can stay in place while UIKit finishes a scroll or transition.
        cell.clear(keepingCover: cell.isCovered)
    }
    @objc private func holdToSelect(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, !model.selecting, !model.busy,
              let path = grid.indexPathForItem(at: gesture.location(in: grid)), let item = item(at: path) else { return }
        model.beginSelection?(item)
        if model.beginSelection != nil { UISelectionFeedbackGenerator().selectionChanged() }
    }
    private func applyDateStyle() {
        let traits = UITraitCollection(preferredContentSizeCategory: typeSize.nativeCategory)
        month.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 28, compatibleWith: traits)
        month.backgroundColor = Calc84Palette.ui(.accent, theme: model.theme)
        month.textColor = Calc84Palette.ui(.onAccent, theme: model.theme)
        scrubber.tintColor = Calc84Palette.ui(.accent, theme: model.theme)
    }
    private func clearDate() {
        hideMonth?.cancel()
        month.layer.removeAllAnimations()
        month.alpha = 0
        month.text = nil
        measuredMonth = nil
        scrubber.accessibilityValue = nil
        scrubber.isHidden = true
    }
    private func reportLeadingSection(_ index: Int) {
        guard model.leadingSectionChanged != nil, leadingSection != index else { return }
        leadingSection = index
        // A layout pass can run inside updateUIViewController. Deliver only
        // the latest section after layout, never a stale date or thumbnail.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.restoredVisibility, self.leadingSection == index,
                  self.model.viewerVault?.unlocked != false else { return }
            self.model.leadingSectionChanged?(index)
        }
    }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if !scrubber.isDragging && (scrollView.isDragging || scrollView.isDecelerating) { updateDock() }
        if !scrubber.isDragging { updateDate(show: false) }
    }
    private func updateDock() {
        guard restoredVisibility, model.requestDock != nil, !model.selecting, !model.sections.isEmpty,
              let value = dockMotion.update(offset: grid.contentOffset.y, end: endOffset,
                  newestAtBottom: model.newestAtBottom, compact: pendingDock ?? model.compactDock) else { return }
        // Coalesce a reversal in the same run-loop iteration. Never feed a
        // layout-driven offset change back into the SwiftUI toolbar.
        pendingDock = value
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingDock == value, self.restoredVisibility,
                  self.model.viewerVault?.unlocked != false else { return }
            self.pendingDock = nil
            if self.model.compactDock != value { self.model.requestDock?(value) }
        }
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        dockMotion.begin(at: scrollView.contentOffset.y)
        hideMonth?.cancel()
        month.layer.removeAllAnimations()
        month.alpha = 0
    }
    private func updateDate(show: Bool) {
        guard isViewLoaded, restoredVisibility else { return }
        if grid.contentSize.height <= usableHeight { reportLeadingSection(0) }
        guard !model.selecting, !model.sections.isEmpty, model.viewerVault?.unlocked != false,
              grid.contentSize.height > usableHeight, grid.bounds.width > 60, usableHeight >= 64 else {
            clearDate()
            return
        }
        scrubber.isHidden = false
        scrubber.fraction = LibraryScrollPosition.fraction(offset: Double(grid.contentOffset.y),
            content: Double(grid.contentSize.height), viewport: Double(usableHeight))
        scrubber.layoutIfNeeded()
        // Follow the row under the handle, so the last month is reachable
        // even when several short sections fit together in one viewport.
        let y = grid.contentOffset.y + scrubber.thumbCenter
        let cells = (layout.layoutAttributesForElements(in: grid.bounds) ?? []).lazy
            .filter { $0.representedElementCategory == .cell }
        // The title follows the top row. The scrubber follows the handle,
        // which can be several months farther down the same screen.
        if model.leadingSectionChanged != nil {
            let bounds = grid.bounds
            if let top = cells.filter({ $0.frame.intersects(bounds) }).map({ $0.indexPath.section }).min() {
                reportLeadingSection(top)
            }
        }
        let visiblePath = cells.filter { $0.frame.maxY > y }.map(\.indexPath).min()
        // In landscape the cover can fill the viewport above the first row.
        let first = IndexPath(item: 0, section: 0)
        let path = visiblePath ?? (model.albumCover != nil &&
            (layout.layoutAttributesForItem(at: first)?.frame.minY ?? 0) > y ? first : nil)
        guard let path, let item = item(at: path) else {
            month.alpha = 0; scrubber.accessibilityValue = nil
            return
        }
        currentSection = path.section
        let section = model.sections[path.section]
        let date = section.isCustomOrder || item.isPreviewHidden ? nil : section.date
        if month.text == nil || measuredMonth != date || measuredMonthFont != month.font {
            month.text = LibraryOverviewMonth.scrubberLabel(section, item: path.item)
            measuredMonth = date; measuredMonthFont = month.font
            measuredMonthSize = month.intrinsicContentSize
        }
        scrubber.accessibilityValue = month.text
        guard show else { return }
        hideMonth?.cancel()
        month.layer.removeAllAnimations()
        let width = min(view.bounds.width - 40, max(96, ceil(measuredMonthSize.width) + 28))
        let height = max(36, ceil(measuredMonthSize.height) + 14)
        month.layer.cornerRadius = height / 2
        month.frame = CGRect(x: view.bounds.width - width - 24,
                             y: max(4, min(usableHeight - height - 4, scrubber.thumbCenter - height / 2)),
                             width: width, height: height)
        month.alpha = 1
    }
    private func scheduleHide() {
        hideMonth?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.16) { self.month.alpha = 0 }
        }
        hideMonth = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }
    private func stepMonth(_ delta: Int) {
        guard restoredVisibility, !scrubber.isHidden, !model.sections.isEmpty else { return }
        let next = currentSection + delta
        guard model.sections.indices.contains(next) else { return }
        let path = IndexPath(item: 0, section: next)
        guard let cell = layout.layoutAttributesForItem(at: path) else { return }
        // Align the next month's first row with the handle. The handle travels
        // from 32 pt below the content's top to 32 pt above its bottom.
        let fraction = (cell.frame.midY - 32) / max(1, grid.contentSize.height - 64)
        scrubber.changed?(Double(fraction))
        scheduleHide()
    }
}

/// Import-only updates preserve existing cells and their in-flight thumbnail reads.
/// Edits, removals, and reordered items use the ordinary reload path.
struct MemoryGridInsertions {
    let sections: IndexSet
    let items: [IndexPath]

    init?(from previous: [LibrarySection], to next: [LibrarySection]) {
        let previousSections = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        guard next.filter({ previousSections[$0.id] != nil }).map(\.id) == previous.map(\.id) else { return nil }
        var sections = IndexSet()
        var items: [IndexPath] = []
        for (sectionIndex, section) in next.enumerated() {
            guard let oldSection = previousSections[section.id] else {
                sections.insert(sectionIndex)
                continue
            }
            let oldIDs = Set(oldSection.items.map(\.id))
            guard section.items.filter({ oldIDs.contains($0.id) }) == oldSection.items else { return nil }
            for (itemIndex, item) in section.items.enumerated() where !oldIDs.contains(item.id) {
                items.append(IndexPath(item: itemIndex, section: sectionIndex))
            }
        }
        self.sections = sections
        self.items = items
    }
}

final class MonthScrubber: UIView, UIGestureRecognizerDelegate {
    var changed: ((Double) -> Void)?
    var ended: (() -> Void)?
    var step: ((Int) -> Void)?
    var fraction: Double = 0 { didSet { if oldValue != fraction { setNeedsLayout() } } }
    private let thumb = UIView()
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
    private lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(drag(_:)))
    private var grabOffset: CGFloat = 0
    var isDragging: Bool {
        pan.state == .began || pan.state == .changed || hold.state == .began || hold.state == .changed
    }
    var thumbCenter: CGFloat { thumb.frame.midY }
    var dragTarget: CGRect { CGRect(x: 0, y: thumbCenter - 32, width: bounds.width, height: 64) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true; accessibilityLabel = "Scroll by month"; accessibilityTraits = [.adjustable]
        accessibilityIdentifier = "library.monthScrubber"
        accessibilityHint = "Swipe up or down to move between months."
        thumb.isUserInteractionEnabled = false
        addSubview(thumb)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func attach(to grid: UICollectionView) {
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        grid.addGestureRecognizer(pan)
        grid.panGestureRecognizer.require(toFail: pan)
        // A stationary finger on the handle should show the date before it
        // starts moving, ahead of the grid's hold-to-select gesture.
        hold.minimumPressDuration = 0.22
        hold.delegate = self
        grid.addGestureRecognizer(hold)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width: CGFloat = isDragging ? 10 : 6
        thumb.frame = CGRect(x: bounds.width - 6 - width / 2, y: 8 + CGFloat(fraction) * max(0, bounds.height - 64),
                             width: width, height: 48)
        thumb.layer.cornerRadius = width / 2
        thumb.backgroundColor = tintColor
    }
    // The rail spans the grid, but the accessible control is the moving grip.
    // Recompute when queried, including after changes to the surrounding header.
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(dragTarget, in: self) }
        set { super.accessibilityFrame = newValue }
    }
    override func tintColorDidChange() {
        super.tintColorDidChange()
        setNeedsLayout()
    }
    // Let taps reach the grid. Only holds and vertical drags starting
    // inside the handle's 44 × 64 pt target can take over scrolling.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !isHidden && dragTarget.contains(touch.location(in: self))
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === hold { return !isHidden }
        let movement = pan.translation(in: self)
        return !isHidden && abs(movement.y) > abs(movement.x)
    }
    @objc private func drag(_ gesture: UIGestureRecognizer) {
        guard !isHidden else { return }
        let y = gesture.location(in: self).y
        if gesture.state == .began {
            grabOffset = y - (gesture === pan ? pan.translation(in: self).y : 0) - thumbCenter
            setNeedsLayout()
        }
        if isDragging {
            let denominator = max(1, bounds.height - 64)
            changed?(Double(max(0, min(1, (y - grabOffset - 32) / denominator))))
        } else {
            setNeedsLayout()
            ended?()
        }
    }
    override func accessibilityIncrement() { step?(1) }
    override func accessibilityDecrement() { step?(-1) }
}

private final class MonthHeader: UICollectionReusableView {
    private let title = UILabel(), count = UILabel()
    private var inset: CGFloat = 16
    private var monthHeight: CGFloat = 0
    private var banner: UIView?
    private var visibility: AnyCancellable?
    override init(frame: CGRect) {
        super.init(frame: frame)
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.65
        addSubview(title); addSubview(count)
        isAccessibilityElement = true; accessibilityTraits = [.header]
        accessibilityIdentifier = "library.monthHeader"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private static func font(style: GalleryStyle, typeSize: DynamicTypeSize) -> UIFont {
        let size: CGFloat = style == .timeline ? 21 : style == .contactSheet ? 14 : style == .photoLibrary ? 18 : 16
        return UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: size, weight: .semibold),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: typeSize.nativeCategory))
    }
    static func height(style: GalleryStyle, typeSize: DynamicTypeSize, snaps: Bool) -> CGFloat {
        ceil(font(style: style, typeSize: typeSize).lineHeight) + (snaps ? 20 : 24)
    }
    func configure(_ value: String, count: String?, style: GalleryStyle, theme: Calc84Theme,
                   typeSize: DynamicTypeSize, snaps: Bool, cover: GridAlbumCover?, vault: VaultModel?) {
        clear()
        backgroundColor = Calc84Palette.ui(.canvas, theme: theme)
        title.textColor = Calc84Palette.ui(.text, theme: theme)
        self.count.textColor = Calc84Palette.ui(.muted, theme: theme)
        title.text = value; self.count.text = count
        accessibilityLabel = count.map { "\(value), \($0)" } ?? value
        inset = style.inset > 0 ? 0 : 16
        monthHeight = Self.height(style: style, typeSize: typeSize, snaps: snaps)
        title.font = Self.font(style: style, typeSize: typeSize)
        self.count.font = UIFont.preferredFont(forTextStyle: .caption1,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: typeSize.nativeCategory))
        if let cover, let vault, vault.unlocked {
            // The fixed bar already shows the title and snap count. Keep
            // the cover unobstructed and the month header self-describing.
            let content = UIHostingConfiguration {
                AlbumCoverTiles(tiles: cover.tiles, engine: vault.engine)
                    .environmentObject(vault)
                    .environment(\.calc84Theme, theme)
                    .environment(\.dynamicTypeSize, min(typeSize, .accessibility2))
                    .clipped()
            }.margins(.all, 0).makeContentView()
            content.isUserInteractionEnabled = false
            content.accessibilityElementsHidden = true
            content.accessibilityIdentifier = "library.albumCover"
            banner = content
            addSubview(content)
            accessibilityLabel = "\(cover.name), \(cover.countLabel), \(value)"
            // Withdraw an already rendered cover before the library regroups.
            // The shared thumbnail view independently guards each async result.
            let shown = Set(cover.tiles.filter { !$0.isPreviewHidden }.map(\.id))
            visibility = vault.$items.dropFirst().sink { [weak self] next in
                if !shown.allSatisfy({ id in
                    next.contains { $0.id == id && $0.visible && !$0.isPreviewHidden }
                }) { self?.clear() }
            }
        }
        setNeedsLayout()
    }
    func clear() {
        visibility = nil
        banner?.removeFromSuperview()
        banner = nil
        title.text = nil
        count.text = nil
        accessibilityLabel = nil
    }
    override func prepareForReuse() { super.prepareForReuse(); clear() }
    override func layoutSubviews() {
        super.layoutSubviews()
        let available = max(0, bounds.width - 2 * inset)
        let countWidth = ceil(count.intrinsicContentSize.width)
        count.isHidden = count.text == nil || title.intrinsicContentSize.width + countWidth + 12 > available
        let titleWidth = count.isHidden ? available : available - countWidth - 12
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        let top = max(0, bounds.height - monthHeight)
        banner?.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
        count.frame = CGRect(x: rtl ? inset : bounds.width - countWidth - inset, y: top,
                             width: max(0, countWidth), height: monthHeight)
        title.frame = CGRect(x: rtl ? bounds.width - titleWidth - inset : inset, y: top,
                             width: titleWidth, height: monthHeight)
    }
}

final class MemoryCell: UICollectionViewCell {
    private let photo = UIImageView(), duration = UILabel(), favorite = UIImageView(), check = UIImageView()
    private let placeholder = UIImageView()
    private let fileCaption = UILabel()
    private let waiting = UIView()
    private let exclusionShield = UIImageView(), protectionLock = UIImageView()
    private var previewStatus: String?
    private var backupStatus: String?
    private func updateAccessibility() {
        let parts = [previewStatus, backupStatus].compactMap { $0 }
        accessibilityValue = parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
    private let transfer = UIActivityIndicatorView(style: .medium)
    private var task: Task<Void, Never>?
    private var hasThumbnail = false
    private var visibility: AnyCancellable?
    private var previewPermission: AnyCancellable?
    private(set) var itemID: UUID?
    private let cover = HiddenCoverView(frame: .zero)
    private var revision = UUID()
    fileprivate var isCovered: Bool { !cover.isHidden }
    var transitionView: UIView { cover.isHidden ? photo : cover }
    func thumbnail(for id: UUID) -> UIImage? {
        guard itemID == id, !isCovered, hasThumbnail else { return nil }
        return photo.image
    }
    func prepareTransition(_ image: UIImage?) {
        if itemID != nil, cover.isHidden, !hasThumbnail, let image {
            clearFileCaption()
            photo.image = image; placeholder.isHidden = true
        }
    }
    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemBackground; contentView.clipsToBounds = true
        photo.contentMode = .scaleAspectFill; photo.clipsToBounds = true
        fileCaption.numberOfLines = 2
        fileCaption.textAlignment = .center
        fileCaption.lineBreakMode = .byTruncatingTail
        fileCaption.isHidden = true
        // The cell already announces the name. Never expose a second target.
        fileCaption.isAccessibilityElement = false
        placeholder.contentMode = .scaleAspectFit
        placeholder.tintColor = .tertiaryLabel
        placeholder.preferredSymbolConfiguration = .init(pointSize: 28, weight: .regular)
        duration.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: UIFont(descriptor: UIFont.systemFont(ofSize: 11, weight: .semibold).fontDescriptor.withDesign(.rounded)!, size: 11)); duration.adjustsFontForContentSizeCategory = true; duration.textColor = .white
        duration.adjustsFontSizeToFitWidth = true; duration.minimumScaleFactor = 0.5
        duration.layer.shadowColor = UIColor.black.cgColor; duration.layer.shadowOpacity = 1; duration.layer.shadowRadius = 3; duration.layer.shadowOffset = .zero
        favorite.image = UIImage(systemName: "heart.fill"); favorite.tintColor = .white
        favorite.layer.shadowColor = UIColor.black.cgColor; favorite.layer.shadowOpacity = 1; favorite.layer.shadowRadius = 3
        waiting.backgroundColor = .white; waiting.layer.cornerRadius = 3.5; waiting.isHidden = true
        transfer.color = .white; transfer.hidesWhenStopped = true
        protectionLock.image = UIImage(systemName: "lock.fill")
        for badge in [protectionLock, exclusionShield] {
            badge.tintColor = .white
            badge.contentMode = .scaleAspectFit
            badge.preferredSymbolConfiguration = .init(pointSize: 13, weight: .semibold)
            badge.isHidden = true
        }
        for view in [waiting, transfer, protectionLock, exclusionShield] {
            view.layer.shadowColor = UIColor.black.cgColor; view.layer.shadowOpacity = 0.85
            view.layer.shadowRadius = 2; view.layer.shadowOffset = .zero
            view.isUserInteractionEnabled = false
        }
        cover.isHidden = true
        [photo, placeholder, fileCaption, duration, favorite, cover, check, waiting, transfer, protectionLock, exclusionShield].forEach { contentView.addSubview($0) }
        isAccessibilityElement = true; accessibilityTraits = [.button]
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews(); photo.frame = contentView.bounds; cover.frame = contentView.bounds
        let crowded = bounds.width < 96
        let badge: CGFloat = crowded ? 11 : 15
        let edge: CGFloat = crowded ? 4 : 6
        // Keep status marks clear of the month grip, including while dragging.
        let trailing: CGFloat = 12
        waiting.frame = CGRect(x: bounds.width - trailing - 7, y: 7, width: 7, height: 7)
        transfer.frame = CGRect(x: bounds.width - trailing - 20, y: 5, width: 20, height: 20)
        favorite.frame = CGRect(x: edge, y: 7, width: badge, height: badge)
        protectionLock.frame = CGRect(x: favorite.isHidden ? edge : favorite.frame.maxX + 2, y: 7, width: badge, height: badge)
        let inset = trailing + (transfer.isAnimating ? 22 : (waiting.isHidden ? 0 : 9))
        exclusionShield.frame = CGRect(x: bounds.width - inset - badge, y: 6, width: badge, height: badge)
        let checkSize: CGFloat = crowded ? 20 : 26
        check.layer.cornerRadius = checkSize / 2
        check.frame = CGRect(x: bounds.width - checkSize - edge, y: max(edge, bounds.height - checkSize - edge),
                             width: checkSize, height: checkSize)
        let end = check.isHidden ? bounds.width - trailing : check.frame.minX - 2
        let height = ceil(duration.font.lineHeight) + 4
        duration.frame = CGRect(x: edge, y: max(0, bounds.height - height - edge), width: max(0, end - edge), height: height)

        var symbolSize = min(32, min(bounds.width, bounds.height) * 0.4)
        var centerY = bounds.midY
        if fileCaption.text != nil {
            // Fit one or two complete lines between only the marks that are visible.
            let marked = !favorite.isHidden || !protectionLock.isHidden || !exclusionShield.isHidden || !waiting.isHidden
            let top: CGFloat = bounds.height >= 140 || transfer.isAnimating ? 28 : marked ? 10 + badge : edge
            let bottom = bounds.height >= 140 ? 40 : check.isHidden ? edge : checkSize + edge + 4
            let available = bounds.height - top - bottom
            let line = ceil(fileCaption.font.lineHeight)
            let lines = min(2, Int((available - 18 - 4) / line))
            fileCaption.isHidden = lines < 1 || (!check.isHidden && bounds.width < 70)
            if !fileCaption.isHidden {
                let height = CGFloat(lines) * line
                symbolSize = min(symbolSize, available - height - 4)
                centerY = top + (available - height - 4) / 2
                fileCaption.numberOfLines = lines
                fileCaption.frame = CGRect(x: edge, y: centerY + symbolSize / 2 + 4,
                                           width: bounds.width - 2 * edge, height: height)
            } else if available > 0 {
                symbolSize = min(symbolSize, available)
                centerY = top + available / 2
            }
        }
        placeholder.frame = CGRect(x: (bounds.width - symbolSize) / 2, y: centerY - symbolSize / 2,
                                   width: symbolSize, height: symbolSize)
    }
    func configureTypography(_ size: DynamicTypeSize) {
        let font = UIFont.preferredFont(forTextStyle: .caption1, compatibleWith: UITraitCollection(preferredContentSizeCategory: size.nativeCategory))
        let rounded = font.fontDescriptor.withDesign(.rounded) ?? font.fontDescriptor
        duration.font = UIFont(descriptor: rounded, size: max(11, font.pointSize))
        fileCaption.font = UIFont(descriptor: rounded, size: max(12, font.pointSize))
        setNeedsLayout()
    }
    private func clearFileCaption() {
        fileCaption.text = nil
        fileCaption.isHidden = true
        placeholder.tintColor = .tertiaryLabel
        contentView.backgroundColor = .secondarySystemBackground
    }
    func configure(_ item: VaultItem, engine: VaultEngine, cache: NSCache<NSUUID, UIImage>,
                   vault: VaultModel? = nil, documentSession: UUID? = nil) {
        let session = vault?.generation
        if let documentSession {
            guard let vault, vault.engine === engine, session == documentSession else { clear(); return }
        }
        let accessID = item.isPreviewHidden ? vault?.previewAccess?.id : nil
        let allowed: () -> Bool = { [weak vault] in
            guard let session else { return !item.isPreviewHidden }
            guard let vault else { return false }
            if item.isPreviewHidden {
                guard accessID != nil, accessID == vault.previewAccess?.id, vault.engine === engine else { return false }
                return vault.permitsThumbnail(item.id, generation: session)
            }
            return vault.permitsOverview(item.id, generation: session)
        }
        guard allowed() else {
            conceal(item, cache: cache)
            return
        }
        clear(); itemID = item.id
        let token = revision
        if item.isPreviewHidden {
            // Revealed thumbnails belong only to this cell and this grant.
            // Never put them in the shared image cache or use a pre-hide entry.
            cache.removeObject(forKey: item.id as NSUUID)
            previewPermission = vault?.$previewAccess.dropFirst().sink { [weak self] next in
                guard let self, self.revision == token, self.itemID == item.id, next?.id != accessID else { return }
                self.conceal(item, cache: cache)
            }
        }
        // Retire even cached transition sources synchronously. Details can
        // dismiss the viewer before the next grouped library snapshot arrives.
        visibility = vault?.$items.dropFirst().sink { [weak self] updated in
            guard let self, self.revision == token, self.itemID == item.id else { return }
            guard let next = updated.first(where: { $0.id == item.id && $0.visible }) else {
                cache.removeObject(forKey: item.id as NSUUID)
                self.clear()
                return
            }
            if next.isPreviewHidden && (!item.isPreviewHidden || !allowed()) { self.conceal(next, cache: cache) }
            else if self.fileCaption.text != nil, next.name != item.name || next.deletedAt != nil {
                self.clear()
            }
        }
        favorite.isHidden = item.favorite != true
        protectionLock.isHidden = !item.isDeletionProtected
        if let seconds = item.duration, seconds.isFinite, seconds >= 0, seconds < Double(Int.max) {
            duration.text = String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
        } else { duration.text = nil }
        let kind = UTType(item.contentType)?.conforms(to: .movie) == true ? "Video" : item.companionID != nil ? "Live Photo" : UTType(item.contentType)?.conforms(to: .image) == true ? "Photo" : "File"
        accessibilityLabel = [kind, item.name, item.chronologicalDate.formatted(date: .abbreviated, time: .omitted),
                              duration.text, item.favorite == true ? "Favorite" : nil,
                              item.isDeletionProtected ? "Photo Lock, Protected from deletion and new cloud uploads" : nil].compactMap { $0 }.joined(separator: ", ")
        setNeedsLayout()
        if !item.isPreviewHidden, let image = cache.object(forKey: item.id as NSUUID) {
            photo.image = image; hasThumbnail = true; placeholder.isHidden = true
            return
        }
        let type = UTType(item.contentType)
        let symbol = type?.conforms(to: .movie) == true ? "film" : type?.conforms(to: .image) == true ? "photo" : "doc"
        placeholder.image = UIImage(systemName: symbol)
        placeholder.isHidden = false
        guard item.thumbnailID != nil || (item.byteCount <= 8 * 1024 * 1024 && type?.conforms(to: .image) == true) else {
            if documentSession != nil, let vault, item.deletedAt == nil,
               item.companionID == nil, item.duration == nil,
               type?.conforms(to: .text) == true || type?.conforms(to: .pdf) == true,
               vault.visibleItem(item.id) == item {
                fileCaption.text = item.name
                setNeedsLayout()
            }
            previewStatus = "Preview unavailable"; updateAccessibility()
            return
        }
        previewStatus = "Loading preview"; updateAccessibility()
        task = Task { [weak self] in
            guard let data = try? await engine.contents(id: item.thumbnailID ?? item.id), !Task.isCancelled else {
                if !Task.isCancelled, self?.revision == token, allowed(), self?.itemID == item.id { self?.showPreviewUnavailable() }
                return
            }
            let image = await MediaPreviewDecoder.decode(.data(data), size: .grid)
            guard !Task.isCancelled, let self, self.revision == token, allowed(), self.itemID == item.id else { return }
            guard let image else { self.showPreviewUnavailable(); return }
            if !item.isPreviewHidden {
                cache.setObject(image, forKey: item.id as NSUUID, cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
            }
            self.photo.image = image; self.hasThumbnail = true; self.placeholder.isHidden = true
            self.previewStatus = nil; self.updateAccessibility()
        }
    }
    private func conceal(_ item: VaultItem, cache: NSCache<NSUUID, UIImage>) {
        UIView.performWithoutAnimation {
            clear(keepingCover: true)
            cache.removeObject(forKey: item.id as NSUUID)
            itemID = item.id
            cover.frame = contentView.bounds
            cover.layoutIfNeeded()
            accessibilityLabel = item.isVideoPreview ? "Hidden video" : "Hidden photo"
        }
    }
    private func showPreviewUnavailable() {
        placeholder.image = UIImage(systemName: "exclamationmark.triangle")
        previewStatus = "Preview unavailable"; updateAccessibility()
    }
    func showBackup(_ status: BackupIndicators.State, excluded explicit: [CloudProvider] = []) {
        guard cover.isHidden else {
            exclusionShield.isHidden = true; waiting.isHidden = true; transfer.stopAnimating()
            backupStatus = nil; updateAccessibility()
            return
        }
        // A padlock already explains Photo Lock. Mark actual cloud preferences
        // separately so turning off Photo Lock doesn't appear to change them.
        let excluded = explicit
        let state: BackupIndicators.State = protectionLock.isHidden ? status : .none
        exclusionShield.isHidden = excluded.isEmpty
        let allBlocked = excluded.count == CloudProvider.backupProviders.count
        exclusionShield.image = excluded.isEmpty ? nil : UIImage(systemName: allBlocked ? "icloud.slash.fill" : "shield")
        waiting.isHidden = state != .waiting
        if state == .transferring { transfer.startAnimating() } else { transfer.stopAnimating() }
        var labels = excluded.isEmpty ? [] : [(allBlocked ? "Cloud Lock, " : "") + "Never upload to " + excluded.map(\.title).joined(separator: " or ")]
        if state == .waiting { labels.append("No verified cloud copy") }
        if state == .transferring { labels.append("Backing up") }
        backupStatus = labels.isEmpty ? nil : labels.joined(separator: ", ")
        updateAccessibility()
        setNeedsLayout()
    }
    func setSelection(_ selected: Bool, selecting: Bool, theme: Calc84Theme) {
        cover.apply(theme: theme)
        if fileCaption.text != nil {
            contentView.backgroundColor = Calc84Palette.ui(.surface, theme: theme)
            placeholder.tintColor = Calc84Palette.ui(.muted, theme: theme)
            fileCaption.textColor = Calc84Palette.ui(.text, theme: theme)
        }
        check.isHidden = !selecting
        check.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle")
        // The tick is a cutout in the symbol. Keep its ink independent of the thumbnail.
        check.backgroundColor = selected ? Calc84Palette.ui(.onAccent, theme: theme) : UIColor.black.withAlphaComponent(0.35)
        check.tintColor = selected ? Calc84Palette.ui(.accent, theme: theme) : .white
        photo.alpha = selected ? 0.7 : 1
        accessibilityTraits = selected ? [.button, .selected] : [.button]
        accessibilityHint = selecting ? (selected ? "Double-tap to deselect." : "Double-tap to select.") : "Double-tap to open."
        setNeedsLayout()
    }
    func clear(keepingCover: Bool = false) {
        visibility = nil; previewPermission = nil
        revision = UUID(); cover.isHidden = !keepingCover
        previewStatus = nil; protectionLock.isHidden = true
        showBackup(.none)
        task?.cancel(); task = nil; photo.image = nil; itemID = nil; hasThumbnail = false
        clearFileCaption()
        placeholder.image = nil; placeholder.isHidden = true; accessibilityValue = nil
        duration.text = nil; favorite.isHidden = true; check.isHidden = true
        check.image = nil; check.backgroundColor = nil; photo.alpha = 1
        accessibilityTraits = [.button]
        accessibilityLabel = nil; accessibilityHint = nil; accessibilityCustomActions = nil
    }
    override func prepareForReuse() { super.prepareForReuse(); clear() }
}
#endif
