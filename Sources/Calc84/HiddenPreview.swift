#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

extension VaultItem {
    var isVideoPreview: Bool { UTType(contentType)?.conforms(to: .movie) == true }
    var supportsConcealment: Bool { isVideoPreview || UTType(contentType)?.conforms(to: .image) == true }
    var overviewName: String { isPreviewHidden ? (isVideoPreview ? "Hidden video" : "Hidden photo") : name }
}

/// The same fixed, opaque drawing backs SwiftUI and UICollectionView. No media input.
final class HiddenCoverView: UIView {
    private let glow = CAGradientLayer()
    private let glyph = UIImageView(image: UIImage(systemName: "eye.slash"))
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        func blue(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
            UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
        }
        let base = blue(5, 19, 41)
        backgroundColor = base
        glow.type = .radial
        glow.colors = [blue(26, 59, 108).cgColor, blue(14, 41, 82).cgColor, base.cgColor]
        glow.startPoint = CGPoint(x: 0.63, y: 0.04)
        glow.endPoint = CGPoint(x: 1.36, y: 0.8)
        layer.addSublayer(glow)
        glyph.tintColor = blue(207, 222, 245)
        glyph.contentMode = .scaleAspectFit
        addSubview(glyph)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = bounds
        let side = min(24, bounds.width * 0.25)
        glyph.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        CATransaction.commit()
    }
}

struct HiddenCover: UIViewRepresentable {
    func makeUIView(context: Context) -> HiddenCoverView { HiddenCoverView(frame: .zero) }
    func updateUIView(_ view: HiddenCoverView, context: Context) {}
}

struct RevealPrompt: View {
    let video: Bool
    let accept: (Bool) -> Void
    let cancel: () -> Void
    @State private var remember = false
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        ZStack {
            HiddenCover().ignoresSafeArea().accessibilityHidden(true)
            GeometryReader { frame in
                // Balance the sensor and Home insets around the physical center.
                // Keep the scroll fallback inside the safe area on short screens.
                let delta = frame.safeAreaInsets.top - frame.safeAreaInsets.bottom
                ViewThatFits(in: .vertical) {
                    question.fixedSize(horizontal: false, vertical: true)
                    ScrollView { question }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
                .padding(.top, max(0, -delta))
                .padding(.bottom, max(0, delta))
            }
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { cancel() }
        .onAppear { focused = true }
    }
    private var question: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(video ? "View hidden video?" : "View hidden photo?")
                .font(.headline).accessibilityAddTraits(.isHeader).accessibilityFocused($focused)
            Text(video ? "This video is hidden in your library." : "This photo is hidden in your library.")
                .font(.subheadline)
            Button { remember.toggle() } label: {
                HStack(spacing: 9) {
                    Image(systemName: remember ? "checkmark.square.fill" : "square")
                        .resizable().scaledToFit().frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text("Don’t ask again for this session")
                        .font(.subheadline).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityValue(remember ? "Checked" : "Unchecked")
            HStack(spacing: 10) {
                Button { accept(remember) } label: {
                    Text("Yes").frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color.black.opacity(0.09), in: Capsule())
                }
                Button(action: cancel) {
                    Text("No").foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color(red: 0, green: 0.39, blue: 0.83), in: Capsule())
                }.keyboardShortcut(.cancelAction)
            }.font(.headline)
        }
        .dynamicTypeSize(.large...)
        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 19).frame(maxWidth: 310)
        .foregroundStyle(Color(red: 0.03, green: 0.09, blue: 0.18))
        .background(Color(red: 0.86, green: 0.89, blue: 0.94), in: RoundedRectangle(cornerRadius: 34))
    }
}
#endif
