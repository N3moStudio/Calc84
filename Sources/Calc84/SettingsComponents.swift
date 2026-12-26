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
                    Text(title).font(.body.weight(detail == nil ? .regular : .medium))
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
            HStack(spacing: 15) {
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
        .accessibilityHint("Change text, spacing and theme")
        .accessibilityIdentifier("settings.appearance")
    }
}

struct SettingsThemeTile: View {
    let theme: Calc84Theme
    let selected: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var size
    private var ink: Color { Calc84Palette.color(.text, theme: theme) }
    private var accent: Color { Calc84Palette.color(.accent, theme: theme) }
    private var swatch: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.body.weight(.medium)).foregroundStyle(accent)
            .accessibilityHidden(true)
    }
    @ViewBuilder private var preview: some View {
        #if targetEnvironment(simulator) && CALC84_REVIEW_B
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 4) {
                Circle().fill(accent).frame(width: 16, height: 16)
                Circle().fill(Calc84Palette.color(.secondary, theme: theme)).frame(width: 16, height: 16)
                Circle().fill(ink).frame(width: 16, height: 16)
            }.accessibilityHidden(true)
            Text(theme.title).font(.body.weight(.medium)).foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            swatch
        }
        #else
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 4) {
                Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                    ForEach(0..<3, id: \.self) { row in
                        GridRow {
                            ForEach(0..<4, id: \.self) { col in
                                Circle()
                                    .fill(col == 3 ? accent : ink.opacity(row == 0 ? 0.38 : 0.18))
                                    .frame(width: 10, height: 10)
                            }
                        }
                    }
                }.accessibilityHidden(true)
                Spacer(minLength: 0)
                swatch
            }
            Text(theme.title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        #endif
    }
    var body: some View {
        Button(action: action) {
            preview.padding(12).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .background(Calc84Palette.color(.canvas, theme: theme), in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(accent.opacity(selected ? 1 : 0.25), lineWidth: selected ? 2 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(StudioTileStyle()).accessibilityLabel(Text(theme.title))
            .accessibilityValue(Text(theme.detail)).accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
#endif
