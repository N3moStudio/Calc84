#if os(iOS)
import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import CalcCore

struct MediaBrowser: View {
    let items: [VaultItem]
    let initial: UUID
    let allowsDeletion: Bool
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @ObservedObject var previews: MediaPreviewStore
    let close: () -> Void
    let didShow: (UUID) -> Void
    @State private var navigation: MediaPagingState
    @State private var visit: RevealVisit?
    @State private var sheet: MediaSheet?
    @State private var deletion: LibraryDeletion?
    @State private var hideControls = false
    @State private var dismissal: MediaDismissal
    private enum MediaSheet: Identifiable {
        case details(VaultItem), export(VaultItem), adjust(VaultItem), albums(VaultItem)
        var id: String {
            switch self {
            case .details(let item): return "details-" + item.id.uuidString
            case .export(let item): return "export-" + item.id.uuidString
            case .adjust(let item): return "adjust-" + item.id.uuidString
            case .albums(let item): return "albums-" + item.id.uuidString
            }
        }
    }
    init(items: [VaultItem], initial: UUID, previews: MediaPreviewStore, allowsDeletion: Bool = false,
         dismissal: MediaDismissal? = nil,
         close: @escaping () -> Void, didShow: @escaping (UUID) -> Void) {
        self.items = items; self.initial = initial; self.allowsDeletion = allowsDeletion
        self.previews = previews; self.close = close; self.didShow = didShow
        _dismissal = State(initialValue: dismissal ?? MediaDismissal())
        _navigation = State(initialValue: MediaPagingState(count: items.count, initial: items.firstIndex(where: { $0.id == initial }) ?? 0))
    }
    private var position: Int { navigation.visible }
    private var showingInfo: Bool {
        if case .details = sheet { return true }
        return false
    }
    private var current: VaultItem? {
        guard items.indices.contains(position) else { return nil }
        return vault.visibleItem(items[position].id)
    }
    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea().modifier(MediaDragLayer(dismissal: dismissal, layer: .backdrop))
            if let current, vault.unlocked {
                if current.isPreviewHidden && visit != RevealVisit(itemID: current.id, generation: vault.generation)
                    && !vault.permitsHiddenVisit(current.id, generation: vault.generation) {
                    RevealPrompt(video: current.isVideoPreview, accept: approval(for: current, ticket: vault.generation),
                                 cancel: dismissViewer)
                        .id(current.id)
                } else {
                    // Keep the original order. Resolve only the pages actually
                    // requested by UIKit and the visible filmstrip buttons.
                    MediaPager(items: items, vault: vault, navigation: $navigation, previews: previews, reduceMotion: reduceMotion,
                               dismissal: dismissal,
                               toggleControls: { if !voiceOver { hideControls.toggle() } },
                               showDetails: { sheet = .details(current) },
                               dismissPage: {
                                   if sheet == nil && deletion == nil { dismissViewer() }
                                   else { dismissal.reset(animated: !reduceMotion) }
                               })
                        .ignoresSafeArea()
                        .modifier(MediaDragLayer(dismissal: dismissal, layer: .media))
                        .accessibilityAction(named: "Show Photo Info") { sheet = .details(current) }
                        .accessibilityAction(named: "Next Snap") { navigation.request(navigation.requested + 1) }
                        .accessibilityAction(named: "Previous Snap") { navigation.request(navigation.requested - 1) }
                    viewerControls(for: current)
                        .modifier(MediaDragLayer(dismissal: dismissal, layer: .controls))
                        .environment(\.colorScheme, .dark)
                        .environment(\.calc84Theme, .dark)
                        .tint(.white)
                        .accessibilityAction(.escape, dismissViewer)
                }
            }
        }
        .libraryDeletionAlert($deletion, completed: close)
        .onAppear { focus(position) }
        .onChange(of: position) { _, index in
            visit = nil; hideControls = false
            dismissal.showInfo(false, reduceMotion: true)
            dismissal.reset(animated: false)
            focus(index)
        }
        .onChange(of: hideControls, initial: true) { _, hidden in dismissal.controlsHidden = hidden }
        .onChange(of: showingInfo) { _, open in dismissal.showInfo(open, reduceMotion: reduceMotion) }
        .onChange(of: reduceMotion) { _, reduced in dismissal.showInfo(showingInfo, reduceMotion: reduced) }
        .onChange(of: voiceOver) { _, enabled in if enabled { hideControls = false } }
        .onChange(of: vault.items) { old, updated in
            guard items.indices.contains(position) else { return }
            let id = items[position].id
            guard old.first(where: { $0.id == id })?.isPreviewHidden !=
                  updated.first(where: { $0.id == id })?.isPreviewHidden else { return }
            sheet = nil
            previews.clear()
            dismissViewer()
        }
        .onChange(of: vault.generation) { _, _ in visit = nil; sheet = nil; previews.clear() }
        .onChange(of: vault.previewAccess?.id) { old, new in
            guard old != nil, old != new, current?.isPreviewHidden == true else { return }
            visit = nil; sheet = nil; previews.clear()
            close()
        }
        .onChange(of: vault.unlocked) { _, unlocked in if !unlocked { sheet = nil; previews.clear() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in previews.trimToCurrent() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            if ProcessInfo.processInfo.isLowPowerModeEnabled { previews.trimToCurrent() }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: RunLoop.main)) { _ in
            if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical { previews.trimToCurrent() }
        }
        .sheet(item: $sheet) { request in
            switch request {
            case .export(let item): ExportMediaView(items: [item]).environmentObject(vault)
            case .albums(let item):
                NavigationStack {
                    AlbumTagEditor(ids: [item.id]) { sheet = nil }
                }.environmentObject(vault)
            case .details(let item):
                MediaDetailsView(item: item, asset: previews.asset(for: item), session: vault.generation)
                    .environmentObject(vault)
            case .adjust(let item):
                NavigationStack {
                    CaptureMetadataEditor(item: item)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { sheet = nil }.disabled(vault.busy)
                            }
                        }
                }.environmentObject(vault)
            }
        }
    }

    private func viewerControls(for item: VaultItem) -> some View {
        let compact = verticalSizeClass == .compact
        return VStack(spacing: compact ? 2 : 8) {
            viewerHeader(for: item)
                .background(MediaControlRegion(dismissal: dismissal, header: true))
                .opacity(hideControls ? 0 : 1)
                .allowsHitTesting(!hideControls)
            Spacer(minLength: 0)
            VStack(spacing: compact ? 2 : 8) {
                if item.isVideoPreview, previews.activeID == item.id {
                    MediaPlaybackControls(asset: previews.asset(for: item))
                        .frame(maxWidth: 520)
                        .padding(.horizontal, 16)
                }
                if items.count > 1 {
                    MediaFilmstrip(items: items, position: position, generation: vault.generation, previews: previews) { index in
                        navigation.request(index)
                    }
                    .id(vault.previewAccess?.id)
                    .transition(.identity)
                }
                viewerActions(for: item)
            }
            .background(MediaControlRegion(dismissal: dismissal, header: false))
            .opacity(hideControls ? 0 : 1)
            .allowsHitTesting(!hideControls)
        }
        .padding(.vertical, compact ? 4 : 8)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hideControls)
    }

    private func viewerHeader(for item: VaultItem) -> some View {
        Calc84GlassGroup {
            HStack(spacing: 8) {
                Button(action: dismissViewer) { viewerIcon("chevron.backward") }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("media.viewer.close")
                Spacer(minLength: 0)
                MediaViewerDate(captured: item.captured, latitude: item.latitude, longitude: item.longitude)
                    .id(item.id)
                Spacer(minLength: 0)
                MediaViewerMenu(item: item, session: vault.generation, asset: previews.asset(for: item),
                                details: { sheet = .details(item) }, adjust: { sheet = .adjust(item) },
                                albums: { sheet = .albums(item) },
                                lock: { previews.clear(); vault.lock(); close() })
                    .id(item.id)
            }
            .buttonStyle(MediaOverlayButtonStyle())
        }
        .padding(.horizontal, 16)
    }

    private func viewerActions(for item: VaultItem) -> some View {
        Calc84GlassGroup {
            HStack(spacing: 8) {
                Button { sheet = .export(item) } label: { viewerIcon("square.and.arrow.up") }
                    .accessibilityLabel("Share")
                    .accessibilityIdentifier("media.viewer.share")
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Button { vault.update(item, favorite: item.favorite != true) } label: {
                        viewerIcon(item.favorite == true ? "heart.fill" : "heart")
                    }
                    .accessibilityLabel(item.favorite == true ? "Remove from Favs" : "Add to Favs")
                    .accessibilityIdentifier("media.viewer.favorite")
                    .disabled(vault.busy)
                    Button { sheet = .details(item) } label: { viewerIcon("info.circle") }
                        .accessibilityLabel("Show Details")
                        .accessibilityIdentifier("media.viewer.details")
                    if item.supportsConcealment && item.deletedAt == nil {
                        Button { sheet = .adjust(item) } label: { viewerIcon("slider.horizontal.3") }
                            .accessibilityLabel("Edit Date & Location")
                            .accessibilityIdentifier("media.viewer.adjust")
                            .disabled(vault.busy)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
                .modifier(MediaControlGlass(shape: Capsule(), interactive: false))
                Spacer(minLength: 0)
                if allowsDeletion && item.deletedAt == nil {
                    Button { reviewDeletion(item) } label: {
                        viewerIcon(item.isDeletionProtected ? "lock.fill" : "trash")
                    }
                        .accessibilityLabel(item.isDeletionProtected ? "Review Locked" : "Delete")
                        .accessibilityValue(item.isDeletionProtected ? "Photo Lock is on" : "")
                        .accessibilityIdentifier(item.isDeletionProtected ? "media.viewer.reviewLocked" : "media.viewer.delete")
                        .disabled(vault.busy)
                        .opacity(vault.busy ? 0.5 : 1)
                } else {
                    Color.clear.frame(width: 44, height: 44).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .buttonStyle(MediaOverlayButtonStyle())
        }
        .padding(.horizontal, 16)
    }

    private func reviewDeletion(_ item: VaultItem) {
        guard allowsDeletion, !vault.busy, item.deletedAt == nil, vault.visibleItem(item.id) == item else { return }
        deletion = LibraryDeletion(items: [item], generation: vault.generation, permanently: false)
    }

    private func viewerIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func dismissViewer() {
        visit = nil
        close()
    }

    private func approval(for item: VaultItem, ticket: UUID) -> (Bool) -> Void {
        { remember in
            guard vault.unlocked, vault.generation == ticket, current?.id == item.id,
                  current?.isPreviewHidden == true else { return }
            if remember {
                vault.rememberReveal(generation: ticket)
                visit = nil
            } else {
                visit = RevealVisit(itemID: item.id, generation: ticket)
            }
            focus(position)
        }
    }

    private func focus(_ index: Int) {
        guard vault.unlocked, items.indices.contains(index) else { return }
        didShow(items[index].id)
        // Reappearing after a sheet/cancelled presentation isn't a page change.
        // Preserve the current image's zoom and prepared resources.
        guard let current, current.id == items[index].id else { previews.clear(); return }
        if current.isPreviewHidden {
            let permission = RevealVisit(itemID: current.id, generation: vault.generation)
            guard visit == permission || vault.permitsHiddenVisit(current.id, generation: vault.generation)
            else { previews.clear(); return }
        }
        if previews.activeID != current.id {
            previews.focus(index, items: items, vault: vault, approved: visit)
        }
    }
}

struct MediaViewerDate: View {
    let captured: Date?
    var latitude: Double? = nil
    var longitude: Double? = nil
    private struct Point: Equatable, Sendable {
        let latitude: Double?
        let longitude: Double?
    }
    @State private var location: (point: Point, name: String)?
    var sourceLabel: String { captured == nil ? "Date taken unknown" : "Date taken" }

    var body: some View {
        let point = Point(latitude: latitude, longitude: longitude)
        let city = location?.point == point ? location?.name : nil
        let place = city.map { "Near " + $0 }
        let date = captured?.formatted(date: .abbreviated, time: .omitted)
        let time = captured?.formatted(date: .omitted, time: .shortened)
        let value = [place, captured?.formatted(date: .long, time: .shortened) ?? "Unknown"]
            .compactMap { $0 }.joined(separator: ", ")
        VStack(spacing: 1) {
            Text(place ?? date ?? sourceLabel)
                .font(.subheadline.weight(.semibold))
            if let captured, let time {
                Text(place == nil ? time : Self.subtitle(for: captured))
                    .font(.caption.weight(.medium))
            } else if place != nil {
                Text(sourceLabel).font(.caption.weight(.medium))
            }
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(.horizontal, 16).padding(.vertical, 5)
        .frame(minHeight: 44)
        .modifier(MediaControlGlass(shape: Capsule(), interactive: false))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sourceLabel)
        .accessibilityValue(value)
        .accessibilityIdentifier("media.viewer.date")
        .task(id: point) {
            location = nil
            guard point.latitude != nil, point.longitude != nil else { return }
            let result = await Task.detached(priority: .userInitiated) {
                OfflineCityLookup.nearby(latitude: point.latitude, longitude: point.longitude)
            }.value
            if !Task.isCancelled, let result { location = (point, result) }
        }
    }

    static func subtitle(for date: Date, now: Date = .now) -> String {
        let day = Calendar.current.startOfDay(for: date)
        let today = Calendar.current.startOfDay(for: now)
        let days = Calendar.current.dateComponents([.day], from: day, to: today).day ?? Int.max
        let time = date.formatted(date: .omitted, time: .shortened)
        switch days {
        case 0: return "Today, " + time
        case 1: return "Yesterday, " + time
        case 2...6: return date.formatted(.dateTime.weekday(.wide)) + ", " + time
        default: return date.formatted(date: .abbreviated, time: .shortened)
        }
    }
}

/// The strip never owns full-resolution previews. Swiping over a thumbnail
/// doesn't open it. Only a tap or the final centered item requests a page.
private struct MediaFilmstrip: View {
    let items: [VaultItem]
    let position: Int
    let generation: UUID
    let previews: MediaPreviewStore
    let select: (Int) -> Void
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var centered: Int?
    @State private var userScrolling = false
    @State private var fingerDown = false
    @State private var settling: Task<Void, Never>?

    var body: some View {
        GeometryReader { bounds in
            let strip = ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { index in
                        ZStack {
                            if let live = vault.visibleItem(items[index].id) {
                                thumbnail(live, at: index)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, max(0, (bounds.size.width - 44) / 2), for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $centered, anchor: .center)
            .onChange(of: bounds.size.width, initial: true) { _, _ in
                cancelScroll()
                centered = position
            }
            .onChange(of: position) { _, index in
                cancelScroll()
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    centered = index
                }
            }
            .onDisappear(perform: cancelScroll)
            if #available(iOS 18, *) {
                strip.onScrollPhaseChange { _, phase in
                    if phase == .interacting { userScrolling = true }
                    else if phase == .idle { settle() }
                }
            } else {
                strip.simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    fingerDown = true
                    userScrolling = true
                }.onEnded { _ in
                    fingerDown = false
                    scheduleSettle()
                })
                .onChange(of: centered) { _, _ in scheduleSettle() }
            }
        }
        .frame(height: 44)
    }

    private func cancelScroll() {
        settling?.cancel(); settling = nil
        userScrolling = false; fingerDown = false
    }

    private func scheduleSettle() {
        guard userScrolling, !fingerDown else { return }
        settling?.cancel()
        settling = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            settle()
        }
    }

    private func settle() {
        guard userScrolling else { return }
        cancelScroll()
        guard !voiceOver, let centered, centered != position, items.indices.contains(centered),
              vault.unlocked, generation == vault.generation,
              vault.visibleItem(items[centered].id) != nil else { return }
        select(centered)
    }

    private func thumbnail(_ item: VaultItem, at index: Int) -> some View {
        let selected = (userScrolling && !voiceOver ? centered ?? position : position) == index
        let shape = RoundedRectangle(cornerRadius: selected ? 7 : 4, style: .continuous)
        return Button {
            guard vault.unlocked, generation == vault.generation,
                  vault.visibleItem(item.id) != nil else { return }
            cancelScroll()
            select(index)
        } label: {
            ZStack {
                if vault.permitsThumbnail(item.id, generation: generation) {
                    if let preview = previews.cachedThumbnail(for: item, in: vault) {
                        Image(uiImage: preview).resizable().scaledToFill()
                    } else {
                        LibraryThumbnail(item: item, engine: vault.engine, size: .filmstrip)
                    }
                    if item.isVideoPreview {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10)).foregroundStyle(.white)
                            .shadow(color: .black, radius: 2)
                    }
                } else {
                    HiddenCover()
                }
            }
            .frame(width: selected ? 44 : 42, height: selected ? 44 : 34)
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white, lineWidth: selected ? 2 : 0))
            .frame(width: 44, height: 44)
            .contentShape([.interaction, .accessibility], Rectangle())
        }
        .buttonStyle(.plain)
        // Keep the native button and its activation action. Overriding the
        // label avoids announcing any image content, including covered snaps.
        .accessibilityLabel(item.isPreviewHidden ? "Hidden Snap \(index + 1) of \(items.count)" : "Snap \(index + 1) of \(items.count)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("media.viewer.thumbnail.\(index)")
    }
}

