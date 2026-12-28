#if os(iOS)
import SwiftUI
import CalcCore

/// Adds existing library items to a personal album without making new copies.
struct AlbumSnapPicker: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize
    let name: String
    let generation: UUID
    @State private var choices: Choices?
    @State private var selection: Set<UUID> = []
    @State private var pending: Set<UUID>?

    /// Rebuild the sections only when the library changes, never on a selection drag.
    struct Choices {
        let sections: [LibrarySection]
        let ids: Set<UUID>
        let revision = UUID()

        init(_ items: [VaultItem], excluding name: String) {
            let available = items.filter { Self.includes($0, excluding: name) }
            ids = Set(available.map(\.id))
            sections = LibraryPresentation.sections(available, source: .captured, newestFirst: true)
        }

        static func includes(_ item: VaultItem, excluding name: String) -> Bool {
            item.visible && item.deletedAt == nil && !item.albumNames.contains(name)
        }
    }

    private var active: Bool { vault.unlocked && generation == vault.generation }
    private var saving: Bool { pending != nil }
    private var busy: Bool { saving || vault.busy || !active }

    var body: some View {
        VStack(spacing: 0) {
            if active, let choices {
                if choices.ids.isEmpty {
                    ContentUnavailableView("No Snaps to Add", systemImage: "photo.on.rectangle",
                        description: Text("Add more snaps to Library first."))
                } else {
                    summary
                    MemoryGrid(sections: choices.sections, engine: vault.engine,
                        columns: textSize.isAccessibilitySize ? 2 : 3, style: .photoLibrary,
                        grouping: "Snaps", selection: selection, selecting: true, busy: busy,
                        setSelection: { if !busy { selection = $0.intersection(choices.ids) } },
                        identity: name, open: { item in
                            guard !busy, choices.ids.contains(item.id) else { return }
                            if !selection.insert(item.id).inserted { selection.remove(item.id) }
                        }, action: { _, _ in }, viewerVault: vault, documentSession: generation,
                        contentRevision: choices.revision, theme: theme)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .navigationTitle("Add Snaps").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }.disabled(saving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { pending = selection }
                    .accessibilityIdentifier("album.addSnaps.confirm")
                    .disabled(busy || selection.isEmpty)
            }
        }
        .interactiveDismissDisabled(saving)
        .onChange(of: vault.items, initial: true) { _, items in
            guard active else { return }
            let next = Choices(items, excluding: name)
            selection.formIntersection(next.ids)
            choices = next
        }
        .onChange(of: active, initial: true) { _, valid in
            guard !valid else { return }
            selection.removeAll()
            choices = nil
            dismiss()
        }
        .task(id: pending) {
            guard let ids = pending else { return }
            defer { pending = nil }
            let saved = await Self.add(ids, to: name, generation: generation, vault: vault)
            if saved, !Task.isCancelled, active { dismiss() }
        }
        .alert("Couldn’t Add Snaps", isPresented: Binding(
            get: { active && vault.message != nil }, set: { if !$0 && active { vault.message = nil } }
        )) {
            Button("Close", role: .cancel) {}
        } message: { Text(vault.message ?? "") }
    }

    private var summary: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(name).font(.headline).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Album, \(name)")
            Text("\(selection.count.formatted()) selected").font(.subheadline.monospacedDigit())
                .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true)
        }.padding(.horizontal, 16).padding(.vertical, 8)
    }

    static func add(_ ids: Set<UUID>, to album: String, generation: UUID, vault: VaultModel) async -> Bool {
        guard !Task.isCancelled, vault.unlocked, vault.generation == generation, !vault.busy, !ids.isEmpty else {
            return false
        }
        // A tap queued just before a change must not recreate an album or edit a deleted snap.
        guard vault.albumPreferences[album] != nil ||
                vault.items.contains(where: { $0.visible && $0.deletedAt == nil && $0.albumNames.contains(album) }),
              ids.isSubset(of: vault.items.lazy.filter { Choices.includes($0, excluding: album) }.map(\.id))
        else { return false }
        return await vault.organize(ids: ids, albums: [album], tags: [], mode: .add)
    }
}
#endif
