#if os(iOS)
import SwiftUI
import CalcCore

/// The same menu and touch target appear on every grid. Only Library and
/// Search have media filters. Utilities can also arrange individual snaps.
struct SnapSortMenu: View {
    @Environment(\.calc84Theme) private var theme
    @Binding var source: String
    @Binding var newestFirst: Bool
    let identifier: String
    var filterTitle: String? = nil
    var editOrder: (() -> Void)? = nil
    var canReorder = true
    var filter: Binding<String>? = nil

    private var summary: String {
        let date = LibraryDateSource(rawValue: source)?.title
        let direction = newestFirst ? "newest first" : "oldest first"
        let detail = date.map { "\($0), \(direction)" } ?? "Custom Order"
        return filterTitle.map { "\($0), \(detail)" } ?? detail
    }

    private func dateChoice(_ value: LibraryDateSource, label: LocalizedStringKey, icon: String) -> some View {
        let selected = source == value.rawValue
        return Button(label, systemImage: selected ? "checkmark.circle.fill" : icon) {
            source = value.rawValue
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var direction: Binding<String> {
        Binding(get: { source == UtilityOrder.custom ? UtilityOrder.custom : (newestFirst ? "newest" : "oldest") },
                set: { option in
                    if option == UtilityOrder.custom { source = option }
                    else { newestFirst = option == "newest" }
                })
    }

    @ViewBuilder var options: some View {
        ControlGroup {
            dateChoice(.imported, label: "Date Imported", icon: "clock")
            dateChoice(.captured, label: "Date Captured", icon: "camera")
        }
        .labelStyle(.titleAndIcon)
        Divider()
        if let filter {
            Picker("Filter", selection: filter) {
                Label("All", systemImage: "square.grid.2x2").tag("All")
                Label("Photos", systemImage: "photo").tag("Photos")
                Label("Videos", systemImage: "video").tag("Videos")
                Label("Favs", systemImage: "heart").tag("Favorites")
                Label(LibraryQuery.notInAnAlbum, systemImage: "rectangle.stack.badge.minus")
                    .tag(LibraryQuery.notInAnAlbum)
            }
            Divider()
        }
        Picker("Order", selection: direction) {
            Text("Newest First").tag("newest")
            Text("Oldest First").tag("oldest")
            if editOrder != nil && (canReorder || source == UtilityOrder.custom) {
                Text("Custom Order").tag(UtilityOrder.custom)
            }
        }
        // Individual disabled Picker tags still render as live actions in
        // the iOS menu. Use a native disabled button for unavailable ordering.
        if editOrder != nil && !canReorder && source != UtilityOrder.custom {
            Button("Custom Order") { source = UtilityOrder.custom }
                .disabled(true)
                .accessibilityHint("Requires at least two snaps.")
        }
        if source == UtilityOrder.custom, let editOrder {
            Button("Reorder Snaps", systemImage: "line.3.horizontal", action: editOrder)
                .disabled(!canReorder)
        }
    }

    var body: some View {
        Menu {
            options
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.title3.weight(.semibold)).dynamicTypeSize(.xSmall ... .xxxLarge)
                .frame(width: 44, height: 44).contentShape(Rectangle())
                .foregroundStyle(Calc84Palette.color(.text, theme: theme))
        }
        .modifier(Calc84Glass(tint: .clear, shape: Circle()))
        .menuOrder(.fixed)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(filterTitle == nil ? "Sort Snaps" : "Filter and Sort")
        .accessibilityValue(summary)
        .accessibilityHint(filterTitle == nil ? "Change the sort order." : "Choose which snaps to show and how to order them.")
    }
}

/// Keep the two utility preferences independent of each other and Library.
/// Only presentation choices go into defaults. The sequence is vault-local.
@MainActor
final class UtilityOrder: ObservableObject {
    static let custom = "custom"
    let collection: UtilityCollection
    private let defaults: UserDefaults
    private let key: String
    @Published private(set) var source: LibraryDateSource
    @Published private(set) var newestFirst: Bool
    @Published private(set) var manualOrder: [UUID]?
    private var previous: [UUID] = []
    @Published private(set) var loadedSession: UUID?

    init(_ collection: UtilityCollection, defaults: UserDefaults = .standard) {
        self.collection = collection
        self.defaults = defaults
        let key = "gridOrder." + collection.rawValue
        self.key = key
        source = LibraryDateSource(rawValue: defaults.string(forKey: key + ".date") ?? "") ?? .captured
        newestFirst = defaults.object(forKey: key + ".newest") as? Bool ?? true
    }

    var criterion: String { manualOrder == nil ? source.rawValue : Self.custom }
    var identity: String { criterion + "|" + String(newestFirst) }

    func selectDate(_ source: LibraryDateSource) {
        self.source = source
        manualOrder = nil
        defaults.set(source.rawValue, forKey: key + ".date")
        defaults.set(false, forKey: key + ".custom")
    }

    func restorePrevious() -> Bool {
        guard !previous.isEmpty else { return false }
        manualOrder = previous
        defaults.set(true, forKey: key + ".custom")
        return true
    }

    func setNewestFirst(_ newest: Bool) {
        if manualOrder != nil { selectDate(source) }
        newestFirst = newest
        defaults.set(newest, forKey: key + ".newest")
    }

    func load(from vault: VaultModel) async {
        let ticket = vault.generation
        guard vault.unlocked, loadedSession != ticket else { return }
        manualOrder = nil
        previous = []
        do {
            let ids = try await vault.engine.savedOrder(for: collection)
            guard vault.unlocked, ticket == vault.generation, !Task.isCancelled else { return }
            previous = ids
            if defaults.bool(forKey: key + ".custom") { _ = restorePrevious() }
        } catch {
            guard vault.unlocked, ticket == vault.generation, !Task.isCancelled else { return }
            vault.message = "Couldn’t read the saved order. Showing snaps by date."
        }
        loadedSession = ticket
    }

    func save(_ ids: [UUID], in vault: VaultModel) async -> Bool {
        let ticket = vault.generation
        guard vault.unlocked, !vault.busy, loadedSession == ticket, ids.count >= 2 else { return false }
        let token = vault.beginOperation()
        defer { vault.endOperation(token) }
        do {
            try await vault.engine.saveOrder(ids, for: collection)
            guard vault.unlocked, ticket == vault.generation else { return false }
            previous = ids
            _ = restorePrevious()
            return true
        } catch { return false }
    }
}

struct UtilitySortMenu: View {
    @EnvironmentObject private var vault: VaultModel
    @ObservedObject var order: UtilityOrder
    let sections: [LibrarySection]
    @State private var editing = false

    var body: some View {
        let canReorder = sections.count > 1 || (sections.first?.items.count ?? 0) > 1
        SnapSortMenu(source: Binding(get: { order.criterion }, set: { choice in
            if let source = LibraryDateSource(rawValue: choice) {
                order.selectDate(source)
            } else if canReorder && !order.restorePrevious() {
                editing = true
            }
        }), newestFirst: Binding(get: { order.newestFirst }, set: { order.setNewestFirst($0) }),
        identifier: order.collection.rawValue + ".sortMenu", editOrder: { editing = true },
        canReorder: canReorder)
        .disabled(vault.busy || order.loadedSession != vault.generation)
        .task(id: vault.generation) { await order.load(from: vault) }
        .sheet(isPresented: $editing) {
            UtilityOrderEditor(collection: order.collection, items: sections.flatMap(\.items)) { ids in
                await order.save(ids, in: vault)
            }
        }
    }
}
#endif