/// The viewer is black even in fixed light themes. Adaptive glass alone can
/// make dark ink disappear. Keep the theme's surface between glass and ink.
struct MediaControlGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = true
    @Environment(\.calc84Theme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let opacity = reduceTransparency || contrast == .increased ? 1 : Calc84Theme.mediaControlSurfaceOpacity
        content
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            .background(Calc84Palette.color(.surface, theme: theme).opacity(opacity), in: shape.inset(by: 1))
            .modifier(Calc84Glass(tint: .clear, shape: shape, interactive: interactive))
    }
}

private struct MediaOverlayButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 19, weight: .semibold, design: .rounded))
            .frame(width: 44, height: 44)
            .modifier(MediaControlGlass(shape: Circle()))
            .opacity(configuration.isPressed ? 0.95 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
    }
}

struct MediaDetailsPull {
    let translation: CGPoint
    private var upwardDistance: CGFloat { max(0, -translation.y) }
    private static let openingDistance: CGFloat = 68
    var progress: CGFloat { min(1, upwardDistance / Self.openingDistance) }

    static func shouldBegin(velocity: CGPoint, contentType: String, directDismissal: Bool = false) -> Bool {
        // PDFKit uses vertical drags to scroll through the document.
        guard UTType(contentType)?.conforms(to: .pdf) != true else { return false }
        return velocity.y < -abs(velocity.x) * 1.2 || (directDismissal && MediaDragAppearance.downward(velocity))
    }

