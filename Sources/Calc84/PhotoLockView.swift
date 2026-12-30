#if os(iOS)
import SwiftUI
import CalcCore

private let lockSummary = "Photo Lock blocks deletion and new uploads to MEGA and Koofr. Files backups still include locked items."
private let unlockSummary = "Unlocking allows deletion and restores your backup settings. Automatic uploads may resume. Never Upload stays on where you set it."

struct PhotoLockToggle: View {
    let item: VaultItem
    @EnvironmentObject private var vault: VaultModel
    @State private var confirming = false

    var body: some View {
        Toggle(isOn: Binding(get: { item.isDeletionProtected }, set: { enabled in
            if enabled { Task { await vault.setDeletionProtection([item.id], enabled: true) } }
            else { confirming = true }
        })) {
            SettingsRow("Photo Lock", symbol: "lock.fill", detail: "Prevent deletion and new cloud uploads")
        }
        .monochromeSwitch()
        .disabled(vault.busy)
        .accessibilityIdentifier("media.protect")
        .accessibilityLabel("Photo Lock")
        .accessibilityHint(lockSummary)
        .photoSafetyAlert("Unlock This Item?", isPresented: $confirming, presenting: item.id,
                          action: { _ in "Unlock" }, message: { _ in unlockSummary }) { id in
            Task { await vault.setDeletionProtection([id], enabled: false) }
        }
    }
}

private let hideSummary = "Hide Preview covers thumbnails and asks before viewing. It leaves backups and Photo Lock unchanged."
private let showSummary = "Previews will be visible in the library and albums again."

struct HidePreviewToggle: View {
    let item: VaultItem
    @EnvironmentObject private var vault: VaultModel
    @State private var confirming = false
    var body: some View {
        Toggle(isOn: Binding(get: { item.isPreviewHidden }, set: { enabled in
            if enabled { Task { await vault.setPreviewHidden([item.id], enabled: true) } }
            else { confirming = true }
        })) {
            SettingsRow("Hide Preview", symbol: "eye.slash", detail: "Cover thumbnails and ask before viewing")
        }
        .monochromeSwitch()
        .disabled(vault.busy)
        .accessibilityIdentifier("media.hidePreview")
        .accessibilityLabel("Hide Preview")
        .accessibilityHint(hideSummary)
        .photoSafetyAlert("Show Preview?", isPresented: $confirming, presenting: item.id,
                          action: { _ in "Show" }, message: { _ in showSummary }) { id in
            Task { await vault.setPreviewHidden([id], enabled: false) }
        }
    }
}

/// Reuse native grid selection. Changes apply to one group in one vault transaction.
struct PhotoLockView: View {
    private enum Mode: String {
        case photo = "Photo Lock"
        case preview = "Hide Preview"
        case cloud = "Cloud Lock"
    }
    private let mode: Mode
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize
    @StateObject private var hiddenOrder = UtilityOrder(.hidden)
    private var hiddenGrid: Bool { mode == .preview && locked }
    @State private var locked = false
    @State private var selection: Set<UUID> = []
    @State private var removal: ProtectionRequest?
    @State private var temporarySession: UUID?

    init(hiding: Bool = false, initiallyHidden: Bool = false) {
        mode = hiding ? .preview : .photo
        _locked = State(initialValue: hiding && initiallyHidden)
    }

    init(cloudLock: Bool) {
        mode = cloudLock ? .cloud : .photo
    }

    private var filters: (off: String, on: String, empty: String, icon: String) {
        switch mode {
        case .photo: ("Unlocked", "Locked", locked ? "No Locked Items" : "No Unlocked Items", locked ? "lock" : "lock.open")
        case .preview: ("Visible", "Hidden", locked ? "No Hidden Items" : "No Visible Items", locked ? "eye.slash" : "eye")
        case .cloud: ("Off", "On", locked ? "No Items With Cloud Lock On" : "No Items With Cloud Lock Off", "icloud.slash")
        }
    }

    private func instructions(empty: Bool) -> String {
        switch mode {
        case .photo: return lockSummary
        case .preview:
            if empty { return hideSummary }
            return locked
                ? "Select items and tap Show to make their previews visible again."
                : "Select items and tap Hide to cover their previews. Calc84 asks before viewing. Photo Lock and backups stay the same."
        case .cloud:
            return locked
                ? "Never Upload is on for both MEGA and Koofr. Existing copies stay in place. Files backups still include these items."
                : "Turn on Cloud Lock to block new MEGA and Koofr uploads. Photo Lock and blocks on just one service still apply here."
        }
    }

    private var action: (label: String, icon: String, identifier: String) {
        switch mode {
        case .photo: (locked ? "Unlock" : "Lock", locked ? "lock.open" : "lock.fill", "photoLock.apply")
        case .preview: (locked ? "Show" : "Hide", locked ? "eye" : "eye.slash", "preview.apply")
        case .cloud: (locked ? "Turn Off" : "Turn On", locked ? "icloud" : "icloud.slash", "cloudLock.apply")
        }
    }

    private var warning: (title: String, message: String) {
        switch mode {
        case .photo: (selection.count == 1 ? "Unlock This Item?" : "Unlock Selected Items?", unlockSummary)
        case .preview: ("Show Selected Previews?", showSummary)
        case .cloud: ("Turn Off Cloud Lock?",
                      "This clears Never Upload for both MEGA and Koofr, including choices made separately. Automatic uploads may resume unless Photo Lock is on. To keep one service blocked, use Backup Status in Details.")
        }
    }

