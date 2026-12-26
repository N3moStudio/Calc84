#if os(iOS)
import SwiftUI
import CalcCore

extension CloudBackupModel {
    func reviewItems(_ summary: CloudSnapshotSummary, provider: CloudProvider, recovery: String,
                     vault: VaultModel, ready: @escaping @MainActor (CloudRecoveryReview) -> Void) {
        guard vault.unlocked, listingProvider == provider, snapshots.contains(summary) else { return }
        let generation = vault.generation
        start(vault, cancellation: "Review canceled.") {
            self.phase = "Checking the backup catalog."
            let client = try await self.store(provider)
            let scratch = try Self.scratch()
            defer { try? FileManager.default.removeItem(at: scratch) }
            let catalog = try await CloudDiscovery.load(summary, store: client, scratch: scratch,
                                                        receipt: self.receipts[provider])
            try Task.checkCancellation()
            let work = Task.detached(priority: .userInitiated) {
                try CloudRecoveryReview(catalog.snapshot, password: recovery)
            }
            let review = try await withTaskCancellationHandler(operation: { try await work.value },
                                                                onCancel: { work.cancel() })
            try Task.checkCancellation()
            guard vault.unlocked, vault.generation == generation, self.listingProvider == provider,
                  self.snapshots.contains(summary) else { return }
            self.phase = review.items.isEmpty ? "No active items in this backup." : "Catalog verified."
            if !review.items.isEmpty { ready(review) }
        }
    }

    func addItems(_ selected: Set<UUID>, review: CloudRecoveryReview, summary: CloudSnapshotSummary,
                  provider: CloudProvider, vault: VaultModel, finished: @escaping @MainActor () -> Void) {
        guard vault.unlocked, !selected.isEmpty, listingProvider == provider,
              snapshots.contains(summary), summary.id == review.id else {
            error = "Find this backup again before adding items."
            return
        }
        let generation = vault.generation
        start(vault, cancellation: "Restore canceled.") {
            self.phase = "Preparing selected items."
            let required = review.downloadBytes(for: selected) * 2 + Int64(CloudSnapshot.maximumBytes)
            try StoragePreflight.require(bytes: required)
            let client = try await self.store(provider)
            let scratch = try Self.scratch()
            defer { try? FileManager.default.removeItem(at: scratch) }
            let result = try await review.restore(selected, from: client, into: vault.engine, scratch: scratch) {
                value in await self.showProgress(value, provider: provider)
            }
            // Reconcile a committed import even if cancellation raced its last write.
            guard vault.recordCommittedChange(in: generation) else { return }
            vault.items = result.items
            let policies = try await vault.engine.cloudPreferences()
            guard vault.unlocked, vault.generation == generation else { return }
            vault.cloudPreferences = policies
            await vault.refreshLibraryExtras()
            guard vault.unlocked, vault.generation == generation else { return }
            self.phase = "Added \(result.added) items. Skipped \(result.skipped) exact duplicates."
            vault.scheduleAutomaticBackup()
            finished()
        }
    }
}

struct CloudRecoveryPicker: View {
    let review: CloudRecoveryReview
    let summary: CloudSnapshotSummary
    let provider: CloudProvider
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID> = []
    @State private var search = ""
    @State private var confirming = false

    private func toggle(_ ids: Set<UUID>) {
        if ids.isSubset(of: selected) { selected.subtract(ids) }
        else { selected.formUnion(ids) }
    }

    private func selectionButton(_ title: String, detail: String, ids: Set<UUID>) -> some View {
        let checked = ids.isSubset(of: selected)
        return Button { toggle(ids) } label: {
            HStack(spacing: 12) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(Calc84Palette.color(.text))
                    Text(detail).font(.caption).foregroundStyle(Calc84Palette.color(.muted))
                }
            }.frame(minHeight: 44)
        }.accessibilityAddTraits(checked ? .isSelected : [])
    }

    var body: some View {
        NavigationStack {
            ThemedList {
                if !vault.unlocked {
                    EmptyView()
                } else if cloud.running {
                    Section {
                        Text(cloud.phase)
                        ProgressView(value: cloud.progress)
                        Button("Stop", role: .cancel) { cloud.pause() }
                    }
                } else {
                    let picker = review.picker(concealing: Set(vault.items.lazy.filter(\.isPreviewHidden).map(\.id)))
                    Section {
                        if selected.isDisjoint(with: picker.hiddenIDs) {
                            Text("\(selected.count) selected · \(ByteCountFormatter.string(fromByteCount: review.downloadBytes(for: selected), countStyle: .file)) to download")
                        } else {
                            Text("\(selected.count) selected")
                        }
                        if let error = cloud.error { Text(error).foregroundStyle(.red) }
                        Button("Clear Selection") { selected.removeAll() }.disabled(selected.isEmpty)
                    } footer: {
                        Text("Restore includes paired videos and thumbnails. Exact duplicates combine albums and tags. If a matching copy is in Recently Deleted, restore it there.")
                        if !picker.hiddenIDs.isEmpty {
                            Text("Albums select only items with visible previews. Select hidden items individually under Items.")
                        }
                    }
                    if !picker.albums.isEmpty && search.isEmpty {
                        Section("Albums") {
                            ForEach(picker.albums.keys.sorted(), id: \.self) { name in
                                if let ids = picker.albums[name] {
                                    selectionButton(name, detail: "\(ids.intersection(selected).count) of \(ids.count) selected", ids: ids)
                                }
                            }
                        }
                    }
                    Section("Items") {
                        ForEach(picker.matches(search)) { item in
                            selectionButton(item.title, detail: item.date?.formatted(date: .abbreviated, time: .shortened) ?? "Preview hidden",
                                            ids: [item.id])
                        }
                    }
                }
            }
            .navigationTitle("Choose Items").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search names and albums")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(cloud.running)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add (\(selected.count))") { confirming = true }
                        .disabled(selected.isEmpty || vault.busy || !vault.unlocked)
                }
            }
            .alert(selected.count == 1 ? "Add 1 item?" : "Add \(selected.count) items?", isPresented: $confirming) {
                Button("Add to Library") {
                    cloud.addItems(selected, review: review, summary: summary, provider: provider, vault: vault) {
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your library keeps its current recovery key. Automatic backups you approved may upload these items to other connected accounts.")
            }
        }
        .interactiveDismissDisabled(cloud.running)
        .onChange(of: vault.unlocked) { _, unlocked in if !unlocked { dismiss() } }
    }
}
#endif
