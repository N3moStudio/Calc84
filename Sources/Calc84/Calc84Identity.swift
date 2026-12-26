#if os(iOS)
import SwiftUI
import CalcCore

@MainActor
struct Calc84Artwork: View {
    @ObservedObject private var icons = HomeIconSelection.shared
    var body: some View {
        IconPreview(icon: icons.selected).onAppear { icons.refresh() }
    }
}
struct Calc84Identity: View {
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.calc84Theme) private var theme
    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 18))
        layout {
            Calc84Artwork().frame(width: 70, height: 70).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(AppBrand.name).font(.title2.bold())
                Text(AppBrand.version).font(.subheadline).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
            }.fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 16).accessibilityElement(children: .combine)
    }
}
#endif

