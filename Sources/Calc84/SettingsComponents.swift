#if os(iOS)
import SwiftUI
import CalcCore

// Presentation adapted from Native Settings Kit 0.1.0. See UI/NativeSettingsKit/PROVENANCE.md.
// Host bindings and the existing AppearanceRoot remain the only owners of settings/state.
struct SettingsRow: View {
    let title: String
    let symbol: String
    let artwork: HomeIcon?
    var value: String? = nil
    var detail: String? = nil
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.studioSize) private var scale
    @Environment(\.calc84Theme) private var theme

    init(_ title: String, symbol: String, value: String? = nil, detail: String? = nil, artwork: HomeIcon? = nil) {
        self.artwork = artwork
        self.title = title; self.symbol = symbol; self.value = value; self.detail = detail
    }
    var body: some View {
        HStack(spacing: 14) {
            if let artwork {
                IconPreview(icon: artwork, corner: 7).frame(width: 28, height: 28)
            } else {
                StudioIcon(symbol: symbol, color: Calc84Palette.color(.secondary, theme: theme))
            }
            VStack(alignment: .leading, spacing: 4 + scale.extraTextSpacing) {
                let layout = size.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                layout {
                    Text(title).font(.body)
                        .foregroundStyle(Calc84Palette.color(.text, theme: theme))
                        .fixedSize(horizontal: false, vertical: true)
                    if !size.isAccessibilitySize { Spacer(minLength: 0) }
                    if let value {
                        Text(value).font(.subheadline).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, scale.metric(regular: 4, compact: 3, accessibility: size.isAccessibilitySize))
        .studioIconRow()
        .accessibilityElement(children: .combine)
    }
}

struct AppearanceSettingsCard: View {
    var onOpen: () -> Void = {}
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.studioSize) private var scale
    var body: some View {
        NavigationLink { AppearanceSettingsView().onAppear(perform: onOpen) } label: {
            HStack(spacing: 16) {
                if !size.isAccessibilitySize {
                    Calc84Artwork().frame(width: 62, height: 62).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5 + scale.extraTextSpacing) {
                    Text("Appearance").font(.title2.bold()).foregroundStyle(Calc84Palette.color(.text, theme: theme))
                    Text(theme.title + " · " + scale.title)
                        .font(.subheadline).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                }.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .padding(.vertical, scale.metric(regular: 16, compact: 14, accessibility: size.isAccessibilitySize))
                .overlay(alignment: .leading) {
                    #if targetEnvironment(simulator) && CALC84_REVIEW_B
                    Capsule().fill(Calc84Palette.color(.accent, theme: theme))
                        .frame(width: 3, height: 48).offset(x: -10).accessibilityHidden(true)
                    #endif
                }
                .accessibilityElement(children: .combine)
        }
        .accessibilityHint("Change app icon, interface size and display mode")
        .accessibilityIdentifier("settings.appearance")
    }
}

struct DisplayModeButton: View {
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.verticalSizeClass) private var heightClass
    let mode: Calc84Theme
    let selected: Bool
    let action: () -> Void

    private var check: some View {
        ZStack {
            if selected {
                Circle().fill(Calc84Palette.color(.accent, theme: theme))
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
            } else {
                Circle().strokeBorder(Calc84Palette.color(.muted, theme: theme), lineWidth: 1)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    var body: some View {
        let stacked = size.isAccessibilitySize
        let layout = stacked ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
        Button(action: action) {
            layout {
                DisplayModePreview(mode: mode)
                    .aspectRatio(4.0 / 7.0, contentMode: .fit)
                    .frame(width: stacked || heightClass == .compact ? 40 : 64)
                    .accessibilityHidden(true)
                Text(mode.title).font(.subheadline.weight(.medium))
                    .foregroundStyle(Calc84Palette.color(.text, theme: theme))
                    .multilineTextAlignment(stacked ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                if stacked { Spacer(minLength: 0) }
                check
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioTileStyle())
        .accessibilityLabel(Text(mode.title))
        .accessibilityHint(Text(mode.detail))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A schematic screen, independent of the selected mode and of any library contents.
private struct DisplayModePreview: View {
    @Environment(\.calc84Theme) private var theme
    let mode: Calc84Theme

    var body: some View {
        let outline = Calc84Palette.color(.muted, theme: theme)
        let split = mode == .system
        let darkOnly = mode == .dark
        return Canvas { context, size in
            let unit = size.width / 64
            context.scaleBy(x: unit, y: unit)
            let outer = Path(roundedRect: CGRect(x: 0.5, y: 0.5, width: 63, height: 111), cornerRadius: 13)
            context.stroke(outer, with: .color(outline), lineWidth: 1)
            let screen = Path(roundedRect: CGRect(x: 4, y: 4, width: 56, height: 104), cornerRadius: 10)
            for dark in [false, true] where split || darkOnly == dark {
                var layer = context
                if split && dark {
                    layer.clip(to: Path { path in
                        path.move(to: CGPoint(x: 60, y: 4))
                        path.addLine(to: CGPoint(x: 60, y: 108))
                        path.addLine(to: CGPoint(x: 4, y: 108))
                        path.closeSubpath()
                    })
                }
                layer.fill(screen, with: .color(dark ? .black : .white))
                for y: CGFloat in [26, 53, 70, 87] {
                    let rect = CGRect(x: 10, y: y, width: 44, height: y == 26 ? 22 : 12)
                    layer.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(Color(white: dark ? 0.18 : 0.84)))
                }
            }
            let island = Path(roundedRect: CGRect(x: 21, y: 7, width: 22, height: 6), cornerRadius: 3)
            context.fill(island, with: .color(.black))
        }
    }
}
#endif
