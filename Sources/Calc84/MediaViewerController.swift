#if os(iOS)
import SwiftUI
import UIKit
import Combine
import OSLog
import CalcCore

/// UIKit owns presentation, interruption and cancellation. SwiftUI owns content.
@MainActor
final class MediaViewerController: UIHostingController<AnyView>, UIAdaptivePresentationControllerDelegate {
    let previews = MediaPreviewStore()
    private(set) var currentID: UUID
    private var finished = false
    private var unlocked: AnyCancellable?
    private var concealment: AnyCancellable?
    private let sourceView: (UUID, UIImage?) -> UIView?
    private let closed: (UUID) -> Void

    init(items: [VaultItem], initial: UUID, vault: VaultModel,
         sourceView: @escaping (UUID, UIImage?) -> UIView?, closed: @escaping (UUID) -> Void) {
        currentID = initial; self.sourceView = sourceView; self.closed = closed
        super.init(rootView: AnyView(EmptyView()))
        modalPresentationStyle = .fullScreen
        rootView = AnyView(MediaBrowser(items: items, initial: initial, previews: previews, allowsDeletion: true,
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
        unlocked = vault.$unlocked.removeDuplicates().sink { [weak self] value in
            if !value { self?.closeForPrivacy() }
        }
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    deinit { NotificationCenter.default.removeObserver(self) }

    private func configureTransition() {
        modalTransitionStyle = UIAccessibility.isReduceMotionEnabled ? .crossDissolve : .coverVertical
        if #available(iOS 18.0, *) {
            if UIAccessibility.isReduceMotionEnabled { preferredTransition = .crossDissolve }
            else {
                let options = UIViewController.Transition.ZoomOptions()
                options.interactiveDismissShouldBegin = { [weak self] context in
                    guard let self, !self.finished, context.willBegin,
                          self.presentedViewController == nil,
                          !self.previews.isRevealing, self.previews.zoomedID == nil else { return false }
                    // Horizontal intent belongs to the pager; upward intent belongs
                    // to media/Details. Leave eligible downward interaction to UIKit.
                    let velocity = context.velocity
                    return velocity.dy > 0 && abs(velocity.dy) >= abs(velocity.dx) * 1.2
                }
                preferredTransition = .zoom(options: options) { [weak self] _ in
                    guard let self, !self.finished else { return nil }
                    return self.sourceView(self.currentID, self.previews.image(for: self.currentID))
                }
            }
        }
    }
    @objc private func motionChanged() {
        // Native UIKit owns any in-flight transition; update its next transition.
        configureTransition()
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        presentationController?.delegate = self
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
        let privateVisit = previews.isRevealing
        if privateVisit { previews.clear(); viewIfLoaded?.isHidden = true }
        // Target the viewer itself even when its Details sheet is finishing a dismissal.
        presenter.dismiss(animated: !privateVisit && !UIAccessibility.isReduceMotionEnabled) { [weak self] in self?.finish() }
    }
    func closeForPrivacy() {
        presentedViewController?.viewIfLoaded?.isHidden = true
        viewIfLoaded?.isHidden = true
        previews.clear()
        guard let presenter = presentingViewController, presenter.presentedViewController === self else { return }
        presenter.dismiss(animated: false) { [weak self] in self?.finish() }
    }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === self { finish() }
    }
    private func finish() {
        guard !finished else { return }
        finished = true; unlocked = nil; previews.clear(); closed(currentID)
    }
}
#endif
