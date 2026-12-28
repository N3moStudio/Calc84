import Foundation

public struct AlbumPreference: Codable, Equatable, Sendable {
    public var pinned: Bool
    public var coverID: UUID?
    /// Stored separately so existing single-cover preferences decode unchanged.
    public var collageIDs: [UUID]?
    /// Optional to preserve existing albums and archives. Pinned albums always lead.
    public internal(set) var rank: Int?
    public init(pinned: Bool = false, coverID: UUID? = nil, collageIDs: [UUID]? = nil) {
        self.pinned = pinned
        self.coverID = coverID
        self.collageIDs = collageIDs
    }

    var chosenIDs: [UUID] { collageIDs ?? coverID.map { [$0] } ?? [] }

    /// A partial backup, merge or membership change can leave a collage
    /// incomplete. Never retain missing or duplicate references.
    func remappingCovers(_ resolve: (UUID) -> UUID?) -> Self {
        var result = self
        result.coverID = coverID.flatMap(resolve)
        if let collageIDs {
            let mapped = collageIDs.compactMap(resolve)
            result.collageIDs = Set(mapped).count == 4 ? mapped : nil
        }
        return result
    }

    /// Use original import order for same-batch ties and older vaults that
    /// lack membership history. Asset capture dates can be edited independently.
    public func coverItems(in members: [VaultItem], album name: String) -> [VaultItem] {
        let ids = chosenIDs
        if !ids.isEmpty {
            let chosen = ids.compactMap { id in members.first { $0.id == id } }
            if chosen.count == ids.count { return chosen }
        }
        // Keep just the four earliest memberships, even for very large albums.
        var first: [(order: UInt32, item: VaultItem)] = []
        for member in members {
            let order = member.order(in: name)
            let index = first.firstIndex {
                $0.order > order || ($0.order == order && $0.item.added > member.added)
            } ?? first.count
            guard index < 4 else { continue }
            first.insert((order, member), at: index)
            if first.count > 4 { first.removeLast() }
        }
        return first.map(\.item)
    }
}

extension VaultItem {
    func order(in name: String) -> UInt32 {
        guard let albumOrder, let i = albumNames.firstIndex(of: name), i < albumOrder.count else { return 0 }
        return albumOrder[i]
    }

    mutating func setAlbums(_ names: [String], newOrder: (String) -> UInt32) {
        let previous = albumNames
        let orders = names.map { previous.contains($0) ? order(in: $0) : newOrder($0) }
        albumOrder = orders.contains(where: { $0 != 0 }) ? orders : nil
        albums = names
        album = names.first
    }
}

extension VaultManifest {
    /// Compact integers keep the encrypted index small. A batch shares one
    /// ordinal. Never use a timestamp or persist album names outside the vault.
    var nextAlbumOrder: UInt32 {
        let last = items.reduce(UInt32.zero) { max($0, $1.albumOrder?.max() ?? 0) }
        return last == .max ? .max : last + 1
    }
}

public enum OrganizationMode: String, CaseIterable, Sendable { case add, remove }

public enum LibraryOrganization {
    private static func namePrecedes(_ lhs: String, _ rhs: String) -> Bool {
        let comparison = lhs.localizedStandardCompare(rhs)
        return comparison == .orderedSame ? lhs < rhs : comparison == .orderedAscending
    }