    private var indicators: BackupIndicators {
        var result = BackupIndicators()
        if mode == .cloud {
            for provider in CloudProvider.backupProviders {
                result.excluded[provider] = vault.cloudPreferences[provider].blocked
            }
        }
        return result
    }

    private var choices: [VaultItem] {
        guard vault.unlocked else { return [] }
        if hiddenGrid { return vault.items.filter { UtilityCollection.hidden.includes($0) } }
        let providers = CloudProvider.backupProviders
        let preferences = vault.cloudPreferences
        return vault.items.filter { item in
            guard item.visible, item.deletedAt == nil else { return false }
            switch mode {
            case .preview: return item.supportsConcealment && item.isPreviewHidden == locked
            case .photo: return item.isDeletionProtected == locked
            case .cloud:
                // Photo Lock also stops uploads but is not a Never Upload choice.
                // A single-provider exclusion can only gain protection here.
                let both = providers.allSatisfy { preferences[$0].blocked.contains(item.id) }
                return both == locked
            }
        }
    }

    var body: some View {
        let items = choices
        let sections = LibraryPresentation.sections(items, source: hiddenGrid ? hiddenOrder.source : .captured,
            newestFirst: hiddenGrid ? hiddenOrder.newestFirst : true,
            manualOrder: hiddenGrid ? hiddenOrder.manualOrder : nil)
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Picker("Show items", selection: $locked) {
                    Text(filters.off).tag(false)
                    Text(filters.on).tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(vault.busy)
                if hiddenGrid {
                    UtilitySortMenu(order: hiddenOrder, sections: sections)
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal)
            .onChange(of: locked) { _, _ in selection.removeAll(); removal = nil }

            if mode == .preview {
                if let access = vault.previewAccess, vault.revealForSession {
                    TemporaryPreviewStatus(access: access, end: vault.endPreviewAccess)
                } else {
                    Button("Show Temporarily", systemImage: "eye") {
                        temporarySession = vault.generation
                    }
                    .accessibilityIdentifier("preview.temporary")
                    .disabled(vault.busy || !vault.items.contains { $0.visible && $0.isPreviewHidden && $0.deletedAt == nil })
                    .frame(minHeight: 44)
                    .frame(maxWidth: .infinity)
                    .background(Calc84Palette.color(.surface, theme: theme), in: Capsule())
                    .padding(.horizontal)
                }
            }
            Text(instructions(empty: items.isEmpty))
                .font(.footnote).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            if items.isEmpty {
                ContentUnavailableView(filters.empty, systemImage: filters.icon)
            } else {
                MemoryGrid(sections: sections,
                    engine: vault.engine, columns: textSize.isAccessibilitySize ? 2 : 3, style: .photoLibrary,
                    grouping: "Snaps", selection: selection, selecting: true, busy: vault.busy,
                    setSelection: { selection = $0 }, identity: hiddenGrid ? hiddenOrder.identity : (locked ? "locked" : "unlocked"),
                    open: { item in
                        guard !vault.busy else { return }
                        if !selection.insert(item.id).inserted { selection.remove(item.id) }
                    }, action: { _, _ in }, viewerVault: vault, theme: theme, indicators: indicators)
                HStack {
                    Text("\(selection.count) selected").font(.subheadline)
                    Spacer()
                    Button(action.label, systemImage: action.icon) {
                        let request = ProtectionRequest(ids: selection, session: vault.generation)
                        if locked { removal = request } else { apply(request, enabled: true) }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(StudioAction(accent: Calc84Palette.color(.accent, theme: theme),
                                              ink: Calc84Palette.color(.onAccent, theme: theme), radius: 24))
                    .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true)
                    .disabled(selection.isEmpty || vault.busy)
                    .accessibilityIdentifier(action.identifier)
                }.padding(.horizontal).padding(.bottom, 6)
            }
        }
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .navigationTitle(mode.rawValue).navigationBarTitleDisplayMode(textSize.isAccessibilitySize ? .inline : .large)
        .photoSafetyAlert(warning.title, isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal, action: { _ in action.label }, message: { _ in warning.message }) { request in
            apply(request, enabled: false)
        }
        .sheet(isPresented: Binding(get: { temporarySession != nil }, set: { if !$0 { temporarySession = nil } })) {
            if let session = temporarySession { TemporaryPreviewSheet(session: session) }
        }
        .onChange(of: vault.generation) { _, _ in selection.removeAll(); removal = nil; temporarySession = nil }
    }

    private func apply(_ request: ProtectionRequest, enabled: Bool) {
        Task { @MainActor in
            let ids = request.ids
            guard vault.unlocked, request.session == vault.generation, !vault.busy,
                  locked != enabled, !ids.isEmpty, selection == ids,
                  ids.isSubset(of: Set(choices.map(\.id))) else { return }
            let saved: Bool
            switch mode {
            case .preview: saved = await vault.setPreviewHidden(ids, enabled: enabled)
            case .photo: saved = await vault.setDeletionProtection(ids, enabled: enabled)
            case .cloud: saved = await vault.setCloudLock(ids, enabled: enabled)
            }
            if saved, request.session == vault.generation { selection.subtract(ids) }
        }
    }
}
#endif
