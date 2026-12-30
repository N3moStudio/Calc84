#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

extension VaultItem {
    var isVideoPreview: Bool { UTType(contentType)?.conforms(to: .movie) == true }
    var supportsConcealment: Bool { isVideoPreview || UTType(contentType)?.conforms(to: .image) == true }
    var overviewName: String { isPreviewHidden ? (isVideoPreview ? "Hidden video" : "Hidden photo") : name }
}

/// The same opaque drawing backs SwiftUI and UICollectionView. No media input.
final class HiddenCoverView: UIView {
    private var appliedTheme: Calc84Theme?
    private let glyph = UIImageView(image: UIImage(systemName: "eye.slash"))
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        glyph.contentMode = .scaleAspectFit
        addSubview(glyph)
        apply(theme: .defaultStyle)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func apply(theme: Calc84Theme) {
        guard theme != appliedTheme else { return }
        appliedTheme = theme
        UIView.performWithoutAnimation {
            backgroundColor = Calc84Palette.ui(.surface, theme: theme)
            glyph.tintColor = Calc84Palette.ui(.muted, theme: theme)
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let side = min(24, bounds.width * 0.25)
        glyph.frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        CATransaction.commit()
    }
}

struct HiddenCover: UIViewRepresentable {
    @Environment(\.calc84Theme) private var theme
    func makeUIView(context: Context) -> HiddenCoverView {
        let view = HiddenCoverView(frame: .zero)
        view.apply(theme: theme)
        return view
    }
    func updateUIView(_ view: HiddenCoverView, context: Context) { view.apply(theme: theme) }
}

struct RevealPrompt: View {
    @Environment(\.calc84Theme) private var theme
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
                    Text("Show all previews this session")
                        .font(.subheadline).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityValue(remember ? "Checked" : "Unchecked")
            .accessibilityHint("Show hidden thumbnails and skip prompts until you lock or leave Calc84.")
            HStack(spacing: 10) {
                Button { accept(remember) } label: {
                    Text("Yes").frame(maxWidth: .infinity, minHeight: 48)
                        .background(Calc84Palette.color(.text, theme: theme).opacity(0.09), in: Capsule())
                }
                Button(action: cancel) {
                    Text("No").foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 48)
                        .background(Color(red: 0, green: 0.39, blue: 0.83), in: Capsule())
                }.keyboardShortcut(.cancelAction)
            }.font(.headline)
        }
        .dynamicTypeSize(.large...)
        .buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 19).frame(maxWidth: 310)
        .foregroundStyle(Calc84Palette.color(.text, theme: theme))
        .background(Calc84Palette.color(.canvas, theme: theme), in: RoundedRectangle(cornerRadius: 34))
    }
}
#endif
