// N3mo Studio • Shared interface sizing and Settings presentation
// Sizing logic adapted from Elsepin's MIT-licensed AppearancePolicy and AppearancePresentation.
// Copyright (c) 2026 N3mo Studio. See StudioNotices.md for credits and scope.
import Foundation

enum StudioSize: Int, CaseIterable, Sendable {
    case ultraCompact = -2, extraCompact = -1, compact = 0, small, standard, large, largest
    // Local to this app’s standard preferences.
    static let preference = "personal.studio.interfaceSize.v1"
    static func read(_ raw: Int) -> Self { Self(rawValue: raw) ?? .ultraCompact }

    var title: String {
        switch self {
        case .ultraCompact: return "Ultra compact"
        case .extraCompact: return "Extra compact"
        case .compact: return "Compact"
        case .small: return "Small"
        case .standard: return "Standard"
        case .large: return "Large"
        case .largest: return "Largest"
        }
    }

    // Elsepin Standard is one category below the system. Never reduce accessibility sizes.
    func category(_ index: Int, accessibility: Bool) -> Int {
        guard !accessibility, (0...6).contains(index) else { return index }
        return min(6, max(0, index + rawValue - 3))
    }
    var compactSteps: Int { max(0, -rawValue) }
    var extraTextSpacing: CGFloat {
        CGFloat(max(0, Self.standard.rawValue - max(0, rawValue) - compactSteps)) * 2
    }
    func metric(regular: CGFloat, compact: CGFloat, step: CGFloat = 1, accessibility: Bool) -> CGFloat {
        guard rawValue <= 0, !accessibility else { return regular }
        return max(0, compact - CGFloat(compactSteps) * step)
    }
    func adjusted(by step: Int) -> Self? {
        guard step == -1 || step == 1 else { return nil }
        return Self(rawValue: rawValue + step)
    }

    // Persist the original -2...4 values. Use zero-based stops on the control
    // so halfway positions round consistently on both sides of Compact.
    var stop: Int { rawValue - Self.ultraCompact.rawValue }
    var announcement: String { "\(title), \(stop + 1) of \(Self.allCases.count)" }

    static func nearestStop(_ position: Float) -> Self {
        guard position.isFinite else { return .ultraCompact }
        let bounded = min(max(position, 0), Float(Self.largest.stop))
        return read(Int(bounded.rounded()) + Self.ultraCompact.rawValue)
    }

    // Project the finger onto the thumb's real travel. Tracking both centers
    // also handles mirrored sliders without guessing which end is smaller.
    static func position(at x: CGFloat, minimum: CGFloat, maximum: CGFloat) -> Float? {
        guard x.isFinite, minimum.isFinite, maximum.isFinite, minimum != maximum else { return nil }
        let fraction = min(max((x - minimum) / (maximum - minimum), 0), 1)
        return Float(fraction) * Float(largest.stop)
    }
}

// Each app supplies only fixed directory titles and synonyms. No personal contents are indexed.
struct StudioQuery {
    private let words: [String]
    init(_ text: String) { words = text.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
    var isEmpty: Bool { words.isEmpty }
    func matches(_ terms: String) -> Bool {
        words.allSatisfy { terms.localizedStandardContains($0) }
    }
}

#if os(iOS)
import SwiftUI
import UIKit

extension StudioSize {
    func relative(to original: DynamicTypeSize) -> DynamicTypeSize {
        let types: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        guard !original.isAccessibilitySize, let index = types.firstIndex(of: original) else { return original }
        return types[category(index, accessibility: false)]
    }
}

private struct StudioScaleKey: EnvironmentKey { static let defaultValue = StudioSize.ultraCompact }
private struct StudioOriginalKey: EnvironmentKey { static let defaultValue: DynamicTypeSize? = nil }

extension EnvironmentValues {
    var studioSize: StudioSize {
        get { self[StudioScaleKey.self] }
        set { self[StudioScaleKey.self] = newValue }
    }
    fileprivate var studioOriginal: DynamicTypeSize? {
        get { self[StudioOriginalKey.self] }
        set { self[StudioOriginalKey.self] = newValue }
    }
}

struct StudioPresentation: ViewModifier {
    @AppStorage(StudioSize.preference, store: .standard) private var raw = StudioSize.ultraCompact.rawValue
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.studioOriginal) private var original
    func body(content: Content) -> some View {
        let base = original ?? size
        let scale = StudioSize.read(raw)
        content.fontDesign(.rounded)
            .dynamicTypeSize(scale.relative(to: base))
            .environment(\.studioOriginal, base)
            .environment(\.studioSize, scale)
    }
}

struct StudioHeading: View {
    @Environment(\.calc84Theme) private var theme
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }
    var body: some View {
        Text(title).font(.headline.weight(.semibold))
            .foregroundStyle(Calc84Palette.color(.muted, theme: theme)).textCase(nil)
    }
}

