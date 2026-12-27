#if os(iOS)
import SwiftUI
import UIKit
import CalcCore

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

    static func preference(in defaults: UserDefaults, systemName: String?) -> HomeIcon {
        defaults.string(forKey: "appearance.inAppIcon").flatMap(HomeIcon.init(rawValue:)) ?? installed(systemName)
    }

    func remember(in defaults: UserDefaults) {
        defaults.set(rawValue, forKey: "appearance.inAppIcon")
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
    @Published private(set) var selected: HomeIcon
    @Published private(set) var homeScreen: HomeIcon
    @Published private(set) var pending: HomeIcon?
    var supported: Bool { UIApplication.shared.supportsAlternateIcons }

    private init() {
        let name = UIApplication.shared.alternateIconName
        homeScreen = HomeIcon.installed(name)
        selected = HomeIcon.preference(in: .standard, systemName: name)
    }

    func refresh() {
        let name = UIApplication.shared.alternateIconName
        let installed = HomeIcon.installed(name)
        if homeScreen != installed { homeScreen = installed }
        let current = HomeIcon.preference(in: .standard, systemName: name)
        if current != selected { selected = current }
    }

    func choose(_ icon: HomeIcon) async throws {
        guard pending == nil else { return }
        let app = UIApplication.shared
        if supported && app.alternateIconName != icon.alternateName {
            pending = icon
            defer { refresh(); pending = nil }
            do {
                try await app.setAlternateIconName(icon.alternateName)
            } catch let error as NSError where Self.temporarilyUnavailable(error) {
                try await Task.sleep(for: .milliseconds(600))
                if app.alternateIconName != icon.alternateName {
                    guard app.applicationState == .active else { throw error }
                    try await app.setAlternateIconName(icon.alternateName)
                }
            }
            // SpringBoard can acknowledge the change before UIKit reflects the new name.
            for _ in 0..<12 {
                if app.alternateIconName == icon.alternateName { break }
                try await Task.sleep(for: .milliseconds(150))
            }
            guard app.alternateIconName == icon.alternateName else { throw IconError.notApplied }
        }
        // Save the choice only after a successful request or an explicit local-only tap.
        // A later system reset must not lose the artwork or silently trigger another change.
        chooseArtwork(icon)
    }

    func chooseArtwork(_ icon: HomeIcon) {
        icon.remember(in: .standard)
        refresh()
        CalculatorActivity.shared.reconcile()
    }

    private enum IconError: Error { case notApplied }

    static func temporarilyUnavailable(_ error: NSError) -> Bool {
        var cause: NSError? = error
        for _ in 0..<4 {
            guard let current = cause else { break }
            if current.domain == NSPOSIXErrorDomain && current.code == Int(EAGAIN) { return true }
            cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }
}

@MainActor
struct IconPreview: View {
    let icon: HomeIcon
    var corner: CGFloat = 13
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
                .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

@MainActor
struct HomeIconLink: View {
    @ObservedObject private var icons = HomeIconSelection.shared
    @Environment(\.calc84Theme) private var theme
    var body: some View {
        NavigationLink { HomeIconSettings() } label: {
            HStack(spacing: 8) {
                SettingsRow("App Icon", symbol: "app", value: icons.selected.title, artwork: icons.selected)
                Image(systemName: "chevron.forward")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(Calc84Palette.color(.surface, theme: theme),
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioTileStyle())
        .accessibilityLabel("App Icon")
        .accessibilityValue(Text(icons.selected.title))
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
    @State private var temporary = false
    @State private var attempted: HomeIcon?

    var body: some View {
        ThemedList {
            Section {
                ForEach(HomeIcon.allCases) { icon in
                    let selected = icons.selected == icon
                    Button {
                        Task {
                            do { try await icons.choose(icon) }
                            catch {
                                temporary = HomeIconSelection.temporarilyUnavailable(error as NSError)
                                attempted = icon
                                failed = true
                            }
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
                    .accessibilityValue(icons.supported && (!selected || icons.homeScreen == icon)
                                        ? "Home Screen" : "In Calc84 only")
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                    .disabled(icons.pending != nil)
                }
            } header: {
                if !icons.supported {
                    Text("This choice only changes the icon inside Calc84. iOS has disabled Home Screen changes here.")
                        .textCase(nil)
                        .accessibilityIdentifier("icon.inAppOnly")
                } else if icons.selected != icons.homeScreen {
                    Text("The Home Screen uses \(icons.homeScreen.title). Tap the checked icon to apply it again.")
                        .textCase(nil)
                        .accessibilityIdentifier("icon.systemMismatch")
                }
            }
        }
        .navigationTitle("App Icon").navigationBarTitleDisplayMode(.inline)
        .onAppear { icons.refresh() }
        .onChange(of: phase) { _, value in if value == .active { icons.refresh() } }
        .alert(temporary ? "Icon Service Unavailable" : "Couldn’t Change App Icon",
               isPresented: $failed, presenting: attempted) { icon in
            if icons.selected != icon {
                Button("Use in Calc84 only") { icons.chooseArtwork(icon) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { icon in
            if icons.selected == icon {
                Text("iOS didn’t confirm the Home Screen change. Your selection in Calc84 is unchanged.")
            } else {
                Text("iOS didn’t confirm the Home Screen change. You can still use \(icon.title) inside Calc84.")
            }
        }
    }
}
#endif