    func shouldOpen(onRelease velocity: CGPoint) -> Bool {
        guard upwardDistance > abs(translation.x) else { return false }
        return (upwardDistance >= Self.openingDistance && velocity.y < 100)
            || (upwardDistance >= 24 && velocity.y < -550)
    }

    func shouldDismiss(onRelease velocity: CGPoint) -> Bool {
        MediaDetailsPull(translation: CGPoint(x: translation.x, y: -translation.y))
            .shouldOpen(onRelease: CGPoint(x: velocity.x, y: -velocity.y))
    }
}

/// Native interactive paging keeps the outgoing page visible throughout a swipe.
private struct MediaPager: UIViewControllerRepresentable {
    let items: [VaultItem]
    let vault: VaultModel
    @Binding var navigation: MediaPagingState
    @ObservedObject var previews: MediaPreviewStore
    let reduceMotion: Bool
    let dismissal: MediaDismissal
    let toggleControls: () -> Void
    let showDetails: () -> Void
    let dismissPage: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let page = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        page.dataSource = context.coordinator; page.delegate = context.coordinator
        page.view.backgroundColor = .black
        page.view.subviews.compactMap { $0 as? UIScrollView }.forEach { $0.isDirectionalLockEnabled = true }
        let pull = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pullDetails(_:)))
        pull.maximumNumberOfTouches = 1
        pull.delegate = context.coordinator
        pull.cancelsTouchesInView = false
        page.view.addGestureRecognizer(pull)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.toggleControls))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        // A short pull is a cancelled dismissal, never a tap on the image.
        // Give the same recognizer ownership until the finger lifts.
        tap.require(toFail: pull)
        page.view.addGestureRecognizer(tap)
        if let initial = context.coordinator.controller(navigation.visible) { page.setViewControllers([initial], direction: .forward, animated: false) }
        return page
    }
    func updateUIViewController(_ page: UIPageViewController, context: Context) {
        let coordinator = context.coordinator; coordinator.parent = self
        page.view.subviews.compactMap { $0 as? UIScrollView }.forEach { $0.isScrollEnabled = previews.zoomedID != previews.activeID || previews.zoomedID == nil }
        coordinator.reconcile(page)
    }
    static func dismantleUIViewController(_ page: UIPageViewController, coordinator: Coordinator) {
        coordinator.alive = false
        coordinator.parent.dismissal.paging = false
        page.dataSource = nil; page.delegate = nil; coordinator.controllers.removeAll()
    }
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
        var parent: MediaPager
        var controllers: [Int: MediaPageHost] = [:]
        var transitioning = false {
            didSet { parent.dismissal.paging = transitioning }
        }
        var alive = true
        var interactionRevision: UInt64 = 0
        var operation: UInt64 = 0
        private var activePull: (itemID: UUID, dismissing: Bool)?
        init(_ parent: MediaPager) { self.parent = parent }
        @objc func toggleControls() {
            guard alive, !transitioning else { return }
            parent.toggleControls()
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            // A photo double tap belongs exclusively to the zoom view.
            gestureRecognizer is UITapGestureRecognizer && (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
        }
        @objc func pullDetails(_ gesture: UIPanGestureRecognizer) {
            // Keep both directions tied to their starting page. If a zoom or
            // page change wins, a reversal cannot open Info for a different item.
            guard let owner = activePull else { return }
            let valid = alive && !transitioning && parent.previews.zoomedID == nil
                && parent.previews.activeID == owner.itemID
            let moving = gesture.state == .began || gesture.state == .changed
            if !valid || !moving { activePull = nil }
            // Measure in the stationary window. Measuring in the moving page
            // would subtract its own transform and make each update oscillate.
            let window = gesture.view?.window
            let pull = MediaDetailsPull(translation: gesture.translation(in: window))
            if owner.dismissing {
                if valid && moving {
                    parent.dismissal.drag(pull.translation, height: window?.bounds.height ?? 0,
                                          reduceMotion: parent.reduceMotion)
                } else if valid && gesture.state == .ended && pull.shouldDismiss(onRelease: gesture.velocity(in: window)) {
                    parent.dismissPage()
                } else {
                    parent.dismissal.reset(animated: valid && !parent.reduceMotion)
                }
            } else if valid && moving {
                parent.dismissal.pullInfo(pull.translation, height: window?.bounds.height ?? 0,
                                          reduceMotion: parent.reduceMotion)
            } else if valid && gesture.state == .ended && pull.shouldOpen(onRelease: gesture.velocity(in: window)) {
                parent.showDetails()
            } else {
                parent.dismissal.showInfo(false, reduceMotion: parent.reduceMotion)
            }
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let position = parent.navigation.visible
            guard alive, !transitioning, parent.items.indices.contains(position),
                  let item = parent.vault.visibleItem(parent.items[position].id) else { return false }
            if gestureRecognizer is UITapGestureRecognizer { return item.supportsConcealment }
            guard parent.previews.zoomedID == nil, parent.previews.activeID == item.id,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            guard MediaDetailsPull.shouldBegin(velocity: velocity, contentType: item.contentType, directDismissal: true) else { return false }
            if velocity.y > 0, !parent.reduceMotion, parent.dismissal.nativeSource?(item.id) == true { return false }
            activePull = (item.id, velocity.y > 0)
            return true
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // Only continuous gestures need to cooperate with the page scroll
            // view. A tap must never hide the controls as the page springs back.
            !(gestureRecognizer is UITapGestureRecognizer || other is UITapGestureRecognizer)
        }
        func reconcile(_ page: UIPageViewController) {
            guard alive, !transitioning,
                  let old = (page.viewControllers?.first as? MediaPageHost)?.index, old != parent.navigation.requested,
                  let target = controller(parent.navigation.requested) else { return }
            transitioning = true
            let ticket = parent.navigation.revision
            operation &+= 1
            let attempt = operation
            page.setViewControllers([target], direction: target.index > old ? .forward : .reverse, animated: !parent.reduceMotion) { [weak self, weak page] _ in
                // Nonanimated completions can run inside updateUIViewController.
                DispatchQueue.main.async {
                    guard let self, self.alive, self.operation == attempt, let page,
                          let shown = page.viewControllers?.first as? MediaPageHost else { return }
                    self.parent.navigation.settled(at: shown.index, startedAt: ticket)
                    self.transitioning = false; self.trim(around: shown.index)
                    self.reconcile(page)
                }
            }
        }
        func controller(_ index: Int) -> MediaPageHost? {
            guard parent.items.indices.contains(index),
                  let item = parent.vault.visibleItem(parent.items[index].id) else { return nil }
            if let controller = controllers[index],
               controller.rootView.item.id == item.id,
               controller.rootView.item.isPreviewHidden == item.isPreviewHidden { return controller }
            let root = MediaPage(item: item, asset: parent.previews.asset(for: item), previews: parent.previews)
            let controller = MediaPageHost(index: index, root: root); controllers[index] = controller
            return controller
        }
        func trim(around index: Int) {
            controllers = controllers.filter { abs($0.key - index) <= 1 }
        }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
            guard let host = viewController as? MediaPageHost else { return nil }; return controller(host.index - 1)
        }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
            guard let host = viewController as? MediaPageHost else { return nil }; return controller(host.index + 1)
        }
        func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
            operation &+= 1; transitioning = true; interactionRevision = parent.navigation.revision
        }
        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            guard alive else { return }
            transitioning = false
            if let host = pageViewController.viewControllers?.first as? MediaPageHost {
                parent.navigation.settled(at: host.index, startedAt: interactionRevision)
                trim(around: host.index)
            }
            reconcile(pageViewController)
        }
    }
}
private final class MediaPageHost: UIHostingController<MediaPage> {
    let index: Int
    init(index: Int, root: MediaPage) { self.index = index; super.init(rootView: root); view.backgroundColor = .black }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
private struct MediaPage: View {
    let item: VaultItem
    @ObservedObject var asset: MediaPreviewAsset
    @ObservedObject var previews: MediaPreviewStore
    @State private var zoomed = false
    private var movie: Bool { UTType(item.contentType)?.conforms(to: .movie) == true }
    private var pdf: Bool { UTType(item.contentType)?.conforms(to: .pdf) == true }
    var body: some View {
        ZStack {
            Color.black
            if item.isPreviewHidden && (!asset.revealed || previews.activeID != item.id) {
                if let permitted = asset.grantedThumbnail {
                    Image(uiImage: permitted).resizable().scaledToFit().accessibilityHidden(true)
                } else {
                    HiddenCover().environment(\.calc84Theme, Calc84Palette.theme).accessibilityHidden(true)
                }
            } else if let error = asset.error { ContentUnavailableView("Couldn’t Open", systemImage: "exclamationmark.triangle", description: Text(error)) }
            else if previews.activeID == item.id, let player = asset.player, let movieItem = player.currentItem {
                MediaVideoSurface(player: player, item: movieItem, poster: asset.image)
                    .id(ObjectIdentifier(player))
            }
            else if let url = asset.url, pdf { PDFPreview(url: url) }
            else if previews.activeID == item.id, let photo = asset.livePhoto { LivePhotoPreview(photo: photo) }
            else if let image = asset.image {
                if movie { Image(uiImage: image).resizable().scaledToFit() }
                else {
                    ZoomableImage(image: image) { value in
                        zoomed = value
                        if value { previews.zoomedID = item.id }
                        else if previews.zoomedID == item.id { previews.zoomedID = nil }
                    }
                }
            }
            else if asset.url != nil { ContentUnavailableView("File Is Stored", systemImage: "doc", description: Text("Use Share or Save to open a copy.")) }
            else { ProgressView().tint(.white) }
            if movie, asset.image != nil, asset.url == nil, asset.error == nil, previews.activeID == item.id {
                ProgressView("Opening video…").tint(.white).padding().background(.black.opacity(0.6), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .onAppear { updatePlayer() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            asset.stopPlayer()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScene.willDeactivateNotification)) { _ in
            asset.stopPlayer()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            asset.stopPlayer()
        }
        .onChange(of: previews.activeID) { _, _ in updatePlayer() }
        .onChange(of: asset.url) { _, _ in updatePlayer() }
        .onDisappear {
            // Pause covered content, but keep playback position during a cancelled
            // transition. Committed page changes/owner cleanup release the player.
            asset.player?.pause()
            if previews.activeID != item.id {
                asset.stopPlayer()
                if previews.zoomedID == item.id { previews.zoomedID = nil }
            }
        }
    }
    private func updatePlayer() {
        guard movie, previews.activeID == item.id, UIApplication.shared.applicationState == .active
        else { asset.stopPlayer(); return }
        asset.preparePlayer()
    }
}

struct MediaBackupSummary {
    static func text(for id: UUID, report: BackupHealth, uploading: CloudProvider? = nil) -> String {
        // A catalog can be out of date while still proving that it contains
        // this immutable original. Don't claim an edited item is up to date.
        var saved = report.currentFilesCopy ? ["Files"] : []
        var outstanding = [String]()
        for provider in CloudProvider.backupProviders {
            if report.copies[provider]?.contains(id) == true {
                saved.append(provider.title)
            }
            if uploading == provider {
                outstanding.append("Backing up to " + provider.title)
            } else if report.failed[provider]?.contains(id) == true {
                outstanding.append(provider.title + " backup failed")
            } else if report.scheduled[provider]?.contains(id) == true && report.copies[provider]?.contains(id) != true {
                outstanding.append(provider.title + " backup pending")
            }
        }
        if !saved.isEmpty { outstanding.insert("Original saved in " + saved.joined(separator: ", "), at: 0) }
        if outstanding.isEmpty { return report.pendingIDs.contains(id) ? "Backup pending" : "No verified backup" }
        return outstanding.joined(separator: " · ")
    }
}

private struct MediaBackupStatusRow: View {
    let item: VaultItem
    @ObservedObject var cloud: CloudBackupModel
    @EnvironmentObject private var vault: VaultModel

    var body: some View {
        let report = cloud.backupHealth(for: vault, items: [item])
        let summary = MediaBackupSummary.text(for: item.id, report: report,
            uploading: cloud.transferringItem == item.id ? cloud.activeProvider : nil)
        NavigationLink {
            CloudItemStatusView(item: item).environmentObject(cloud)
        } label: {
            SettingsRow(summary, symbol: "externaldrive", detail: "Manage MEGA and Koofr")
        }
        .accessibilityIdentifier("media.backupStatus")
        .accessibilityLabel("Backup Status")
        .accessibilityValue(summary)
        .accessibilityHint("Manage MEGA and Koofr separately.")
    }
}

private struct CloudLockToggle: View {
    let item: VaultItem
    @EnvironmentObject private var vault: VaultModel
    @State private var confirming = false
    @State private var failed = false

    var body: some View {
        let blocked = CloudProvider.backupProviders.filter { vault.cloudPreferences[$0].blocked.contains(item.id) }
        let locked = blocked.count == CloudProvider.backupProviders.count
        let help = blocked.count == 1
            ? "\(blocked[0].title) is blocked. Turn on to block both services."
            : "Stop new uploads to MEGA and Koofr"
        Toggle(isOn: Binding(get: { locked }, set: { enabled in
            if enabled { save(true) } else { confirming = true }
        })) {
            SettingsRow("Cloud Lock", symbol: "icloud.slash", detail: help)
        }
        .monochromeSwitch()
        .disabled(vault.busy || item.deletedAt != nil)
        .accessibilityIdentifier("media.cloudLock")
        .accessibilityLabel("Cloud Lock")
        .accessibilityHint(help)
        .photoSafetyAlert("Turn Off Cloud Lock?", isPresented: $confirming, presenting: item.id,
                          action: { _ in "Turn Off" }, message: { _ in
            let effect = item.isDeletionProtected ? "Photo Lock will still block uploads." : "Automatic uploads may resume."
            return "This clears Never Upload for both MEGA and Koofr, including choices made separately. \(effect) To keep one blocked, tap the backup summary in Details."
        }) { _ in save(false) }
        if failed {
            Text("Couldn’t change Cloud Lock. Try again.").font(.footnote)
        }
    }

    private func save(_ enabled: Bool) {
        let ticket = vault.generation
        Task {
            guard vault.unlocked, ticket == vault.generation else { return }
            let saved = await vault.setCloudLock([item.id], enabled: enabled)
            guard vault.unlocked, ticket == vault.generation else { return }
            failed = !saved
        }
    }
}

private struct MediaDetailsView: View {
    let item: VaultItem
    @ObservedObject var asset: MediaPreviewAsset
    let session: UUID
    @State private var detent: PresentationDetent = .medium
    @State private var facts = MediaFileFacts()
    @State private var editingTags = false
    @State private var adjusting = false
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var size

    private var current: VaultItem? {
        guard vault.unlocked, session == vault.generation, item.id == asset.item.id,
              let live = vault.visibleItem(item.id),
              live.isPreviewHidden == item.isPreviewHidden, live.isPreviewHidden == asset.item.isPreviewHidden
        else { return nil }
        if live.isPreviewHidden { return asset.revealed ? live : nil }
        return vault.permitsOverview(live.id, generation: session) ? live : nil
    }

    private func tags(_ value: VaultItem) -> some View {
        let names = (value.tags ?? []).joined(separator: " · ")
        return Button {
            detent = .large
            editingTags = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "tag")
                Text(names.isEmpty ? "Add or Edit Tags" : names)
                    .foregroundStyle(Calc84Palette.color(names.isEmpty ? .muted : .text, theme: theme))
                    .multilineTextAlignment(.leading)
                    .lineLimit(size.isAccessibilitySize ? nil : 2)
                Spacer(minLength: 0)
                Image(systemName: "pencil").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(vault.busy)
        .accessibilityLabel("Add or Edit Tags")
        .accessibilityValue(Text(verbatim: names))
        .accessibilityIdentifier("media.editTags")
        .listRowInsets(EdgeInsets())
    }

    private func fileDetails(_ value: VaultItem) -> some View {
        let type = UTType(value.contentType)
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(value.byteCount), countStyle: .file)
        let typeText = type?.localizedDescription ?? value.contentType
        let symbol = type?.conforms(to: .movie) == true ? "film" : type?.conforms(to: .image) == true ? "photo" : "doc"
        let duration = value.duration ?? facts.duration
        let time = duration.flatMap { seconds -> String? in
            guard seconds.isFinite, seconds > 0, seconds < Double(Int.max) else { return nil }
            return Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
        }
        let summary = [typeText, facts.resolution, sizeText, time].compactMap { $0 }.joined(separator: " · ")
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            StudioIcon(symbol: symbol, color: Calc84Palette.color(.secondary, theme: theme))
            VStack(alignment: .leading, spacing: 4) {
                Text(value.name).font(.headline).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text(summary).font(.subheadline)
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("media.fileSummary")
    }

    @ViewBuilder private func dates(for item: VaultItem) -> some View {
        let captured = item.captured?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown"
        if item.deletedAt == nil, let type = UTType(item.contentType),
           type.conforms(to: .image) || type.conforms(to: .movie) {
            let layout = size.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            Button {
                detent = .large
                adjusting = true
            } label: {
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.captured?.formatted(date: .long, time: .omitted) ?? "Date taken unknown")
                            .font(.headline)
                        if let date = item.captured {
                            Text(date.formatted(date: .omitted, time: .shortened))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    if !size.isAccessibilitySize { Spacer(minLength: 0) }
                    Text("Adjust").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Calc84Palette.color(.text, theme: theme).opacity(0.09), in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(vault.busy)
            .accessibilityIdentifier("media.editMetadata")
            .accessibilityLabel("Date & Location")
            .accessibilityValue("Date taken \(captured)")
            .accessibilityHint("Adjust the capture date, time or location.")
        } else {
            LabeledContent("Date taken", value: captured)
        }
        fileDetails(item)
        let imported = item.added.formatted(date: .abbreviated, time: .shortened)
        SettingsRow("Imported", symbol: "square.and.arrow.down", value: imported)
            .accessibilityLabel("Imported")
            .accessibilityValue(imported)
            .accessibilityIdentifier("media.imported")
    }

    var body: some View {
        if let live = current {
            details(for: live)
                .task(id: asset.url) {
                    facts = MediaFileFacts()
                    guard let url = asset.url, current != nil else { return }
                    let result = await MediaFileFacts.read(url, type: live.contentType)
                    guard !Task.isCancelled, current != nil, asset.url == url else { return }
                    facts = result
                }
        }
    }

    private func details(for item: VaultItem) -> some View {
        NavigationStack {
            ThemedForm {
                if MediaTagDraft.editable(item) {
                    Section { tags(item) }
                }
                Section {
                    dates(for: item)
                    MediaBackupStatusRow(item: item, cloud: vault.cloud)
                }
                if item.deletedAt == nil || item.isDeletionProtected {
                    Section {
                        if item.supportsConcealment { HidePreviewToggle(item: item) }
                        PhotoLockToggle(item: item)
                        if item.deletedAt == nil { CloudLockToggle(item: item) }
                    } header: {
                        StudioHeading("Protect")
                    } footer: {
                        Text("Full backups in Files include locked items. Existing cloud copies stay where they are.")
                    }
                }
                Section {
                    if let latitude = item.latitude, let longitude = item.longitude {
                        LabeledContent("Location") { Text("\(latitude), \(longitude)").textSelection(.enabled) }
                    }
                    if !item.isPreviewHidden {
                        if !item.albumNames.isEmpty { LabeledContent("Albums", value: item.albumNames.joined(separator: ", ")) }
                        if item.deletedAt != nil, let names = item.tags, !names.isEmpty {
                            LabeledContent("Tags", value: names.joined(separator: ", "))
                        }
                    }
                    if item.companionID != nil { Text("Live Photo · hold the image to play. Both original resources are retained for export.") }
                } footer: {
                    Text("Calc84 shares originals without encryption. They may include location data.")
                }
            }
            .navigationDestination(isPresented: $editingTags) {
                if MediaTagDraft.editable(item) { MediaTagEditor(item: item, session: session) }
            }
            .navigationDestination(isPresented: $adjusting) { CaptureMetadataEditor(item: item) }
            .navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium, .large], selection: $detent).presentationDragIndicator(.visible)
    }
}
#endif