private struct StudioPageTitle: ViewModifier {
    let title: LocalizedStringKey
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        content.navigationTitle(title)
            .navigationBarTitleDisplayMode(heightClass == .compact || size >= .xxLarge ? .inline : .large)
    }
}

struct StudioIcon: View {
    let symbol: String
    let color: Color
    var body: some View {
        Image(systemName: symbol)
            .resizable().scaledToFit().font(.body.weight(.medium))
            .foregroundStyle(color)
            .frame(width: 20, height: 20)
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
    }
}

extension View {
    // Apply on the row itself. Artwork cards have their own insets.
    func studioIconRow() -> some View {
        frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 42 }
    }
    func studioPageTitle(_ title: LocalizedStringKey) -> some View {
        modifier(StudioPageTitle(title: title))
    }
    func studioDirectory(title: LocalizedStringKey, search: Binding<String>) -> some View {
        studioPageTitle(title)
            .searchable(text: search, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Find a setting")
            .contentMargins(.top, 8, for: .scrollContent)
    }
}

private struct StudioPress: ViewModifier {
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.opacity(pressed ? 0.78 : 1)
            .scaleEffect(pressed && !reduceMotion ? 0.975 : 1)
            .animation(reduceMotion ? nil : .smooth(duration: 0.16), value: pressed)
    }
}

extension View {
    func studioPress(_ pressed: Bool) -> some View { modifier(StudioPress(pressed: pressed)) }
}

struct StudioTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.studioPress(configuration.isPressed)
    }
}

struct StudioAction: ButtonStyle {
    enum Kind { case primary, secondary, destructive, row }
    var kind: Kind = .primary
    var accent: Color = .accentColor
    var ink: Color = .white
    var radius: CGFloat = 13
    var compact = false
    var leading = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    private var danger: Color {
        scheme == .dark ? Color(red: 1, green: 0.604, blue: 0.678) : Color(red: 0.71, green: 0.133, blue: 0.263)
    }
    private var foreground: Color {
        switch kind {
        case .primary: return ink
        case .destructive: return danger
        case .secondary, .row: return .primary
        }
    }
    private var fill: Color {
        switch kind {
        // Keep the label opaque on a disabled action. Fading both layers
        // separately left dark gray text over a slightly lighter gray button.
        case .primary: return enabled ? accent : accent.opacity(scheme == .dark ? 0.52 : 0.60)
        case .destructive: return danger.opacity(0.09)
        case .secondary: return .primary.opacity(0.07)
        case .row: return .clear
        }
    }
    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let pressed = enabled && configuration.isPressed
        if kind == .row {
            configuration.label
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .opacity(enabled ? (pressed ? 0.62 : 1) : 0.40)
        } else {
            configuration.label
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
                .padding(.horizontal, 13)
                .frame(minHeight: compact ? 44 : 48)
                .foregroundStyle(foreground)
                .background(fill, in: shape)
                .contentShape(shape)
                .opacity(enabled || kind == .primary ? 1 : 0.40)
                .studioPress(pressed)
        }
    }
}

final class StudioSizeControl: UISlider, UIGestureRecognizerDelegate {
    var preview: ((StudioSize?) -> Void)?
    var commit: ((StudioSize) -> Void)?
    private var committed = StudioSize.ultraCompact
    private var dragging = false
    private let slide = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        minimumValue = 0
        maximumValue = Float(StudioSize.largest.stop)
        isContinuous = true
        accessibilityIdentifier = "appearance.interfaceScale"
        accessibilityLabel = String(localized: "Interface size")
        slide.maximumNumberOfTouches = 1
        slide.delegate = self
        slide.addTarget(self, action: #selector(drag(_:)))
        tap.addTarget(self, action: #selector(pick(_:)))
        tap.require(toFail: slide)
        addGestureRecognizer(slide)
        addGestureRecognizer(tap)
        display(.ultraCompact)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func display(_ size: StudioSize) {
        guard !dragging else { return }
        committed = size
        setValue(Float(size.stop), animated: false)
        accessibilityValue = size.announcement
    }

    // Native appearance and adjustable accessibility, with one owner of
    // physical input. A late valueChanged must never overwrite a release.
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool { false }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === slide {
            let v = slide.velocity(in: self)
            return isEnabled && abs(v.x) > abs(v.y)
        }
        if gestureRecognizer === tap { return isEnabled }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === slide && otherGestureRecognizer.view?.isDescendant(of: self) == true
    }

    private func position(_ gesture: UIGestureRecognizer) -> Float? {
        let track = trackRect(forBounds: bounds)
        let a = thumbRect(forBounds: bounds, trackRect: track, value: minimumValue).midX
        let b = thumbRect(forBounds: bounds, trackRect: track, value: maximumValue).midX
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        return StudioSize.position(at: gesture.location(in: self).x,
                                   minimum: rtl ? max(a, b) : min(a, b),
                                   maximum: rtl ? min(a, b) : max(a, b))
    }

    @objc private func pick(_ gesture: UITapGestureRecognizer) {
        if isEnabled, !dragging, let position = position(gesture) {
            apply(.nearestStop(position))
        }
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            if isEnabled, let position = position(gesture) { previewPosition(position) }
        case .ended:
            finishDrag(at: isEnabled ? position(gesture) : nil)
        case .cancelled, .failed:
            finishDrag(at: nil)
        default: break
        }
    }

