#if os(iOS)
import SwiftUI

/// Only fixed utility identifiers are saved. Counts, album names and media
/// identifiers never enter the layout preference.
enum CollectionUtility: Identifiable, Hashable {
    case favorites, hidden, deleted
    case smart(LibrarySmartAlbum)

    static let orderKey = "library.utilityOrder"
    static let standard: [Self] = [
        .favorites, .hidden, .deleted, .smart(.capturedByMe),
        .smart(.unprotected), .smart(.videos), .smart(.screenshots), .smart(.anniversary)
    ]

    var id: String {
        switch self {
        case .favorites: "favorites"
        case .hidden: "hidden"
        case .deleted: "deleted"
        case .smart(let group): group.rawValue
        }
    }

    var route: String {
        switch self {
        case .favorites: "Favorites"
        case .hidden: "Hidden"
        case .deleted: "Recently Deleted"
        case .smart(let group): group.route
        }
    }

    var title: String {
        if case .smart(let group) = self { return group.title }
        return route
    }

    var symbol: String {
        switch self {
        case .favorites: "heart"
        case .hidden: "eye.slash"
        case .deleted: "trash"
        case .smart(let group): group.symbol
        }
    }

    var locked: Bool { self == .hidden || self == .deleted }
    var identifier: String {
        if case .smart = self { return "album.smart." + id }
        return title
    }
    var hint: String {
        if case .smart(let group) = self { return group.detail }
        return ""
    }

    func count(favorites: Int, smart: [LibrarySmartAlbum: Int]?) -> Int? {
        switch self {
        case .favorites: favorites
        case .hidden, .deleted: nil
        case .smart(let group): smart.map { $0[group] ?? 0 }
        }
    }

    static func encoded(_ order: [Self]) -> String {
        order == standard ? "" : order.map(\.id).joined(separator: ",")
    }

    /// Drop retired and duplicate entries. Append utilities added in an update.
    static func restored(_ stored: String) -> [Self] {
        var missing = standard
        var result: [Self] = []
        for key in stored.split(separator: ",") {
            guard let index = missing.firstIndex(where: { $0.id == key }) else { continue }
            result.append(missing.remove(at: index))
        }
        return result + missing
    }
}

struct CollectionUtilityPreview: View {
    @AppStorage(CollectionUtility.orderKey) private var stored = ""
    @Environment(\.calc84Theme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var size
    @Binding var expanded: Bool
    let busy: Bool
    let open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button { open("utilities:all") } label: {
                    HStack(spacing: 6) {
                        Text("Utilities").font(.title2.bold())
                        Image(systemName: "chevron.forward").font(.body.weight(.semibold))
                            .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("album.utilities")
                .accessibilityLabel("Utilities").accessibilityAddTraits(.isHeader)
                .accessibilityHint("Open all utilities and edit their order.")
                Button { expanded.toggle() } label: {
                    Image(systemName: "chevron.forward")
                        .font(.subheadline.bold())
                        .rotationEffect(.degrees(expanded ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
                        .frame(width: 30, height: 30)
                        .background(Calc84Palette.color(.surface, theme: theme), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("album.collapseUtilities")
                .accessibilityLabel(expanded ? "Collapse Utilities" : "Expand Utilities")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            }
            .buttonStyle(.plain).padding(.leading, 16).padding(.trailing, 9)
            if expanded { strip.transition(.opacity) }
        }
    }

    private var strip: some View {
        let order = CollectionUtility.restored(stored)
        let fullWidth = size.isAccessibilitySize
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(0..<((order.count + 2) / 3), id: \.self) { column in
                    VStack(spacing: 6) {
                        ForEach(order.dropFirst(column * 3).prefix(3)) { entry in
                            UtilityButton(entry: entry, preview: true, count: nil, busy: busy, open: open)
                                .background(Calc84Palette.color(.surface, theme: theme),
                                            in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .containerRelativeFrame(.horizontal) { width, _ in
                        fullWidth ? width : min(320, max(204, width * 0.66))
                    }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .accessibilityIdentifier("utilities.preview")
        // Show the newly chosen first column after editing a scrolled strip.
        .id(stored)
    }
}

struct CollectionUtilitiesList: View {
    @AppStorage(CollectionUtility.orderKey) private var stored = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: [CollectionUtility]?
    let favorites: Int
    let counts: [LibrarySmartAlbum: Int]?
    let busy: Bool
    let open: (String) -> Void

    private var editing: Bool { draft != nil }
    private var order: [CollectionUtility] { draft ?? CollectionUtility.restored(stored) }

    var body: some View {
        ThemedList {
            ForEach(order) { entry in
                let count = entry.count(favorites: favorites, smart: counts)
                if editing {
                    UtilityLabel(entry: entry, preview: false, count: count)
                        .accessibilityIdentifier("utilities.row." + entry.id)
                        .accessibilityActions {
                            if order.first != entry { Button("Move Up") { move(entry, by: -1) } }
                            if order.last != entry { Button("Move Down") { move(entry, by: 1) } }
                        }
                } else {
                    UtilityButton(entry: entry, preview: false, count: count, busy: busy, open: open)
                        .moveDisabled(true)
                }
            }
            .onMove { from, to in draft?.move(fromOffsets: from, toOffset: to) }
            .listRowSeparator(.hidden)
        }
        .environment(\.editMode, .constant(editing ? .active : .inactive))
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: editing)
        .navigationTitle("Utilities")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(editing)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if editing {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") {
                        withAnimation(reduceMotion ? nil : .smooth) { draft = CollectionUtility.standard }
                    }
                    .accessibilityIdentifier("utilities.reset")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Order", systemImage: "checkmark") {
                        stored = CollectionUtility.encoded(order)
                        draft = nil
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("utilities.save")
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { draft = order }
                        .accessibilityIdentifier("utilities.edit")
                }
            }
        }
    }

    private func move(_ entry: CollectionUtility, by delta: Int) {
        guard var draft, let from = draft.firstIndex(of: entry), draft.indices.contains(from + delta) else { return }
        draft.swapAt(from, from + delta)
        self.draft = draft
    }
}

private struct UtilityButton: View {
    let entry: CollectionUtility
    let preview: Bool
    let count: Int?
    let busy: Bool
    let open: (String) -> Void

    var body: some View {
        Button { open(entry.route) } label: {
            UtilityLabel(entry: entry, preview: preview, count: count)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.locked ? "Locked" : count?.formatted() ?? "")
        .accessibilityHint(entry.hint)
        .accessibilityIdentifier(entry.identifier)
        .disabled(entry == .hidden && busy)
    }
}

private struct UtilityLabel: View {
    @Environment(\.calc84Theme) private var theme
    let entry: CollectionUtility
    let preview: Bool
    let count: Int?

    var body: some View {
        let muted = Calc84Palette.color(.muted, theme: theme)
        HStack(spacing: 10) {
            Image(systemName: entry.symbol).frame(width: 20).foregroundStyle(preview ? muted : Calc84Palette.color(.text, theme: theme))
            Text(entry.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if entry.locked {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(muted)
            } else if let count {
                Text(count.formatted()).monospacedDigit().foregroundStyle(muted)
            }
        }
        .font(preview ? .subheadline.weight(.medium) : .body)
        .padding(.horizontal, preview ? 10 : 0)
        .padding(.vertical, preview ? 6 : 2)
        .frame(minHeight: 44).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.title)
        .accessibilityValue(entry.locked ? "Locked" : count?.formatted() ?? "")
    }
}
#endif