    /// Count each original once. Concealed items must not reveal tags or influence their order.
    public static func reusableTags(in items: [VaultItem]) -> [String] {
        var counts: [String: Int] = [:]
        var seen = Set<UUID>()
        for item in items where item.visible && item.deletedAt == nil && !item.isPreviewHidden {
            guard let tags = item.tags, !tags.isEmpty, seen.insert(item.id).inserted else { continue }
            for tag in Set(tags) where !tag.isEmpty {
                counts[tag, default: 0] += 1
            }
        }
        return counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return namePrecedes(lhs.key, rhs.key)
        }.map { $0.key }
    }

    public static func orderedAlbums(_ names: Set<String>, preferences: [String: AlbumPreference],
                                     sort: AlbumSortOrder = .custom, directory: AlbumDirectory = .init()) -> [String] {
        names.union(preferences.keys).sorted { lhs, rhs in
            let a = preferences[lhs], b = preferences[rhs]
            if (a?.pinned == true) != (b?.pinned == true) { return a?.pinned == true }
            if sort == .custom, a?.rank != b?.rank { return (a?.rank ?? .max) < (b?.rank ?? .max) }
            if sort == .created || sort == .modified {
                let key: KeyPath<AlbumDirectory.Entry, Date> = sort == .created ? \.created : \.modified
                let left = directory.entries[lhs]?[keyPath: key] ?? .distantPast
                let right = directory.entries[rhs]?[keyPath: key] ?? .distantPast
                if left != right { return left > right }
            }
            return namePrecedes(lhs, rhs)
        }
    }

    public static func names(_ values: [String], limit: Int = 100) -> [String] {
        var seen = Set<String>()
        return values.compactMap {
            let name = String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
            return !name.isEmpty && seen.insert(name).inserted ? name : nil
        }
    }
    public static func applying(_ values: [String], to existing: [String], mode: OrganizationMode, limit: Int) -> [String] {
        let clean = names(values, limit: limit)
        return mode == .add ? names(existing + clean, limit: limit) : existing.filter { !clean.contains($0) }
    }
    public static func matches(_ item: VaultItem, query: String, recognizedText: String = "") -> Bool {
        matches(document: searchDocument(item, recognizedText: recognizedText), terms: searchTerms(query))
    }
    public static func searchDocument(_ item: VaultItem, recognizedText: String = "") -> String {
        guard !item.isPreviewHidden else { return "" }
        return ([item.name] + item.albumNames + (item.tags ?? []) + [recognizedText]).joined(separator: "\n")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
    public static func searchTerms(_ query: String) -> [String] {
        query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: \.isWhitespace).map(String.init)
    }
    public static func matches(document: String, terms: [String]) -> Bool {
        terms.allSatisfy { document.contains($0) }
    }
    static func validate(_ manifest: VaultManifest) throws {
        try manifest.albumDirectory?.validate()
        let preferences = manifest.albumPreferences ?? [:]
        guard preferences.count <= 500 else { throw VaultError.invalidBackup }
        var requested = Set<UUID>()
        for preference in preferences.values {
            if let rank = preference.rank, !(0..<500).contains(rank) { throw VaultError.invalidBackup }
            if let ids = preference.collageIDs {
                guard ids.count == 4, Set(ids).count == 4, preference.coverID == nil else { throw VaultError.invalidBackup }
            }
            requested.formUnion(preference.chosenIDs)
        }
        var covers: [UUID: [String]] = [:]
        for item in manifest.items {
            let names = item.albumNames
            if let orders = item.albumOrder, orders.count != names.count { throw VaultError.invalidBackup }
            let tags = item.tags ?? []
            guard names.count <= 24, names.allSatisfy({ !$0.isEmpty && $0.count <= 100 }),
                  tags.count <= 32, tags.allSatisfy({ !$0.isEmpty && $0.count <= 64 }) else { throw VaultError.invalidBackup }
            if !requested.isEmpty, item.visible, requested.contains(item.id) {
                covers[item.id] = names
            }
        }
        for (name, preference) in preferences {
            guard !name.isEmpty, name.count <= 100 else { throw VaultError.invalidBackup }
            guard preference.chosenIDs.allSatisfy({ covers[$0]?.contains(name) == true }) else { throw VaultError.invalidBackup }
        }
    }
}

/// A rebuildable, local-only index. It is encrypted separately from the portable manifest.
public struct PrivateSearchIndex: Codable, Equatable, Sendable {
    public var enabled = false
    public var entries: [UUID: String] = [:]
    public init() {}
    public static let textBytes = 4096
    public static let fileBytes = 24 * 1024 * 1024
    public static func bounded(_ text: String) -> String {
        // Stop at the last complete character inside the UTF-8 budget.
        guard let limit = text.utf8.index(text.startIndex, offsetBy: textBytes, limitedBy: text.endIndex),
              limit < text.endIndex else { return text }
        var end = text.startIndex
        while end < limit {
            let next = text.index(after: end)
            if next > limit { break }
            end = next
        }
        return String(text[..<end])
    }
    public mutating func prune(items: [VaultItem]) {
        guard !entries.isEmpty else { return }
        let active = Set(items.lazy.filter { $0.visible && !$0.isPreviewHidden && $0.deletedAt == nil }.map(\.id))
        if !entries.keys.allSatisfy(active.contains) {
            entries = entries.filter { active.contains($0.key) }
        }
    }
    public func validate() throws {
        guard entries.count <= VaultLimits.itemCount, entries.values.allSatisfy({ $0.utf8.count <= Self.textBytes }),
              enabled || entries.isEmpty else { throw VaultError.invalidBackup }
    }
}
