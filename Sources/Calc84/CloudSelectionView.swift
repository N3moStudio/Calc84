#if os(iOS)
import SwiftUI
import CalcCore

struct CloudPolicySection: View {
    let provider: CloudProvider
    @EnvironmentObject private var vault: VaultModel
    private var policy: CloudBackupPolicy { vault.cloudPreferences[provider] }
    var body: some View {
        Section {
            Picker("Upload mode", selection: Binding(get: { policy.mode }, set: { mode in
                var next = policy; next.mode = mode
                Task { _ = await vault.saveCloudPolicy(next, provider: provider) }
            })) {
                Text("Manual selection").tag(CloudBackupPolicy.Mode.manual)
                Text("Automatic · all eligible").tag(CloudBackupPolicy.Mode.automatic)
            }
            if policy.mode == .manual {
                NavigationLink("Choose Items · \(policy.itemIDs(in: vault.items).count)") {
                    CloudSelectionView(provider: provider, blocking: false)
                }
            }
            NavigationLink("Never Upload · \(policy.blocked.count)") {
                CloudSelectionView(provider: provider, blocking: true)
            }
            Text("\(policy.itemIDs(in: vault.items).count) eligible items").foregroundStyle(Calc84Palette.color(.muted))
        } header: { Text("What goes to " + provider.title) } footer: {
            Text("In Manual selection, choose items and tap Back Up to \(provider.title). Automatic mode backs up all eligible items after changes while Calc84 is open and unlocked. Photo Lock and Never Upload block new uploads in either mode. Separately imported copies have their own settings. Recently Deleted is excluded. Older cloud backups are not erased. Files backups still contain the full library.")
        }.disabled(vault.busy)
    }
}

struct CloudSelectionView: View {
    let provider: CloudProvider
    let blocking: Bool
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var selection: Set<UUID> = []
    @State private var loaded = false
    private var choices: [VaultItem] {
        vault.items.filter { $0.visible && $0.deletedAt == nil
            && (blocking || (!$0.isDeletionProtected && !vault.cloudPreferences[provider].blocked.contains($0.id))) }
    }
    var body: some View {
        VStack(spacing: 12) {
            Text(blocking ? "Checked items will never be included in future \(provider.title) uploads unless you unblock them." : "Check the items to include in \(provider.title) backups. New imports stay unselected.")
                .font(.subheadline).foregroundStyle(Calc84Palette.color(.muted)).padding(.horizontal)
            HStack {
                Text("\(selection.count) selected").font(.headline)
                Spacer()
                Menu("Selection") {
                    Button("Select All") { selection.formUnion(choices.map(\.id)) }
                    Button("Clear Visible Selection") { selection.subtract(choices.map(\.id)) }
                }.frame(minHeight: 44)
            }.padding(.horizontal)
            if choices.isEmpty {
                ContentUnavailableView("No eligible items", systemImage: "photo.on.rectangle",
                    description: Text("Import items first. Locked and blocked items are hidden from manual selection."))
            } else {
                MemoryGrid(sections: LibraryPresentation.sections(choices, source: .captured, newestFirst: true, component: .month),
                    engine: vault.engine, columns: textSize.isAccessibilitySize ? 2 : 4, style: .contactSheet, grouping: "Months",
                    selection: selection, selecting: true, busy: vault.busy, setSelection: { selection = $0 },
                    identity: provider.rawValue + String(blocking), open: { item in
                        if !selection.insert(item.id).inserted { selection.remove(item.id) }
                    }, action: { _, _ in }, viewerVault: vault, theme: theme)
            }
            Text("Tap or drag across items. Changes take effect when you tap Save.").font(.footnote).foregroundStyle(Calc84Palette.color(.muted)).padding(.horizontal)
        }
        .navigationTitle(blocking ? "Never Upload" : "Choose Items").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var policy = vault.cloudPreferences[provider]
                    if blocking {
                        // Editing a different exclusion must leave the manual
                        // choices behind an existing Cloud Lock untouched.
                        policy.selected.subtract(selection.subtracting(policy.blocked))
                        policy.blocked = selection
                    } else {
                        // Keep choices hidden by Photo Lock or Recently Deleted.
                        policy.selected.subtract(choices.map(\.id))
                        policy.selected.formUnion(selection.subtracting(policy.blocked))
                    }
                    Task { if await vault.saveCloudPolicy(policy, provider: provider) { dismiss() } }
                }.disabled(vault.busy || !loaded)
            }
        }
        .disabled(vault.busy)
        .onAppear {
            guard !loaded else { return }
            let policy = vault.cloudPreferences[provider]
            selection = blocking ? policy.blocked : policy.selected.intersection(choices.map(\.id))
            loaded = true
        }
    }
}

#endif
