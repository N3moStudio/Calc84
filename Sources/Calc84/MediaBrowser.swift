#if os(iOS)
import SwiftUI
import UIKit
import AVKit
import UniformTypeIdentifiers
import CalcCore
#if canImport(_AVKit_SwiftUI)
import _AVKit_SwiftUI
#endif

struct MediaBrowser: View {
    let items: [VaultItem]
    let initial: UUID
    let allowsDeletion: Bool
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var previews: MediaPreviewStore
    let close: () -> Void
    let didShow: (UUID) -> Void
    @State private var navigation: MediaPagingState
    @State private var visit: RevealVisit?
    @State private var sheet: MediaSheet?
    @State private var deletion: LibraryDeletion?
    @State private var detailsPull: CGFloat = 0
    @AppStorage("libraryGlassTint") private var tintValue = GlassTint.plum.rawValue
    private var glassTint: GlassTint { GlassTint(rawValue: tintValue) ?? .plum }
    private enum MediaSheet: Identifiable {
        case details(VaultItem), export(VaultItem)
        var id: String { switch self { case .details(let item): return "details-" + item.id.uuidString; case .export(let item): return "export-" + item.id.uuidString } }
    }
    init(items: [VaultItem], initial: UUID, previews: MediaPreviewStore, allowsDeletion: Bool = false,
         close: @escaping () -> Void, didShow: @escaping (UUID) -> Void) {
        self.items = items; self.initial = initial; self.allowsDeletion = allowsDeletion
        self.previews = previews; self.close = close; self.didShow = didShow
        _navigation = State(initialValue: MediaPagingState(count: items.count, initial: items.firstIndex(where: { $0.id == initial }) ?? 0))
    }
    private var position: Int { navigation.visible }
    private var current: VaultItem? {
        guard items.indices.contains(position) else { return nil }
        return vault.items.first(where: { $0.id == items[position].id })
    }
    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if let current, vault.unlocked {
                if current.isPreviewHidden && visit != RevealVisit(itemID: current.id, generation: vault.generation) {
                    RevealPrompt(video: current.isVideoPreview, accept: approval(for: current, ticket: vault.generation),
                                 cancel: dismissViewer)
                        .id(current.id)
                } else {
                    MediaPager(items: liveItems, navigation: $navigation, previews: previews, reduceMotion: reduceMotion,
                               detailsPull: $detailsPull,
                               showDetails: { sheet = .details(current) },
                               dismissRevealed: { if sheet == nil && deletion == nil { dismissViewer() } })
                        .ignoresSafeArea()
                        .accessibilityAction(named: "Show Photo Info") { sheet = .details(current) }
                        .accessibilityAction(named: "Next Snap") { navigation.request(navigation.requested + 1) }
                        .accessibilityAction(named: "Previous Snap") { navigation.request(navigation.requested - 1) }
                    if detailsPull > 0 {
                        VStack {
                            Spacer()
                            Label("Details", systemImage: "info.circle")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).padding(.vertical, 9)
                                .modifier(MediaControlGlass(shape: Capsule(), interactive: false))
                                .opacity(Double(detailsPull))
                                .offset(y: reduceMotion ? 0 : (1 - detailsPull) * 24)
                        }
                        .padding(.bottom, 12).allowsHitTesting(false).accessibilityHidden(true)
                    }
                    viewerControls(for: current)
                }
            }
        }
        .libraryDeletionAlert($deletion, completed: close)
        .onAppear { focus(position) }
        .onChange(of: position) { _, index in
            visit = nil
            focus(index)
        }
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
            case .details(let item): MediaDetailsView(item: item).environmentObject(vault)
            }
        }
    }

    private func viewerControls(for item: VaultItem) -> some View {
        Calc84GlassGroup {
            HStack(spacing: 8) {
                Button(action: dismissViewer) { viewerIcon("chevron.down") }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("media.viewer.close")
                Spacer(minLength: 0)
                if item.isVideoPreview || UTType(item.contentType)?.conforms(to: .image) == true {
                    Button { sheet = .details(item) } label: { viewerIcon("info.circle") }
                        .accessibilityLabel("Show Details")
                        .accessibilityIdentifier("media.viewer.details")
                }
                Button { previews.clear(); vault.lock(); close() } label: { viewerIcon("lock.fill") }
                    .accessibilityLabel("Lock & Return to Calculator")
                Menu {
                    Button("Share", systemImage: "square.and.arrow.up") { sheet = .export(item) }
                    Button(item.favorite == true ? "Remove from Favs" : "Add to Favs", systemImage: "heart") {
                        vault.update(item, favorite: item.favorite != true)
                    }.disabled(vault.busy)
                    Button("Details", systemImage: "info.circle") { sheet = .details(item) }
                    if allowsDeletion && item.deletedAt == nil {
                        Divider()
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            deletion = LibraryDeletion(items: [item], generation: vault.generation, permanently: false)
                        }.disabled(vault.busy || item.isDeletionProtected)
                    }
                } label: { viewerIcon("ellipsis", rotation: .degrees(90)) }
                    .accessibilityLabel("Snap Options")
            }
            .buttonStyle(MediaOverlayButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func viewerIcon(_ symbol: String, rotation: Angle = .zero) -> some View {
        Image(systemName: symbol).rotationEffect(rotation)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private var liveItems: [VaultItem] {
        // An array passed to the pager is a snapshot. Never preload an item
        // removed or concealed since the viewer was presented.
        let values = Dictionary(uniqueKeysWithValues: vault.items.map { ($0.id, $0) })
        return items.map { values[$0.id] ?? $0 }
    }

    private func dismissViewer() {
        visit = nil
        close()
    }

    private func approval(for item: VaultItem, ticket: UUID) -> (Bool) -> Void {
        { remember in
            guard vault.unlocked, vault.generation == ticket, current?.id == item.id,
                  current?.isPreviewHidden == true else { return }
            if remember { vault.rememberReveal(generation: ticket) }
            visit = RevealVisit(itemID: item.id, generation: ticket)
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
            guard visit == permission || vault.revealForSession else { previews.clear(); return }
            visit = permission
        }
        if previews.activeID != current.id {
            previews.focus(index, items: liveItems, vault: vault, approved: visit)
        }
    }
}

/// The viewer is black even in fixed light themes. Adaptive glass alone can
/// make dark ink disappear. Keep the theme's surface between glass and ink.
private struct MediaControlGlass<S: InsettableShape>: ViewModifier {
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

    static func shouldBegin(velocity: CGPoint, contentType: String, revealed: Bool = false) -> Bool {
        // PDFKit uses vertical drags to scroll through the document.
        guard UTType(contentType)?.conforms(to: .pdf) != true else { return false }
        // UIKit owns ordinary downward zoom transitions. A revealed item
        // must never shrink into a thumbnail or participate in a snapshot.
        return (velocity.y < 0 || revealed) && abs(velocity.y) > abs(velocity.x) * 1.2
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
    @Binding var navigation: MediaPagingState
    @ObservedObject var previews: MediaPreviewStore
    let reduceMotion: Bool
    @Binding var detailsPull: CGFloat
    let showDetails: () -> Void
    let dismissRevealed: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let page = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        page.dataSource = context.coordinator; page.delegate = context.coordinator
        page.view.backgroundColor = .black
        let pull = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pullDetails(_:)))
        pull.maximumNumberOfTouches = 1
        pull.delegate = context.coordinator
        pull.cancelsTouchesInView = false
        page.view.addGestureRecognizer(pull)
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
        page.dataSource = nil; page.delegate = nil; coordinator.controllers.removeAll()
    }
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
        var parent: MediaPager
        var controllers: [Int: MediaPageHost] = [:]
        var transitioning = false
        var alive = true
        var interactionRevision: UInt64 = 0
        var operation: UInt64 = 0
        private var dismissingID: UUID?
        init(_ parent: MediaPager) { self.parent = parent }
        @objc func pullDetails(_ gesture: UIPanGestureRecognizer) {
            let pull = MediaDetailsPull(translation: gesture.translation(in: gesture.view))
            switch gesture.state {
            case .began, .changed:
                parent.detailsPull = dismissingID == nil ? pull.progress : 0
            case .ended:
                parent.detailsPull = 0
                guard alive, !transitioning, parent.previews.zoomedID == nil else { return }
                let velocity = gesture.velocity(in: gesture.view)
                if let dismissingID {
                    guard parent.previews.isRevealing, parent.previews.activeID == dismissingID,
                          pull.shouldDismiss(onRelease: velocity) else { return }
                    // The same private close as the chevron clears media and
                    // suppresses animation before returning to the covered grid.
                    parent.dismissRevealed()
                } else if pull.shouldOpen(onRelease: velocity) {
                    parent.showDetails()
                }
            default:
                parent.detailsPull = 0
            }
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let position = parent.navigation.visible
            guard alive, !transitioning, parent.previews.zoomedID == nil,
                  parent.items.indices.contains(position),
                  let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let item = parent.items[position]
            let velocity = pan.velocity(in: pan.view)
            let revealed = item.isPreviewHidden && parent.previews.activeID == item.id && parent.previews.isRevealing
            guard MediaDetailsPull.shouldBegin(velocity: velocity, contentType: item.contentType,
                                               revealed: revealed) else { return false }
            dismissingID = velocity.y > 0 ? item.id : nil
            return true
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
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
            guard parent.items.indices.contains(index) else { return nil }
            if let controller = controllers[index] { return controller }
            let item = parent.items[index]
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
                HiddenCover().environment(\.calc84Theme, Calc84Palette.theme).accessibilityHidden(true)
            } else if let error = asset.error { ContentUnavailableView("Couldn’t Open", systemImage: "exclamationmark.triangle", description: Text(error)) }
            else if previews.activeID == item.id, let player = asset.player { VideoPlayer(player: player) }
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
    // Start above the fold for all three protections and the dates. The
    // user can still pull down to keep part of the photo in view.
    @State private var detent: PresentationDetent = .large
    let item: VaultItem
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var size

    private func fileDetails(_ value: VaultItem) -> some View {
        let type = UTType(value.contentType)
        let sizeText = ByteCountFormatter.string(fromByteCount: Int64(value.byteCount), countStyle: .file)
        let typeText = type?.localizedDescription ?? value.contentType
        let symbol = type?.conforms(to: .movie) == true ? "film" : type?.conforms(to: .image) == true ? "photo" : "doc"
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            StudioIcon(symbol: symbol, color: Calc84Palette.color(.secondary, theme: theme))
            VStack(alignment: .leading, spacing: 4) {
                Text(value.name).font(.headline).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Text("\(typeText) · \(sizeText)").font(.subheadline)
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func dates(for item: VaultItem) -> some View {
        let captured = item.captured?.formatted(date: .abbreviated, time: .shortened) ?? "Unknown"
        let imported = item.added.formatted(date: .abbreviated, time: .shortened)
        if item.deletedAt == nil, let type = UTType(item.contentType),
           type.conforms(to: .image) || type.conforms(to: .movie) {
            NavigationLink {
                CaptureMetadataEditor(item: item)
            } label: {
                SettingsRow("Date & Location", symbol: "calendar", detail: "Date taken · " + captured)
            }
            .disabled(vault.busy)
            .accessibilityIdentifier("media.editMetadata")
            .accessibilityLabel("Date & Location")
            .accessibilityValue("Date taken \(captured)")
        } else {
            LabeledContent("Date taken", value: captured)
        }
        SettingsRow("Imported", symbol: "square.and.arrow.down", value: imported)
            .accessibilityLabel("Imported")
            .accessibilityValue(imported)
            .accessibilityIdentifier("media.imported")
    }

    var body: some View {
        if vault.unlocked, let live = vault.items.first(where: { $0.id == item.id && $0.visible }),
           live.isPreviewHidden == item.isPreviewHidden {
            details(for: live)
        }
    }

    private func details(for item: VaultItem) -> some View {
        NavigationStack {
            ThemedForm {
                Section {
                    fileDetails(item)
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
                    dates(for: item)
                    if let latitude = item.latitude, let longitude = item.longitude {
                        LabeledContent("Location") { Text("\(latitude), \(longitude)").textSelection(.enabled) }
                    }
                    if !item.albumNames.isEmpty { LabeledContent("Albums", value: item.albumNames.joined(separator: ", ")) }
                    if let tags = item.tags, !tags.isEmpty { LabeledContent("Tags", value: tags.joined(separator: ", ")) }
                    if let duration = item.duration {
                        LabeledContent("Duration", value: Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond)))
                    }
                    if item.companionID != nil { Text("Live Photo · hold the image to play. Both original resources are retained for export.") }
                } footer: {
                    Text("Calc84 shares originals without encryption. They may include location data.")
                }
            }
            .navigationTitle("Details").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }.presentationDetents([.medium, .large], selection: $detent).presentationDragIndicator(.visible)
    }
}
#endif
