#if os(iOS)
import SwiftUI
import CalcCore

private struct ThemeKey: EnvironmentKey { static let defaultValue = Calc84Theme.bloom }
extension EnvironmentValues {
    var calc84Theme: Calc84Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } }
}
extension DynamicTypeSize {
    var nativeCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
}
/// The denser design is compiled solely for simulator comparison captures.
/// Interface size is independent of the simulator layout comparison.
enum Calc84Layout {
    #if targetEnvironment(simulator) && CALC84_REVIEW_B
    static let sectionGap: CGFloat = 16
    static let headerInset: CGFloat = 2
    static let filterSpacing: CGFloat = 4
    static let headerFont: Font = .headline
    #else
    static let sectionGap: CGFloat = 24
    static let headerInset: CGFloat = 8
    static let filterSpacing: CGFloat = 8
    static let headerFont: Font = .title2.bold()
    #endif
}

enum Calc84Palette {
    static let themeKey = "arithen.theme.v1"
    static let surfaceKey = "arithen.surface.v1"
    static var theme: Calc84Theme { .init(storedValue: UserDefaults.standard.string(forKey: themeKey)) }
    static func ui(_ ink: Calc84Theme.Ink, theme: Calc84Theme = theme) -> UIColor {
        UIColor { traits in
            let hex = theme.hex(ink, dark: theme.isDark(systemDark: traits.userInterfaceStyle == .dark))
            return UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
    }
    static func color(_ ink: Calc84Theme.Ink, theme: Calc84Theme = theme) -> Color { Color(uiColor: ui(ink, theme: theme)) }
    static func warning(theme: Calc84Theme) -> Color {
        Color(uiColor: UIColor { traits in
            theme.isDark(systemDark: traits.userInterfaceStyle == .dark)
                ? UIColor(red: 1, green: 0.624, blue: 0.584, alpha: 1)
                : UIColor(red: 0.639, green: 0.216, blue: 0.243, alpha: 1)
        })
    }
}
/// No theme-dependent identity: calculations, navigation, imports and zoom survive.
/// Presented roots inherit the marker, so compact sizing is applied exactly once.
struct AppearanceRoot: ViewModifier {
    @AppStorage(Calc84Palette.themeKey) private var storedTheme = Calc84Theme.defaultStyle.rawValue
    private var theme: Calc84Theme { .init(storedValue: storedTheme) }
    func body(content: Content) -> some View {
        content.modifier(StudioPresentation())
            .environment(\.calc84Theme, theme)
            .tint(Calc84Palette.color(.accent, theme: theme))
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            .preferredColorScheme(theme.colorMode == "system" ? nil : theme.colorMode == "dark" ? .dark : .light)
    }
}
struct SettingsScreen: ViewModifier {
    @Environment(\.studioSize) private var scale
    @Environment(\.calc84Theme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let list = content.scrollContentBackground(.hidden).background(Calc84Palette.color(.canvas, theme: theme))
            .listStyle(.insetGrouped).listRowSpacing(0)
            .listSectionSpacing((theme == .porcelain ? 28 : Calc84Layout.sectionGap) + scale.extraTextSpacing)
            .environment(\.defaultMinListRowHeight, 56)
            // A sheet can supply its own system Dynamic Type category. Apply
            // the stored scale inside it, always relative to the original size.
            .modifier(StudioPresentation())
            // Sheets intercept this preference; keep native chrome in sync with
            // the themed surface without replacing navigation or its active work.
            .preferredColorScheme(theme.colorMode == "system" ? nil : theme.colorMode == "dark" ? .dark : .light)
        if #available(iOS 26.0, *) {
            list
        } else {
            list.toolbarBackground(Calc84Palette.color(.surface, theme: theme), for: .navigationBar)
                .toolbarBackground(reduceTransparency || contrast == .increased ? .visible : .automatic, for: .navigationBar)
        }
    }
}
extension View {
    func settingsScreen() -> some View { modifier(SettingsScreen()) }
    func settingsRows() -> some View { listRowBackground(Calc84Palette.color(.surface)) }
}
/// Only app-owned lists/forms are themed; system pickers and share sheets stay native.
struct ThemedList<Content: View>: View {
    @Environment(\.calc84Theme) private var theme
    @ViewBuilder var content: () -> Content
    var body: some View { List { content().listRowBackground(Calc84Palette.color(.surface, theme: theme)).listRowSeparatorTint(Calc84Palette.color(.text, theme: theme).opacity(0.10)) }.settingsScreen() }
}
struct ThemedForm<Content: View>: View {
    @Environment(\.calc84Theme) private var theme
    @ViewBuilder var content: () -> Content
    var body: some View { Form { content().listRowBackground(Calc84Palette.color(.surface, theme: theme)).listRowSeparatorTint(Calc84Palette.color(.text, theme: theme).opacity(0.10)) }.settingsScreen() }
}

