#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Combine
import OSLog
import CalcCore

/// UIKit owns presentation, interruption and cancellation. SwiftUI owns content.
@MainActor
final class MediaViewerController: UIHostingController<AnyView>, UIAdaptivePresentationControllerDelegate {
    let previews = MediaPreviewStore()
    private let dismissal = MediaDismissal()
    private var closingForPrivacy = false
    private(set) var currentID: UUID
    private var finished = false
    private var unlocked: AnyCancellable?
    private var concealment: AnyCancellable?
    private var accessObserver: AnyCancellable?
    private weak var vault: VaultModel?
    private let initialSession: UUID
    private let sourceView: (UUID, UIImage?) -> UIView?
    private let closed: (UUID) -> Void

    init(items: [VaultItem], initial: UUID, vault: VaultModel, initialThumbnail: UIImage? = nil,
         gridImages: NSCache<NSUUID, UIImage>? = nil,
         sourceView: @escaping (UUID, UIImage?) -> UIView?, closed: @escaping (UUID) -> Void) {
        currentID = initial; self.sourceView = sourceView; self.closed = closed
        self.vault = vault; initialSession = vault.generation
        super.init(rootView: AnyView(EmptyView()))
        modalPresentationStyle = .fullScreen
        if let gridImages { previews.useGridThumbnails(gridImages, in: vault) }
        // Use the tapped cell's already-decoded thumbnail during zoom. No
        // thumbnail passes this boundary on a one-time or prompts-only visit.
        if let position = items.firstIndex(where: { $0.id == initial }),
           vault.permitsThumbnail(initial, generation: initialSession) {
            previews.focus(position, items: items, vault: vault, initialThumbnail: initialThumbnail)
        }
        rootView = AnyView(MediaBrowser(items: items, initial: initial, previews: previews, allowsDeletion: true,
            dismissal: dismissal,
            close: { [weak self] in self?.close() },
            didShow: { [weak self] id in self?.currentID = id }).environmentObject(vault).modifier(AppearanceRoot()))
        configureTransition()
        NotificationCenter.default.addObserver(self, selector: #selector(motionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        // Retire the entire presented hierarchy synchronously, before UIKit
        // can snapshot the old Details sheet or the previously visible page.
        concealment = vault.$items.dropFirst().sink { [weak self, weak vault] next in
            guard let self, let vault,
                  let previous = vault.items.first(where: { $0.id == self.currentID }),
                  let updated = next.first(where: { $0.id == self.currentID }),
                  previous.isPreviewHidden != updated.isPreviewHidden else { return }
            self.closeForPrivacy()
        }
        accessObserver = vault.$previewAccess.dropFirst().sink { [weak self, weak vault] next in
            guard let self, let vault, let previous = vault.previewAccess,
                  previous.id != next?.id, previous.includes(self.currentID),
                  vault.visibleItem(self.currentID)?.isPreviewHidden == true else { return }
            self.closeForPrivacy()
        }
        unlocked = vault.$unlocked.removeDuplicates().sink { [weak self] value in
            if !value { self?.closeForPrivacy() }
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    deinit { NotificationCenter.default.removeObserver(self) }

    private func configureTransition() {
        dismissal.nativeSource = nil
        modalTransitionStyle = UIAccessibility.isReduceMotionEnabled ? .crossDissolve : .coverVertical
        if #available(iOS 18.0, *) {
            if UIAccessibility.isReduceMotionEnabled { preferredTransition = .crossDissolve }
            else {
                dismissal.nativeSource = { [weak self] id in self?.zoomSource(for: id) != nil }
                let options = UIViewController.Transition.ZoomOptions()
                options.dimmingColor = UIColor.black.withAlphaComponent(0.25)
                options.alignmentRectProvider = { [weak self] context in
                    guard let self, !self.finished, !self.closingForPrivacy,
                          self.previews.zoomedID == nil,
                          self.vault?.permitsThumbnail(self.currentID, generation: self.initialSession) == true,
                          let cell = context.sourceView as? UIImageView, let image = cell.image,
                          let destination = context.zoomedViewController.viewIfLoaded else { return nil }
                    return MediaZoomAlignment.rect(media: image.size, thumbnail: cell.bounds.size,
                                                   in: destination.bounds)
                }
                options.interactiveDismissShouldBegin = { [weak self] context in
                    // willBegin describes UIKit’s default decision. Our viewer
                    // accepts downward intent anywhere on the media itself.
                    guard let self, let view = self.viewIfLoaded, !self.dismissal.paging,
                          self.presentedViewController == nil, self.previews.zoomedID == nil,
                          self.previews.activeID == self.currentID,
                          MediaDragAppearance.downward(CGPoint(x: context.velocity.dx, y: context.velocity.dy)),
                          !self.dismissal.startsOnControls(context.location, in: view),
                          let item = self.vault?.visibleItem(self.currentID),
                          UTType(item.contentType)?.conforms(to: .pdf) != true else { return false }
                    return self.zoomSource(for: self.currentID) != nil
                }
                preferredTransition = .zoom(options: options) { [weak self] _ in
                    guard let self else { return nil }
                    return self.zoomSource(for: self.currentID)
                }
            }
        }
        if presentingViewController == nil, dismissal.nativeSource == nil {
            // Keep the actual grid behind direct drags on iOS 17.
            modalPresentationStyle = .overFullScreen
            view.backgroundColor = .clear
        }
    }
    private func zoomSource(for id: UUID) -> UIView? {
        guard id == currentID, !finished, !closingForPrivacy, !UIAccessibility.isReduceMotionEnabled,
              let vault, vault.permitsThumbnail(id, generation: initialSession) else { return nil }
        // Hidden originals never flow into cells. The grid must separately
        // own an authorized thumbnail before we can zoom to it.
        let preview = previews.isRevealing ? nil : previews.image(for: id)
        guard let source = sourceView(id, preview), !source.bounds.isEmpty, !(source is HiddenCoverView),
              !previews.isRevealing || (source as? UIImageView)?.image != nil,
              vault.permitsThumbnail(id, generation: initialSession) else { return nil }
        return source
    }
    @objc private func motionChanged() {
        // Native UIKit owns any in-flight transition; update its next transition.
        configureTransition()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // An interrupted dismissal can reverse after access has expired.
        if closingForPrivacy { closeForPrivacy(); return }
        dismissal.reset(animated: !UIAccessibility.isReduceMotionEnabled)
        presentationController?.delegate = self
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed, !closingForPrivacy, let coordinator = transitionCoordinator {
            dismissal.follow(coordinator)
            // During a native zoom, viewDidDisappear can run before UIKit
            // detaches the presenter. Release the grid only after a real commit.
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                if !context.isCancelled { self?.finish() }
            }
        }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentingViewController == nil { finish() }
    }
    func close() {
        #if DEBUG
        let log = Logger(subsystem: "studio.n3mo.calc84", category: "ViewerNavigation")
        log.notice("Close activated. Dismissing: \(self.isBeingDismissed), attached: \(self.presentingViewController != nil), presenting child: \(self.presentedViewController != nil)")
        #endif
        guard !isBeingDismissed, let presenter = presentingViewController else { return }
        let privateVisit = previews.isRevealing && zoomSource(for: currentID) == nil
        if privateVisit { previews.clear(); viewIfLoaded?.isHidden = true }
        // Target the viewer itself even when its Details sheet is finishing a dismissal.
        presenter.dismiss(animated: !privateVisit && !UIAccessibility.isReduceMotionEnabled) { [weak self] in self?.finish() }
    }
    func closeForPrivacy() {
        closingForPrivacy = true
        presentedViewController?.viewIfLoaded?.isHidden = true
        viewIfLoaded?.isHidden = true
        dismissal.reset(animated: false)
        previews.clear()
        guard !isBeingDismissed, let presenter = presentingViewController, presenter.presentedViewController === self else { return }
        presenter.dismiss(animated: false) { [weak self] in self?.finish() }
    }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === self { finish() }
    }
    private func finish() {
        guard !finished else { return }
        dismissal.reset(animated: false)
        finished = true; unlocked = nil; concealment = nil; accessObserver = nil
        previews.clear(); closed(currentID)
    }
}
#endif
