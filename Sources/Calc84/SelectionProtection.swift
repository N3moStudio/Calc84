#if os(iOS)
import SwiftUI
import CalcCore

struct ProtectionRequest: Identifiable {
    let id = UUID()
    let ids: Set<UUID>
    let session: UUID
}

/// The selection is fixed while this sheet is open. Read the current flags
/// from the vault so an unsuccessful write never looks successful.
struct SelectionProtectionSheet: View {
    let request: ProtectionRequest
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var removal: Protection?
    @State private var saving = false

    private enum Protection: String {
        case preview, photo, cloud
        var title: String {
            switch self {
            case .preview: "Hide Preview"
            case .photo: "Photo Lock"
            case .cloud: "Cloud Lock"
            }
        }
        var summary: String {
            switch self {
            case .preview: "Cover photos and videos and ask before opening them."
            case .photo: "Prevent deletion and new uploads to MEGA and Koofr."
            case .cloud: "Block new MEGA and Koofr uploads. Existing copies stay there."
            }
        }
        var question: String {
            switch self {
            case .preview: "Show Selected Previews?"
            case .photo: "Unlock Selected Items?"
            case .cloud: "Turn Off Cloud Lock?"
            }
        }
        var action: String {
            switch self {
            case .preview: "Show"
            case .photo: "Unlock"
            case .cloud: "Turn Off"
            }
        }
        var warning: String {
            switch self {
            case .preview: "Previews will be visible in the library and albums again."
            case .photo: "These items can be deleted. Automatic uploads may resume. Your separate cloud exclusions stay in place."
            case .cloud: "This clears Never Upload for both MEGA and Koofr on the selected items. Automatic uploads may resume. Photo Lock stays on where enabled."
            }
        }
    }

    private var items: [VaultItem] {
        guard vault.unlocked, vault.generation == request.session else { return [] }
        return vault.items.filter { request.ids.contains($0.id) && $0.visible && $0.deletedAt == nil }
    }
    private func enabled(_ option: Protection, for item: VaultItem) -> Bool {
        switch option {
        case .preview: item.isPreviewHidden
        case .photo: item.isDeletionProtected
        case .cloud: CloudProvider.backupProviders.allSatisfy { vault.cloudPreferences[$0].blocked.contains(item.id) }
        }
    }

    var body: some View {
        let selected = items
        let media = selected.filter(\.supportsConcealment)
        NavigationStack {
            ThemedForm {
                Section {
                    if !media.isEmpty { row(.preview, items: media) }
                    row(.photo, items: selected)
                    row(.cloud, items: selected)
                } header: {
                    Text("\(selected.count) selected")
                } footer: {
                    Text("Full backups saved to Files still include these items.")
                }
            }
            .disabled(saving || vault.busy || selected.count != request.ids.count)
            .navigationTitle("Protect").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(saving)
                }
            }
            .photoSafetyAlert(removal?.question ?? "", isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }
            ), presenting: removal, action: { $0.action }, message: { $0.warning }) { option in
                apply(option, on: false)
            }
        }
        .presentationDetents(textSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(saving)
        .onChange(of: vault.unlocked) { _, unlocked in if !unlocked { dismiss() } }
    }

    private func row(_ option: Protection, items: [VaultItem]) -> some View {
        let count = items.filter { enabled(option, for: $0) }.count
        let all = count > 0 && count == items.count
        return Toggle(isOn: Binding(get: { all }, set: { on in
            if on { apply(option, on: true) } else { removal = option }
        })) {
            VStack(alignment: .leading, spacing: 4) {
                Text(option.title).font(.body.weight(.semibold))
                if count > 0 && !all {
                    Text("On for \(count) of \(items.count)").font(.subheadline.weight(.medium))
                }
                Text(option.summary).foregroundStyle(.secondary).font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 8)
        }
        .monochromeSwitch()
        .accessibilityIdentifier("selection.protect." + option.rawValue)
    }

    private func apply(_ option: Protection, on: Bool) {
        let selection = items
        guard !saving, !vault.busy, selection.count == request.ids.count else { return }
        let targets = selection.filter { option != .preview || $0.supportsConcealment }
        // A confirmation can only remove protection from a uniform selection.
        guard !targets.isEmpty, on || targets.allSatisfy({ enabled(option, for: $0) }) else { return }
        let ids = Set(targets.map(\.id))
        saving = true
        Task { @MainActor in
            defer { saving = false }
            guard request.session == vault.generation, vault.unlocked else { return }
            let saved: Bool
            switch option {
            case .preview: saved = await vault.setPreviewHidden(ids, enabled: on)
            case .photo: saved = await vault.setDeletionProtection(ids, enabled: on)
            case .cloud: saved = await vault.setCloudLock(ids, enabled: on)
            }
            if !saved && request.session == vault.generation { dismiss() }
        }
    }
}
#endif
