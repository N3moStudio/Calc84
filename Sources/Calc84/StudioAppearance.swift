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

    static func released(at x: CGFloat, travel: ClosedRange<CGFloat>, reversed: Bool, value: Float) -> Self {
        // A finger can reach an edge before the last valueChanged callback.
        // In the interior use UIKit's thumb value, preserving the grab offset.
        if travel.lowerBound < travel.upperBound {
            if x <= travel.lowerBound { return reversed ? .largest : .ultraCompact }
            if x >= travel.upperBound { return reversed ? .ultraCompact : .largest }
        }
        return nearestStop(value)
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
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }
    var body: some View {
        Text(title).font(.headline.weight(.semibold)).foregroundStyle(.primary).textCase(nil)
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
    func studioDirectory(title: LocalizedStringKey, search: Binding<String>, largeTitle: Bool) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(largeTitle ? .large : .inline)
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
        case .primary: return accent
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
                .opacity(enabled ? 1 : 0.40)
                .studioPress(pressed)
        }
    }
}

final class StudioSizeControl: UISlider {
    var preview: ((StudioSize?) -> Void)?
    var commit: ((StudioSize) -> Void)?
    private var committed = StudioSize.ultraCompact
    private var dragging = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        minimumValue = 0
        maximumValue = Float(StudioSize.largest.stop)
        isContinuous = true
        accessibilityIdentifier = "appearance.interfaceScale"
        accessibilityLabel = String(localized: "Interface size")
        addTarget(self, action: #selector(moved), for: .valueChanged)
        display(.ultraCompact)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func display(_ size: StudioSize) {
        guard !dragging else { return }
        committed = size
        setValue(Float(size.stop), animated: false)
        accessibilityValue = size.announcement
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        dragging = true
        guard super.beginTracking(touch, with: event) else {
            dragging = false
            return false
        }
        return true
    }

    @objc private func moved() {
        let size = StudioSize.nearestStop(value)
        if dragging {
            accessibilityValue = size.announcement
            preview?(size)
        } else {
            apply(size)
        }
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        let x = touch?.location(in: self).x
        super.endTracking(touch, with: event)
        guard dragging else { return }
        dragging = false
        guard let x else { apply(.nearestStop(value)); return }
        let track = trackRect(forBounds: bounds)
        let start = thumbRect(forBounds: bounds, trackRect: track, value: minimumValue).midX
        let end = thumbRect(forBounds: bounds, trackRect: track, value: maximumValue).midX
        apply(.released(at: x, travel: min(start, end)...max(start, end),
                        reversed: effectiveUserInterfaceLayoutDirection == .rightToLeft, value: value))
    }

    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        guard dragging else { return }
        dragging = false
        display(committed)
        preview?(nil)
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
        control.tintColor = Calc84Palette.ui(.accent, theme: context.environment.calc84Theme)
        control.display(size)
    }
}

struct StudioSizeSection: View {
    @AppStorage(StudioSize.preference, store: .standard) private var raw = StudioSize.ultraCompact.rawValue
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorScheme) private var scheme
    var surface: Color
    var symbolColor: Color
    var valueColor: Color = .secondary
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
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                let header = type >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                header {
                    StudioHeading("Interface size").accessibilityAddTraits(.isHeader)
                    if type < .xxLarge { Spacer(minLength: 0) }
                    Text(displayedSize.title).foregroundStyle(valueColor)
                        .accessibilityIdentifier("appearance.scaleTitle")
                }
                HStack(spacing: 8) {
                    change(-1, icon: "textformat.size.smaller", title: "Decrease interface size")
                    StudioSizeSlider(size: scale, preview: { dragSize = $0 }, commit: { raw = $0.rawValue })
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            // Raise contrast under the translucent dark track.
                            // Keep the native thumb, stops, and interaction.
                            if #available(iOS 26.0, *), scheme == .dark {
                                Capsule().fill(valueColor.opacity(0.66))
                                    .frame(height: 5).padding(.horizontal, 1)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    change(1, icon: "textformat.size.larger", title: "Increase interface size")
                }
            }
            if scale != .standard {
                Divider()
                Button { raw = StudioSize.standard.rawValue } label: {
                    Label("Reset to Standard", systemImage: "arrow.counterclockwise")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(symbolColor)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StudioTileStyle())
                .accessibilityIdentifier("appearance.resetScale")
            }
        }
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
#endif
