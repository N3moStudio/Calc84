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
    static let displayScale: CGFloat = 1
    static let displayInset: CGFloat = 18
    static let displayPadding: CGFloat = 14
    static let keyHeightLimit: CGFloat = 60
    static let sectionGap: CGFloat = 16
    static let headerInset: CGFloat = 2
    static let filterSpacing: CGFloat = 4
    static let headerFont: Font = .headline
    static func keyShape(height: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
    }
    static func displayBackground(theme: Calc84Theme) -> Color { Calc84Palette.color(.surface, theme: theme) }
    #else
    static let displayScale: CGFloat = 64.0 / 52
    static let displayInset: CGFloat = 6
    static let displayPadding: CGFloat = 0
    static let keyHeightLimit: CGFloat = .greatestFiniteMagnitude
    static let sectionGap: CGFloat = 24
    static let headerInset: CGFloat = 8
    static let filterSpacing: CGFloat = 8
    static let headerFont: Font = .title2.bold()
    static func keyShape(height: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: height / 2, style: .circular)
    }
    static func displayBackground(theme: Calc84Theme) -> Color { .clear }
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
        return size.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 128), spacing: 12)]
        #endif
    }
    var body: some View {
        ThemedList {
            StudioSizeSection(surface: Calc84Palette.color(.surface, theme: selectedTheme),
                              symbolColor: Calc84Palette.color(.secondary, theme: selectedTheme),
                              valueColor: Calc84Palette.color(.muted, theme: selectedTheme))
            Section { HomeIconLink() }
            Section {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Calc84Theme.allCases) { choice in
                        SettingsThemeTile(theme: choice, selected: Calc84Theme(storedValue: theme) == choice) {
                            theme = choice.rawValue
                        }
                    }
                }.padding(.vertical, 8)
            } header: { StudioHeading("Theme") }
            Section {
                Button("Reset Appearance") { theme = Calc84Theme.defaultStyle.rawValue }
                    .buttonStyle(StudioAction(kind: .secondary, radius: CGFloat(selectedTheme.cornerRadius), compact: true, leading: true))
            }
        }.navigationTitle("Appearance").navigationBarTitleDisplayMode(.inline)
    }
}
#endif
