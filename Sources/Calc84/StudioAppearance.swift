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
    private var selection: Binding<Double> {
        Binding(get: { Double(displayedSize.rawValue) }, set: { newValue in
            guard let value = StudioSize(rawValue: Int(newValue.rounded())) else { return }
            if dragSize != nil {
                dragSize = value
            } else {
                // Adjustments made without a drag, including accessibility actions.
                raw = value.rawValue
            }
        })
    }
    private func editingChanged(_ editing: Bool) {
        if editing {
            dragSize = scale
        } else if let choice = dragSize {
            raw = choice.rawValue
            dragSize = nil
        }
    }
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
                    Slider(value: selection, in: -2...4, step: 1, onEditingChanged: editingChanged)
                        .accessibilityLabel("Interface size")
                        .frame(minHeight: 44)
                        .background {
                            // Raise contrast under the translucent dark track.
                            // Keep the native thumb, stops, and interaction.
                            if #available(iOS 26.0, *), scheme == .dark {
                                Capsule().fill(valueColor.opacity(0.66))
                                    .frame(height: 5).padding(.horizontal, 1)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .accessibilityValue(Text("\(displayedSize.title), \(displayedSize.rawValue - StudioSize.ultraCompact.rawValue + 1) of \(StudioSize.allCases.count)"))
                        .accessibilityIdentifier("appearance.interfaceScale")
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
