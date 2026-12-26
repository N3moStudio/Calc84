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
            Label("Photo Lock", systemImage: "lock.fill")
        }
        .disabled(vault.busy)
        .accessibilityIdentifier("media.protect")
        .accessibilityHint(lockSummary)
        .photoSafetyAlert("Unlock This Item?", isPresented: $confirming, presenting: item.id,
                          action: { _ in "Unlock" }, message: { _ in unlockSummary }) { id in
            Task { await vault.setDeletionProtection([id], enabled: false) }
        }
        if item.supportsConcealment { HidePreviewToggle(item: item) }
        VStack(alignment: .leading, spacing: 6) {
            Text(lockSummary)
            if item.supportsConcealment { Text(hideSummary) }
        }
        .font(.footnote)
        .foregroundStyle(Calc84Palette.color(.muted))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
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
        })) { Label("Hide Preview", systemImage: "eye.slash") }
            .disabled(vault.busy)
            .accessibilityIdentifier("media.hidePreview")
            .accessibilityHint(hideSummary)
            .photoSafetyAlert("Show Preview?", isPresented: $confirming, presenting: item.id,
                              action: { _ in "Show" }, message: { _ in showSummary }) { id in
                Task { await vault.setPreviewHidden([id], enabled: false) }
            }
    }
}

/// Reuse native grid selection. Changes apply to one group in one vault transaction.
struct PhotoLockView: View {
    private let hiding: Bool
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var locked: Bool
    @State private var selection: Set<UUID> = []
    @State private var confirming = false

    init(hiding: Bool = false, initiallyHidden: Bool = false) {
        self.hiding = hiding
        _locked = State(initialValue: hiding && initiallyHidden)
    }

    private var previewInstructions: String {
        locked
            ? "Select items and tap Show to make their previews visible again."
            : "Select items and tap Hide to cover their previews. Calc84 asks before viewing. Photo Lock and backups stay the same."
    }

    private var choices: [VaultItem] {
        vault.items.filter {
            $0.visible && $0.deletedAt == nil &&
            (hiding ? $0.supportsConcealment && $0.isPreviewHidden == locked : $0.isDeletionProtected == locked)
        }
    }

    var body: some View {
        let items = choices
        VStack(spacing: 12) {
            Picker("Show items", selection: $locked) {
                Text(hiding ? "Visible" : "Unlocked").tag(false)
                Text(hiding ? "Hidden" : "Locked").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(vault.busy)
            .padding(.horizontal)
            .onChange(of: locked) { _, _ in selection.removeAll() }

            Text(hiding ? (items.isEmpty ? hideSummary : previewInstructions) : lockSummary)
                .font(.footnote).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            if items.isEmpty {
                ContentUnavailableView(hiding ? (locked ? "No Hidden Items" : "No Visible Items") : (locked ? "No Locked Items" : "No Unlocked Items"),
                                       systemImage: hiding ? (locked ? "eye.slash" : "eye") : (locked ? "lock" : "lock.open"))
            } else {
                MemoryGrid(sections: LibraryPresentation.sections(items, source: .captured, newestFirst: true, component: .month),
                    engine: vault.engine, columns: textSize.isAccessibilitySize ? 2 : 3, style: .contactSheet,
                    grouping: "Months", selection: selection, selecting: true, busy: vault.busy,
                    setSelection: { selection = $0 }, identity: locked ? "locked" : "unlocked",
                    open: { item in
                        guard !vault.busy else { return }
                        if !selection.insert(item.id).inserted { selection.remove(item.id) }
                    }, action: { _, _ in }, viewerVault: vault, theme: theme)
                HStack {
                    Text("\(selection.count) selected").font(.subheadline)
                    Spacer()
                    Button(hiding ? (locked ? "Show" : "Hide") : (locked ? "Unlock" : "Lock"),
                           systemImage: hiding ? (locked ? "eye" : "eye.slash") : (locked ? "lock.open" : "lock.fill")) {
                        if locked { confirming = true } else { apply(enabled: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
                    .controlSize(.large)
                    .disabled(selection.isEmpty || vault.busy)
                    .accessibilityIdentifier(hiding ? "preview.apply" : "photoLock.apply")
                }.padding(.horizontal).padding(.bottom, 6)
            }
        }
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .navigationTitle(hiding ? "Hide Preview" : "Photo Lock").navigationBarTitleDisplayMode(.inline)
        .photoSafetyAlert(hiding ? "Show Selected Previews?" : (selection.count == 1 ? "Unlock This Item?" : "Unlock Selected Items?"),
                          isPresented: $confirming, presenting: selection,
                          action: { _ in hiding ? "Show" : "Unlock" }, message: { _ in hiding ? showSummary : unlockSummary }) { ids in
            guard selection == ids else { return }
            apply(enabled: false)
        }
        .onChange(of: vault.generation) { _, _ in selection.removeAll(); confirming = false }
    }

    private func apply(enabled: Bool) {
        let ids = selection
        guard locked != enabled, !ids.isEmpty, ids.isSubset(of: Set(choices.map(\.id))) else { return }
        Task {
            let saved = hiding ? await vault.setPreviewHidden(ids, enabled: enabled)
                               : await vault.setDeletionProtection(ids, enabled: enabled)
            if saved { selection.subtract(ids) }
        }
    }
}
#endif
