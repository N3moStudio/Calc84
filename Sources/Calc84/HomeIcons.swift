#if os(iOS)
import SwiftUI
import UIKit

enum HomeIcon: String, CaseIterable, Identifiable, Sendable {
    case division = "Division"
    case folded = "Folded84"
    case keys = "FourKeys"
    case equals = "CEquals"
    case bars = "TwinBars"
    case split = "Split84"
    case classic = "Classic"

    var id: String { rawValue }
    var alternateName: String? { self == .division ? nil : rawValue }
    var title: String {
        switch self {
        case .division: "Division"
        case .folded: "Folded 84"
        case .keys: "Four Keys"
        case .equals: "C Equals"
        case .bars: "Twin Bars"
        case .split: "Split 84"
        case .classic: "Original 84"
        }
    }

    static func installed(_ name: String?) -> HomeIcon {
        name.flatMap(Self.init(rawValue:)) ?? .division
    }

    var previewURL: URL? {
        Bundle.module.url(forResource: self == .division ? "Calc84Icon" : rawValue,
                          withExtension: "png", subdirectory: self == .division ? "Resources" : "Resources/Icons")
    }
}

/// The installed icon belongs to iOS. Never issue an icon change on launch, reset or unlock.
@MainActor
final class HomeIconSelection: ObservableObject {
    static let shared = HomeIconSelection()
    @Published private(set) var selected = HomeIcon.installed(UIApplication.shared.alternateIconName)
    @Published private(set) var pending: HomeIcon?
    var supported: Bool { UIApplication.shared.supportsAlternateIcons }

    func refresh() {
        let current = HomeIcon.installed(UIApplication.shared.alternateIconName)
        if current != selected { selected = current }
    }

    func choose(_ icon: HomeIcon) async throws {
        guard supported, pending == nil, icon != selected else { return }
        pending = icon
        defer { refresh(); pending = nil }
        try await UIApplication.shared.setAlternateIconName(icon.alternateName)
    }
}

@MainActor
struct IconPreview: View {
    let icon: HomeIcon
    private static let images: [HomeIcon: UIImage] = {
        var images: [HomeIcon: UIImage] = [:]
        for item in HomeIcon.allCases {
            if let path = item.previewURL?.path {
                images[item] = UIImage(contentsOfFile: path)
            }
        }
        return images
    }()

    var body: some View {
        if let image = Self.images[icon] {
            Image(uiImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

@MainActor
struct HomeIconLink: View {
    @ObservedObject private var icons = HomeIconSelection.shared
    var body: some View {
        NavigationLink { HomeIconSettings() } label: {
            SettingsRow("App Icon", symbol: "app.dashed", value: icons.selected.title)
        }
        .accessibilityIdentifier("appearance.appIcon")
        .onAppear { icons.refresh() }
    }
}

@MainActor
struct HomeIconSettings: View {
    @ObservedObject private var icons = HomeIconSelection.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.calc84Theme) private var theme
    @State private var failed = false

    var body: some View {
        ThemedList {
            Section {
                ForEach(HomeIcon.allCases) { icon in
                    let selected = icons.selected == icon
                    Button {
                        Task {
                            do { try await icons.choose(icon) }
                            catch { failed = true }
                        }
                    } label: {
                        HStack(spacing: 14) {
                            IconPreview(icon: icon).frame(width: 48, height: 48)
                            Text(icon.title).font(.body.weight(selected ? .semibold : .regular))
                                .foregroundStyle(Calc84Palette.color(.text, theme: theme))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            if icons.pending == icon {
                                ProgressView().controlSize(.small)
                            } else if selected {
                                Image(systemName: "checkmark").font(.body.bold())
                                    .foregroundStyle(Calc84Palette.color(.accent, theme: theme))
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(StudioAction(kind: .row))
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] + 62 }
                    .accessibilityLabel(icon.title)
                    .accessibilityIdentifier("icon." + icon.rawValue)
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .disabled(!icons.supported || icons.pending != nil)
                }
            } footer: {
                if !icons.supported {
                    Text("This installation only supports the default app icon.")
                        .accessibilityIdentifier("icon.unsupported")
                }
            }
        }
        .navigationTitle("App Icon").navigationBarTitleDisplayMode(.inline)
        .onAppear { icons.refresh() }
        .onChange(of: phase) { _, value in if value == .active { icons.refresh() } }
        .alert("Couldn’t Change App Icon", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: { Text("iOS didn’t apply the change. Try again when the app is active.") }
    }
}
#endif
