#if os(iOS)
import SwiftUI
import CalcCore

struct LargestItemsView: View {
    @EnvironmentObject private var vault: VaultModel
    @State private var report: LibraryStorageReport?
    @State private var error: String?
    @State private var refreshID = UUID()
    @State private var selected = Set<UUID>()
    @State private var confirm = false
    @State private var preview: VaultItem?

    private var current: [VaultItem] {
        let visible = vault.items.filter { $0.visible && $0.deletedAt == nil }
        let measured: [(item: VaultItem, bytes: Int64)] = visible.map { item in
            (item: item, bytes: bytes(item))
        }
        let ordered = measured.sorted { lhs, rhs in
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.item.id.uuidString < rhs.item.id.uuidString
        }
        return ordered.map { $0.item }
    }
    private func measuredBytes(_ item: VaultItem) -> Int64? {
        guard let report, report.resourceBytes[item.id] != nil else { return nil }
        return report.bytes(for: item)
    }
    private func bytes(_ item: VaultItem) -> Int64 {
        measuredBytes(item) ?? Int64(item.byteCount)
    }

    var body: some View {
        let items = current
        let selectedCount = items.filter { selected.contains($0.id) }.count
        ThemedList {
            if items.isEmpty {
                ContentUnavailableView("No Items", systemImage: "photo.on.rectangle",
                    description: Text("Photos, videos and files you add to the library appear here."))
            } else {
                Section {
                    ForEach(items) { item in
                        LargestItemRow(item: item, engine: vault.engine,
                            size: measuredBytes(item).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
                            selected: selection(for: item.id), preview: { preview = item })
                    }
                } header: {
                    Text("\(items.count) \(items.count == 1 ? "item" : "items") · Largest first")
                } footer: {
                    Text("Sizes include encrypted originals, Live Photo motion and previews. Tap a preview to inspect it, or select items to move to Recently Deleted.")
                }
                if report == nil && error == nil {
                    Section { ProgressView("Measuring item sizes.") }
                }
            }
            if let error {
                Section {
                    Text(error).font(.subheadline).foregroundStyle(Calc84Palette.color(.muted))
                    Button("Retry Measurement") { refreshID = UUID() }
                }
            }
        }
        .navigationTitle("Largest Items").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if selectedCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear Selection") { selected = [] }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button(role: .destructive) { confirm = true } label: {
                        Label("Move \(selectedCount)", systemImage: "trash")
                    }
                    .accessibilityLabel("Move Selected to Recently Deleted")
                    .accessibilityValue("\(selectedCount) selected")
                    .disabled(vault.busy)
                }
            }
        }
        .task(id: refreshID) { await refresh() }
        .onChange(of: vault.items) { _, items in
            confirm = false
            selected.formIntersection(items.filter { $0.visible && $0.deletedAt == nil && !$0.isDeletionProtected }.map(\.id))
            refreshID = UUID()
        }
        .sheet(item: $preview) { item in
            LargestItemPreview(items: items, initial: item.id)
        }
        .photoSafetyAlert("Move \(selectedCount) \(selectedCount == 1 ? "item" : "items") to Recently Deleted?",
                          isPresented: $confirm, presenting: selected, action: { _ in "Move" },
                          message: { _ in "You can restore these items from Recently Deleted. Space is freed after permanent deletion." }) { ids in
            if selected == ids { moveSelected() }
        }
    }

    private func selection(for id: UUID) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: {
            if $0 { selected.insert(id) } else { selected.remove(id) }
        })
    }

    private func refresh() async {
        let generation = vault.generation
        error = nil
        do {
            let value = try await vault.engine.storageReport()
            guard vault.unlocked, vault.generation == generation, !Task.isCancelled else { return }
            report = value
        } catch {
            guard vault.unlocked, vault.generation == generation, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }

    private func moveSelected() {
        guard vault.unlocked, !vault.busy else { return }
        let items = current.filter { selected.contains($0.id) }
        Task {
            await vault.updateMany(items, deleted: true)
            selected.subtract(items.map(\.id))
        }
    }
}

private struct LargestItemRow: View {
    let item: VaultItem
    let engine: VaultEngine
    let size: String?
    @Binding var selected: Bool
    let preview: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: preview) {
                LibraryThumbnail(item: item, engine: engine)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.borderless).accessibilityLabel("Preview \(item.overviewName)")
            Toggle(isOn: $selected) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.overviewName).fixedSize(horizontal: false, vertical: true)
                    if item.isDeletionProtected { Label("Protected", systemImage: "lock.fill").font(.caption) }
                    if !item.isPreviewHidden { Text(size ?? "Measuring size…")
                        .font(.caption).foregroundStyle(Calc84Palette.color(.muted))
                    }
                    if !item.isPreviewHidden && !item.albumNames.isEmpty {
                        Text(item.albumNames.joined(separator: ", "))
                            .font(.caption).foregroundStyle(Calc84Palette.color(.muted))
                    }
                }
            }
            .monochromeSwitch()
            .disabled(item.isDeletionProtected)
            .accessibilityIdentifier("largest.select.\(item.id.uuidString)")
        }
    }
}

struct LargestItemPreview: View {
    let items: [VaultItem]
    let initial: UUID
    @Environment(\.dismiss) private var dismiss
    @StateObject private var previews = MediaPreviewStore()

    var body: some View {
        MediaBrowser(items: items, initial: initial, previews: previews, close: close, didShow: { _ in })
            .interactiveDismissDisabled(previews.isRevealing)
            .onDisappear { previews.clear() }
    }

    private func close() {
        guard previews.isRevealing else { dismiss(); return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            previews.clear()
            dismiss()
        }
    }
}
#endif
