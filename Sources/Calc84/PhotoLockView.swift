#if os(iOS)
import SwiftUI
import CalcCore

private let lockSummary = "Blocks deletion and new MEGA and Koofr uploads. Full Files backups still include locked items."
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
        Text(lockSummary).font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
    }
}

/// Reuse native grid selection. Changes apply to one group in one vault transaction.
struct PhotoLockView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var locked = false
    @State private var selection: Set<UUID> = []
    @State private var confirming = false

    private var choices: [VaultItem] {
        vault.items.filter { $0.visible && $0.deletedAt == nil && $0.isDeletionProtected == locked }
    }

    var body: some View {
        let items = choices
        VStack(spacing: 12) {
            Picker("Show items", selection: $locked) {
                Text("Unlocked").tag(false)
                Text("Locked").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(vault.busy)
            .padding(.horizontal)
            .onChange(of: locked) { _, _ in selection.removeAll() }

            Text(lockSummary).font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            if items.isEmpty {
                ContentUnavailableView(locked ? "No Locked Items" : "No Unlocked Items",
                                       systemImage: locked ? "lock" : "lock.open")
            } else {
                MemoryGrid(sections: LibraryPresentation.sections(items, source: .captured, newestFirst: true, component: .month),
                    engine: vault.engine, columns: textSize.isAccessibilitySize ? 2 : 4, style: .contactSheet,
                    grouping: "Months", selection: selection, selecting: true, busy: vault.busy,
                    setSelection: { selection = $0 }, identity: locked ? "locked" : "unlocked",
                    open: { item in
                        guard !vault.busy else { return }
                        if !selection.insert(item.id).inserted { selection.remove(item.id) }
                    }, action: { _, _ in }, theme: theme)
                HStack {
                    Text("\(selection.count) selected").font(.subheadline)
                    Spacer()
                    Button(locked ? "Unlock" : "Lock", systemImage: locked ? "lock.open" : "lock.fill") {
                        if locked { confirming = true } else { apply(enabled: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
                    .controlSize(.large)
                    .disabled(selection.isEmpty || vault.busy)
                    .accessibilityIdentifier("photoLock.apply")
                }.padding(.horizontal).padding(.bottom, 6)
            }
        }
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .navigationTitle("Photo Lock").navigationBarTitleDisplayMode(.inline)
        .photoSafetyAlert(selection.count == 1 ? "Unlock This Item?" : "Unlock Selected Items?",
                          isPresented: $confirming, presenting: selection,
                          action: { _ in "Unlock" }, message: { _ in unlockSummary }) { ids in
            guard selection == ids else { return }
            apply(enabled: false)
        }
        .onChange(of: vault.generation) { _, _ in selection.removeAll(); confirming = false }
    }

    private func apply(enabled: Bool) {
        let ids = selection
        guard locked != enabled, !ids.isEmpty, ids.isSubset(of: Set(choices.map(\.id))) else { return }
        Task {
            if await vault.setDeletionProtection(ids, enabled: enabled) { selection.subtract(ids) }
        }
    }
}
#endif
