#if os(iOS)
import SwiftUI
import CalcCore

private struct ThemeKey: EnvironmentKey { static let defaultValue = Calc84Theme.defaultStyle }
private struct WindowSchemeKey: EnvironmentKey { static let defaultValue: ColorScheme? = nil }
extension Calc84Theme {
    var preferredScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
extension EnvironmentValues {
    fileprivate var calc84WindowScheme: ColorScheme? {
        get { self[WindowSchemeKey.self] }
        set { self[WindowSchemeKey.self] = newValue }
    }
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
    static func warning(theme: Calc84Theme) -> Color { color(.text, theme: theme) }
}

// Lists and forms can replace an inherited ToggleStyle. Tint the native switch
// itself so its white thumb stays distinct from the active track in Dark mode.
private struct MonochromeSwitch: ViewModifier {
    @Environment(\.calc84Theme) private var theme

    func body(content: Content) -> some View {
        content.toggleStyle(.switch).tint(Calc84Palette.color(.controlTrack, theme: theme))
    }
}
extension Toggle {
    func monochromeSwitch() -> some View { modifier(MonochromeSwitch()) }
}
/// No theme-dependent identity: calculations, navigation, imports and zoom survive.
/// Presented roots inherit the marker, so compact sizing is applied exactly once.
struct AppearanceRoot: ViewModifier {
    @Environment(\.colorScheme) private var windowScheme
    @AppStorage(Calc84Palette.themeKey) private var storedTheme = Calc84Theme.defaultStyle.rawValue
    private var theme: Calc84Theme { .init(storedValue: storedTheme) }
    func body(content: Content) -> some View {
        content.modifier(StudioPresentation())
            .environment(\.calc84Theme, theme)
            // A sheet can retain its previous override after switching to
            // System. Use the presenting window as its live source of truth.
            .environment(\.calc84WindowScheme, windowScheme)
            .tint(Calc84Palette.color(.accent, theme: theme))
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            .preferredColorScheme(theme.preferredScheme)
    }
}
struct SettingsScreen: ViewModifier {
    var directory = false
    @Environment(\.calc84WindowScheme) private var windowScheme
    @Environment(\.studioSize) private var scale
    @Environment(\.calc84Theme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let list = content.scrollContentBackground(.hidden).background(Calc84Palette.color(.canvas, theme: theme))
            .listStyle(.insetGrouped).listRowSpacing(0)
            .listSectionSpacing((directory ? Calc84Layout.sectionGap / 2 : Calc84Layout.sectionGap) + scale.extraTextSpacing)
            .environment(\.defaultMinListRowHeight, 56)
            // A sheet can supply its own system Dynamic Type category. Apply
            // the stored scale inside it, always relative to the original size.
            .modifier(StudioPresentation())
            // Sheets intercept this preference; keep native chrome in sync with
            // the themed surface without replacing navigation or its active work.
            .preferredColorScheme(theme.preferredScheme ?? windowScheme)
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
    var directory = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        List {
            content()
                .listRowInsets(directory ? EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16) : nil)
                .listRowBackground(Calc84Palette.color(.surface, theme: theme))
                .listRowSeparatorTint(Calc84Palette.color(.text, theme: theme).opacity(directory ? 0.14 : 0.10))
        }.modifier(SettingsScreen(directory: directory))
    }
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
    @Environment(\.calc84WindowScheme) private var windowScheme
    @AppStorage(Calc84Palette.themeKey) private var theme = Calc84Theme.defaultStyle.rawValue
    @Environment(\.dynamicTypeSize) private var size
    private var selectedTheme: Calc84Theme { Calc84Theme(storedValue: theme) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HomeIconLink()
                // Keep the size controls close at hand when the previews need three rows.
                if size.isAccessibilitySize { StudioSizeSection() }
                displayModes
                if !size.isAccessibilitySize { StudioSizeSection() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 16)
            .padding(.bottom, 24)
        }
        .background(Calc84Palette.color(.canvas, theme: selectedTheme))
        .modifier(StudioPresentation())
        .preferredColorScheme(selectedTheme.preferredScheme ?? windowScheme)
        .studioPageTitle("Appearance")
    }

    private var displayModes: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 8) {
            StudioHeading("Display mode").padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            layout {
                ForEach(Calc84Theme.allCases) { choice in
                    DisplayModeButton(mode: choice, selected: selectedTheme == choice) {
                        theme = choice.rawValue
                    }
                }
            }
            .padding(16)
            .background(Calc84Palette.color(.surface, theme: selectedTheme),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }
}
#endif
