#if os(iOS)
import SwiftUI
import UIKit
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

        // UIKit reports the final index, including when the item moves down.
        mutating func move(from: Int, to: Int) {
            guard from != to, order.indices.contains(from), order.indices.contains(to) else { return }
            let value = order.remove(at: from)
            order.insert(value, at: to)
        }
    }

    private var active: Bool { phase == .active && vault.unlocked && session == vault.generation }
    private var busy: Bool { saving || vault.busy }

    var body: some View {
        let current = active && draft.matches(vault.items)
        NavigationStack {
            Group {
                if current {
                    OrderRows(order: draft.order, row: row) { from, to in
                        guard active, !busy, draft.matches(vault.items) else { return }
                        draft.move(from: from, to: to)
                    }
                    .settingsScreen()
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
        draft.move(from: from, to: from + offset)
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

/// Keep UIKit's native drag target and autoscroll. SwiftUI's onMove doesn't expose
/// the tint of the reorder accessory. Only the anonymous row indices are movable.
private struct OrderRows<Row: View>: UIViewRepresentable {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.isEnabled) private var enabled
    let order: [Int]
    let row: (Int) -> Row
    let move: (Int, Int) -> Void

    init(order: [Int], row: @escaping (Int) -> Row, move: @escaping (Int, Int) -> Void) {
        self.order = order
        self.row = row
        self.move = move
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        var style = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        style.backgroundColor = .clear
        style.footerMode = .supplementary
        style.separatorConfiguration.color = Calc84Palette.ui(.text, theme: theme).withAlphaComponent(0.10)
        style.separatorConfiguration.bottomSeparatorInsets.leading = 76
        let list = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: style))
        list.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "row")
        list.register(UICollectionViewListCell.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
                      withReuseIdentifier: "hint")
        list.allowsSelection = false
        list.backgroundColor = .clear
        list.dataSource = context.coordinator
        return list
    }

    func updateUIView(_ list: UICollectionView, context: Context) {
        let old = context.coordinator.model
        context.coordinator.model = self
        list.isUserInteractionEnabled = enabled
        if old.theme != theme || old.size != size {
            list.reloadData()
        } else if old.order != order {
            // Refresh the first and last rows' accessibility actions as well as
            // the moved content. Avoid resetting the scroll position on drag.
            list.reconfigureItems(at: list.indexPathsForVisibleItems)
        }
    }

    static func dismantleUIView(_ list: UICollectionView, coordinator: Coordinator) {
        list.isHidden = true
        list.dataSource = nil
    }

    @MainActor final class Coordinator: NSObject, UICollectionViewDataSource {
        var model: OrderRows
        init(_ model: OrderRows) { self.model = model }

        func collectionView(_ list: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            model.order.count
        }

        func collectionView(_ list: UICollectionView, canMoveItemAt path: IndexPath) -> Bool {
            model.enabled && model.vault.unlocked && model.order.count > 1
        }

        func collectionView(_ list: UICollectionView, moveItemAt from: IndexPath, to destination: IndexPath) {
            guard from != destination else { return }
            model.move(from.item, destination.item)
        }

        func collectionView(_ list: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = list.dequeueReusableCell(withReuseIdentifier: "row", for: path) as! UICollectionViewListCell
            let index = model.order[path.item]
            let content = model.row(index).id(index)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environmentObject(model.vault)
                .environment(\.calc84Theme, model.theme)
                .dynamicTypeSize(model.size).fontDesign(.rounded)
                .foregroundStyle(Calc84Palette.color(.text, theme: model.theme))
            cell.contentConfiguration = UIHostingConfiguration { content }.margins(.vertical, 15)
            var background = UIBackgroundConfiguration.listGroupedCell()
            background.backgroundColor = Calc84Palette.ui(.surface, theme: model.theme)
            cell.backgroundConfiguration = background
            let theme = model.theme
            let tint = UIColor { traits in
                let dark = theme.isDark(systemDark: traits.userInterfaceStyle == .dark)
                if traits.accessibilityContrast == .high { return dark ? .white : .black }
                if dark {
                    return UIColor(red: 173 / 255, green: 173 / 255, blue: 178 / 255, alpha: 1)
                }
                return UIColor(white: 0.35, alpha: 1)
            }
            cell.accessories = [.reorder(displayed: .always, options: .init(tintColor: tint))]
            return cell
        }

        func collectionView(_ list: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                            at path: IndexPath) -> UICollectionReusableView {
            let footer = list.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "hint",
                                                                for: path) as! UICollectionViewListCell
            let hint = Text("Drag the handles to reorder snaps.").font(.footnote).fontDesign(.rounded)
                .dynamicTypeSize(model.size).foregroundStyle(Calc84Palette.color(.text, theme: model.theme))
                .frame(maxWidth: .infinity, alignment: .leading)
            footer.contentConfiguration = UIHostingConfiguration { hint }.margins(.vertical, 8)
            footer.backgroundConfiguration = .clear()
            return footer
        }
    }
}
#endif