    func previewPosition(_ position: Float) {
        dragging = true
        setValue(position, animated: false)
        let size = StudioSize.nearestStop(position)
        accessibilityValue = size.announcement
        preview?(size)
    }

    func finishDrag(at position: Float?) {
        guard dragging else { return }
        dragging = false
        apply(position.map { StudioSize.nearestStop($0) } ?? committed)
    }

    private func apply(_ size: StudioSize) {
        let changed = size != committed
        display(size)
        preview?(nil)
        if changed { commit?(size) }
    }

    override func accessibilityIncrement() {
        if isEnabled, !dragging, let next = committed.adjusted(by: 1) { apply(next) }
    }
    override func accessibilityDecrement() {
        if isEnabled, !dragging, let next = committed.adjusted(by: -1) { apply(next) }
    }
}

private struct StudioSizeSlider: UIViewRepresentable {
    let size: StudioSize
    let preview: (StudioSize?) -> Void
    let commit: (StudioSize) -> Void

    func makeUIView(context: Context) -> StudioSizeControl { StudioSizeControl(frame: .zero) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: StudioSizeControl, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite else { return nil }
        return CGSize(width: width, height: max(44, uiView.intrinsicContentSize.height))
    }
    func updateUIView(_ control: StudioSizeControl, context: Context) {
        control.preview = preview
        control.commit = commit
        control.isEnabled = context.environment.isEnabled
        control.tintColor = Calc84Palette.ui(.controlTrack, theme: context.environment.calc84Theme)
        control.display(size)
    }
}

struct StudioSizeSection: View {
    @AppStorage(StudioSize.preference, store: .standard) private var raw = StudioSize.ultraCompact.rawValue
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    @Environment(\.calc84Theme) private var theme
    // Applying Dynamic Type while a finger is on the slider moves the
    // track under it. Preview the stop locally and reflow on release.
    @State private var dragSize: StudioSize?
    private var scale: StudioSize { .read(raw) }
    private var displayedSize: StudioSize { dragSize ?? scale }
    private func change(_ step: Int, icon: String, title: LocalizedStringKey) -> some View {
        let next = scale.adjusted(by: step)
        return Button {
            if let next { raw = next.rawValue }
        } label: {
            Image(systemName: icon)
                .opacity(next == nil ? 0.5 : 1)
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier(step < 0 ? "appearance.decrease" : "appearance.increase")
        .disabled(next == nil)
    }
    private var sizeAndReset: some View {
        let stacked = type >= .xLarge
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ZStack(alignment: .leading) {
                // Reserve the longest title's height even when a stop wraps.
                Text(StudioSize.extraCompact.title).hidden().accessibilityHidden(true)
                Text(displayedSize.title).accessibilityIdentifier("appearance.scaleTitle")
            }
            .font(.body.weight(.medium))
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 44)
            if scale != .standard {
                if !stacked { Spacer(minLength: 0) }
                Button { raw = StudioSize.standard.rawValue } label: {
                    Label("Reset to Standard", systemImage: "arrow.counterclockwise")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Calc84Palette.color(.accent, theme: theme))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(StudioTileStyle())
                .accessibilityLabel("Reset to Standard")
                .accessibilityIdentifier("appearance.resetScale")
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioHeading("Interface size").padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                sizeAndReset
                HStack(spacing: 8) {
                    change(-1, icon: "textformat.size.smaller", title: "Decrease interface size")
                    StudioSizeSlider(size: scale, preview: { dragSize = $0 }, commit: { raw = $0.rawValue })
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            // Give the translucent unfilled track contrast in both modes.
                            // Keep the native thumb, stops, and interaction.
                            if #available(iOS 26.0, *) {
                                Capsule().fill(Calc84Palette.color(.muted, theme: theme)
                                    .opacity(scheme == .dark ? 0.5 : 0.7))
                                    .frame(height: 5).padding(.horizontal, 1)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    change(1, icon: "textformat.size.larger", title: "Increase interface size")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Calc84Palette.color(.surface, theme: theme),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }
}
#endif