struct FloatingLibraryBar: ViewModifier {
    func body(content: Content) -> some View { content.modifier(Calc84Glass(tint: .clear, shape: Capsule(), interactive: false)) }
}
struct AppearanceSettingsView: View {
    @AppStorage(Calc84Palette.themeKey) private var theme = Calc84Theme.defaultStyle.rawValue
    @Environment(\.dynamicTypeSize) private var size
    private var selectedTheme: Calc84Theme { Calc84Theme(storedValue: theme) }
    private var columns: [GridItem] {
        #if targetEnvironment(simulator) && CALC84_REVIEW_B
        return [GridItem(.flexible())]
        #else
        return size >= .xxLarge ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 168), spacing: 8)]
        #endif
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                AppearanceSample(theme: selectedTheme)
                StudioSizeSection(surface: Calc84Palette.color(.surface, theme: selectedTheme),
                                  symbolColor: Calc84Palette.color(.secondary, theme: selectedTheme),
                                  valueColor: Calc84Palette.color(.muted, theme: selectedTheme))
                    .padding(.horizontal, 16)
                VStack(alignment: .leading, spacing: 8) {
                    StudioHeading("Theme").accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(Calc84Theme.allCases) { choice in
                            SettingsThemeTile(theme: choice, selected: selectedTheme == choice) {
                                theme = choice.rawValue
                            }
                        }
                    }
                    Button("Reset Appearance") { theme = Calc84Theme.defaultStyle.rawValue }
                        .buttonStyle(StudioAction(kind: .secondary, radius: 16, compact: true))
                }
                .padding(.horizontal, 16)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 24)
        }
        .background(Calc84Palette.color(.canvas, theme: selectedTheme))
        .modifier(StudioPresentation())
        .preferredColorScheme(selectedTheme.colorMode == "system" ? nil : selectedTheme.colorMode == "dark" ? .dark : .light)
        .navigationTitle("Appearance").navigationBarTitleDisplayMode(.inline)
    }
}

/// Public preview shared with the Library. It never receives a calculation or a vault.
private struct AppearanceSample: View {
    let theme: Calc84Theme
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .largeTitle) private var resultSize: CGFloat = 56

    var body: some View {
        let accent = Calc84Palette.color(.accent, theme: theme)
        let ink = Calc84Palette.color(.text, theme: theme)
        let canvas = Calc84Palette.color(.canvas, theme: theme)
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(theme.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text("Current theme"))
                    .accessibilityValue(Text(theme.title))
                    .accessibilityIdentifier("appearance.currentTheme")
                HomeIconLink()
            }
            Spacer(minLength: 0)
            if !size.isAccessibilitySize {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(verbatim: "128 + 36").font(.headline.weight(.medium))
                    Text(verbatim: "164")
                        .font(.system(size: resultSize, weight: .regular, design: .rounded))
                        .monospacedDigit()
                }
                .lineLimit(1).minimumScaleFactor(0.65)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Sample calculation")
                .accessibilityValue("128 plus 36 equals 164")
                .accessibilityIdentifier("appearance.sample")
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 24).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            canvas
            if !solid && contrast != .increased {
                RadialGradient(colors: [accent.opacity(0.23), accent.opacity(0.08), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 340)
                LinearGradient(colors: [accent.opacity(0.12), .clear],
                               startPoint: .topTrailing, endPoint: .bottomLeading)
            }
        }
    }
}
#endif
