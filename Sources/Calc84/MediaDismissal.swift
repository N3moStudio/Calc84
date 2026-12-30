#if os(iOS)
import SwiftUI
import UIKit

/// Match the part of the fitted image that was visible in the cropped
/// thumbnail. In particular, the black bars around a movie are not content.
enum MediaZoomAlignment {
    static func rect(media: CGSize, thumbnail: CGSize, in bounds: CGRect) -> CGRect? {
        let sizes = [media.width, media.height, thumbnail.width, thumbnail.height, bounds.width, bounds.height]
        guard sizes.allSatisfy({ $0.isFinite && $0 > 0 }),
              bounds.midX.isFinite, bounds.midY.isFinite else { return nil }
        let fit = min(bounds.width / media.width, bounds.height / media.height)
        let scale = min(media.width * fit / thumbnail.width, media.height * fit / thumbnail.height)
        let w = thumbnail.width * scale, h = thumbnail.height * scale
        guard w.isFinite, h.isFinite, w > 0, h > 0 else { return nil }
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
}

/// UIKit drives the zoom when there is a permitted source. Other visits move
/// the live page directly, without capturing an image or handing it to the grid.
struct MediaDragAppearance: Equatable {
    var offset: CGSize = .zero
    var scale: CGFloat = 1
    var controls: Double = 1
    var backdrop: Double = 1
    var media: Double = 1

    static func dragging(_ translation: CGPoint, height: CGFloat, reduceMotion: Bool) -> Self {
        let distance = max(0, translation.y)
        guard distance > 0 else { return Self() }
        let progress = min(1, distance / max(120, height * 0.4))
        let controls = 1 - Double(min(1, distance / 100))
        if reduceMotion {
            return Self(controls: controls, media: 1 - Double(progress) * 0.3)
        }
        return Self(offset: CGSize(width: translation.x, height: distance),
                    scale: 1 - 0.14 * progress, controls: controls, backdrop: 1 - Double(progress) * 0.75)
    }

    static func downward(_ velocity: CGPoint) -> Bool {
        velocity.y > abs(velocity.x) * 1.2
    }
}

@MainActor
final class MediaDismissal: NSObject, ObservableObject {
    @Published private(set) var appearance = MediaDragAppearance()
    @Published private(set) var infoReveal: CGFloat = 0
    var nativeSource: ((UUID) -> Bool)?
    var paging = false
    var controlsHidden = false
    weak var header: UIView?
    weak var footer: UIView?
    private weak var transition: UIViewControllerTransitionCoordinator?
    private var displayLink: CADisplayLink?

    func startsOnControls(_ point: CGPoint, in view: UIView) -> Bool {
        guard !controlsHidden else { return false }
        return [header, footer].compactMap { $0 }.contains { region in
            region.window != nil && region.bounds.contains(region.convert(point, from: view))
        }
    }

    func drag(_ translation: CGPoint, height: CGFloat, reduceMotion: Bool) {
        appearance = .dragging(translation, height: height, reduceMotion: reduceMotion)
    }

    /// At full lift the center of the image is in the visible half of the
    /// screen. Keep interactive changes on these layers instead of rebuilding
    /// the live list of snaps on every pan event.
    func pullInfo(_ translation: CGPoint, height: CGFloat, reduceMotion: Bool) {
        guard !reduceMotion, height > 0 else { return }
        infoReveal = min(1, max(0, -translation.y / (height * 0.24)))
    }
    func showInfo(_ visible: Bool, reduceMotion: Bool) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3, extraBounce: 0)) {
            infoReveal = visible && !reduceMotion ? 1 : 0
        }
    }

    func reset(animated: Bool) {
        displayLink?.invalidate()
        displayLink = nil
        transition = nil
        guard appearance != MediaDragAppearance() else { return }
        withAnimation(animated ? .snappy(duration: 0.26, extraBounce: 0) : nil) {
            appearance = MediaDragAppearance()
        }
    }

    /// The transition owns the media geometry. Only the controls listen to
    /// percentComplete, so a mid-gesture reversal never starts a second zoom.
    func follow(_ coordinator: UIViewControllerTransitionCoordinator) {
        guard coordinator.isInteractive else { return }
        reset(animated: false)
        transition = coordinator
        let link = CADisplayLink(target: self, selector: #selector(updateProgress))
        displayLink = link
        link.add(to: .main, forMode: .common)
        let registered = coordinator.animate(alongsideTransition: nil) { [weak self, weak link] context in
            guard let self, let link, self.displayLink === link else { return }
            self.reset(animated: context.isCancelled)
        }
        if !registered { reset(animated: false) }
    }

    @objc private func updateProgress() {
        guard let transition else { reset(animated: false); return }
        let opacity = 1 - Double(min(1, max(0, transition.percentComplete * 4)))
        if opacity != appearance.controls { appearance.controls = opacity }
    }
}

/// Noninteractive layout guides keep a transport drag or a swipe through the
/// filmstrip out of UIKit's full-screen dismissal recognizer.
struct MediaControlRegion: UIViewRepresentable {
    let dismissal: MediaDismissal
    let header: Bool
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        if header { dismissal.header = view }
        else { dismissal.footer = view }
    }
}

/// Observe motion only on the affected layers. Moving a finger must not
/// rebuild the library's item index or reload previews on every display frame.
struct MediaDragLayer: ViewModifier {
    enum Layer { case controls, backdrop, media }
    @ObservedObject var dismissal: MediaDismissal
    let layer: Layer

    func body(content: Content) -> some View {
        let values = dismissal.appearance
        let lift = dismissal.infoReveal
        switch layer {
        case .controls:
            content.opacity(values.controls * Double(max(0, 1 - lift * 2)))
                .allowsHitTesting(values.controls == 1 && lift == 0)
        case .backdrop: content.opacity(values.backdrop)
        case .media:
            content.scaleEffect(values.scale).offset(values.offset).opacity(values.media)
                .visualEffect { layer, proxy in
                    layer.offset(y: -proxy.size.height * 0.24 * lift)
                }
        }
    }
}
#endif
