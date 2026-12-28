#if os(iOS)
import SwiftUI
import CalcCore

struct UtilityOrderEditor: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.calc84Theme) private var theme
    @State private var draft: Draft
    @State private var session: UUID?
    @State private var saving = false
    @State private var failed = false
    private let onSave: ([UUID]) async -> Bool

    init(collection: UtilityCollection, items: [VaultItem], onSave: @escaping ([UUID]) async -> Bool) {
        _draft = State(initialValue: Draft(collection: collection, items: items))
        self.onSave = onSave
    }

    struct Draft {
        let collection: UtilityCollection
        let items: [VaultItem]
        // A covered snap keeps its original number as the user moves it.
        var order: [Int]

        init(collection: UtilityCollection, items: [VaultItem]) {
            self.collection = collection
            self.items = items
            order = Array(items.indices)
        }

        func placeholder(at index: Int) -> String? {
            let item = items[index]
            guard collection == .hidden || item.isPreviewHidden else { return nil }
            let kind = item.isVideoPreview ? "Hidden video" : item.supportsConcealment ? "Hidden photo" : "Hidden file"
            return "\(kind) \((index + 1).formatted())"
        }

        /// Reject stale rows, including previews hidden since the sheet opened.
        func matches(_ current: [VaultItem]) -> Bool {
            var members: [UUID: Int] = [:]
            for index in current.indices where collection.includes(current[index]) {
                guard members.updateValue(index, forKey: current[index].id) == nil else { return false }
            }
            guard members.count == items.count else { return false }
            return items.allSatisfy { item in
                guard let index = members.removeValue(forKey: item.id) else { return false }
                return current[index] == item
            }
        }

        var ids: [UUID] { order.map { items[$0].id } }
    }

    private var active: Bool { phase == .active && vault.unlocked && session == vault.generation }
    private var busy: Bool { saving || vault.busy }

    var body: some View {
        let current = active && draft.matches(vault.items)
        NavigationStack {
            Group {
                if current {
                    ThemedList {
                        Section {
                            ForEach(draft.order, id: \.self) { index in
                                row(index)
                            }
                            .onMove { offsets, destination in
                                guard active, !busy else { return }
                                draft.order.move(fromOffsets: offsets, toOffset: destination)
                            }
                        } footer: {
                            Text("Drag the handles to reorder snaps.")
                        }
                    }
                    .environment(\.editMode, .constant(.active))
                    .disabled(busy)
                } else if active {
                    ContentUnavailableView("Collection Changed", systemImage: "arrow.clockwise",
                        description: Text("Close this sheet and reopen Custom Order."))
                } else {
                    Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea()
                }
            }
            .navigationTitle("Custom Order").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(!current || busy || draft.order.count < 2)
                }
            }
        }
        .interactiveDismissDisabled(saving)
        .onAppear { if session == nil && vault.unlocked { session = vault.generation } }
        .onReceive(vault.privacyInterruption) { _ in invalidate() }
        .onChange(of: vault.generation) { _, _ in invalidate() }
        .onChange(of: vault.unlocked) { _, unlocked in if !unlocked { invalidate() } }
        .alert("Couldn’t Save Order", isPresented: $failed) {
            Button("Close", role: .cancel) {}
        } message: { Text("Reopen Custom Order and try again.") }
    }

    @ViewBuilder private func row(_ index: Int) -> some View {
        let item = draft.items[index]
        let placeholder = draft.placeholder(at: index)
        let allowed = placeholder == nil && active && vault.permitsOverview(item.id, generation: vault.generation)
        let title = placeholder ?? (allowed ? item.name : "Hidden item")
        HStack(spacing: 12) {
            Group {
                if allowed { LibraryThumbnail(item: item, engine: vault.engine) }
                else { HiddenCover() }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)
            Text(title).lineLimit(2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityActions {
            if index != draft.order.first { Button("Move Up") { move(index, by: -1) } }
            if index != draft.order.last { Button("Move Down") { move(index, by: 1) } }
        }
    }

    private func invalidate() {
        guard session != nil else { return }
        session = nil
        dismiss()
    }

    private func move(_ index: Int, by offset: Int) {
        guard active, !busy, let from = draft.order.firstIndex(of: index),
              draft.order.indices.contains(from + offset) else { return }
        draft.order.swapAt(from, from + offset)
    }

    private func save() {
        guard !busy, active else { return }
        saving = true
        Task {
            defer { saving = false }
            guard active, !vault.busy, draft.matches(vault.items) else { return }
            let saved = await onSave(draft.ids)
            guard active else { return }
            if saved { dismiss() } else { failed = true }
        }
    }
}
#endif
