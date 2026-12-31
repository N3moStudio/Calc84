#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

struct LibraryQuery: Equatable {
    static let notInAnAlbum = "Not in an Album"

    var filter: String
    var search: String
    var dateSource: LibraryDateSource
    var newestFirst: Bool
    var albumDay: Date = .distantPast
    var unprotected: Set<UUID> = []
    var includeSmartCounts = false
    var manualOrder: [UUID]?
}

/// Collections, Albums and the open folder share one snapshot. Keep only
/// offsets per membership, then resolve covers when a card comes on screen.
@MainActor
final class AlbumMembershipIndex {
    private var originals: [VaultItem]
    private var offsets: [String: [Int]] = [:]
    private var covers: [String: (preference: AlbumPreference, cover: GridAlbumCover)] = [:]
    private(set) var favoriteCount = 0
    var count: Int { originals.count }
    var names: Set<String> { Set(offsets.keys) }

    fileprivate init(_ originals: [VaultItem]) {
        self.originals = originals
        for (position, item) in originals.enumerated() {
            if item.favorite == true { favoriteCount += 1 }
            for name in item.albumNames { offsets[name, default: []].append(position) }
        }
    }

    func cover(named name: String, preference: AlbumPreference) -> GridAlbumCover {
        guard let positions = offsets[name] else { return GridAlbumCover(name: name, count: 0, tiles: []) }
        if let cached = covers[name], cached.preference == preference { return cached.cover }
        let members = positions.map { originals[$0] }
        let cover = GridAlbumCover(name: name, count: positions.count,
                                   tiles: preference.coverItems(in: members, album: name))
        covers[name] = (preference, cover)
        return cover
    }

    // A departing navigation destination can still retain its old snapshot.
    fileprivate func clear() {
        originals = []
        offsets = [:]
        covers = [:]
        favoriteCount = 0
    }
}

/// Only item/query changes rebuild the index. A selection sweep never sorts it.
@MainActor
final class LibraryContentStore: ObservableObject {
    @Published private(set) var sections: [LibrarySection] = []
    private(set) var visible: [VaultItem] = []
    private(set) var displayedFilter: String?
    private(set) var displayedSource = LibraryDateSource.captured
    private(set) var displayedNewestFirst = false
    private(set) var displayedSearch = ""
    private(set) var matchedAlbums: [String: [VaultItem]] = [:]
    private var cachedCover: (preference: AlbumPreference, cover: GridAlbumCover)?

    /// A NavigationStack destination may render before its query. Never
    /// borrow thumbnails or counts from the preceding collection. Cache
    /// only for this result set so drag selection does not rescan albums.
    func albumCover(named name: String, preference: AlbumPreference) -> GridAlbumCover? {
        guard displayedFilter == "album:" + name, !visible.isEmpty else { return nil }
        if let cachedCover, cachedCover.preference == preference { return cachedCover.cover }
        let cover = GridAlbumCover(name: name, count: visible.count,
                                   tiles: preference.coverItems(in: visible, album: name))
        cachedCover = (preference, cover)
        return cover
    }

    private var albumItems: [VaultItem] = []
    private var cachedMemberships: AlbumMembershipIndex?

    /// A library update can arrive before the first Collections query.
    /// Defer the directory until the source matches, including an empty vault.
    func albumMemberships(matching source: [VaultItem]) -> AlbumMembershipIndex? {
        guard query != nil, items == source else { return nil }
        if let cachedMemberships { return cachedMemberships }
        let result = AlbumMembershipIndex(albumItems)
        cachedMemberships = result
        return result
    }

    private(set) var smartCounts: [LibrarySmartAlbum: Int] = [:]
    var activeSmartCounts: [LibrarySmartAlbum: Int]? { query?.includeSmartCounts == true ? smartCounts : nil }
    private(set) var revision = UUID()
    private var items: [VaultItem] = []
    private var query: LibraryQuery?
    private var recognizedText: [UUID: String] = [:]
    private struct Document: Sendable {
        let item: VaultItem
        let text: String
        let folded: String
    }
    private var documents: [UUID: Document] = [:]
    private var searchTask: Task<Void, Never>?
    var isSearching: Bool { searchTask != nil }

    deinit { searchTask?.cancel() }

    func visibleSelection(_ selection: Set<UUID>) -> Set<UUID> {
        guard !selection.isEmpty else { return [] }
        return selection.intersection(visible.lazy.map(\.id))
    }

    func cancelPendingSearch() {
        guard let searchTask else { return }
        searchTask.cancel()
        self.searchTask = nil
        query = nil
    }

    @discardableResult
    func update(items: [VaultItem], query: LibraryQuery, recognizedText: [UUID: String]? = nil) -> Task<Void, Never>? {
        let textChanged = recognizedText.map { $0 != self.recognizedText } ?? false
        let itemsChanged = self.items != items
        guard itemsChanged || self.query != query || textChanged else { return searchTask }
        if let recognizedText { self.recognizedText = recognizedText }
        let terms = query.search.isEmpty ? [] : LibraryOrganization.searchTerms(query.search)
        if !itemsChanged, self.query == query, terms.isEmpty { return nil }
        let changedQuery = self.query != query
        searchTask?.cancel()
        searchTask = nil
        if itemsChanged {
            cachedMemberships?.clear()
            cachedMemberships = nil
            self.items = items
            albumItems = items.filter { $0.visible && $0.deletedAt == nil }
        }
        self.query = query
        let smart = LibrarySmartAlbum(route: query.filter)
        let index = SmartAlbumIndex(today: query.albumDay, unprotected: query.unprotected)
        if query.includeSmartCounts {
            smartCounts = albumItems.reduce(into: [:]) { counts, item in
                for group in index.memberships(of: item) { counts[group, default: 0] += 1 }
            }
        } else { smartCounts = [:] }
        let deleted = query.filter == "Recently Deleted"
        let candidates = deleted ? items.filter { UtilityCollection.recentlyDeleted.includes($0) } : albumItems
        let all = query.filter == "All" || query.filter == "All Items" || deleted
        let album = query.filter.hasPrefix("album:") ? String(query.filter.dropFirst(6)) : nil
        let filtered = all ? candidates : candidates.filter { item in
            if let smart { return index.memberships(of: item).contains(smart) }
            switch query.filter {
            case "Hidden": return UtilityCollection.hidden.includes(item)
            case "Photos": return UTType(item.contentType)?.conforms(to: .image) == true
            case "Videos": return UTType(item.contentType)?.conforms(to: .movie) == true
            case "Files":
                let type = UTType(item.contentType)
                return type?.conforms(to: .image) != true && type?.conforms(to: .movie) != true
            case "Favorites": return item.favorite == true
            case LibraryQuery.notInAnAlbum: return item.albumNames.isEmpty
            default: return album.map(item.albumNames.contains) ?? false
            }
        }
        guard !terms.isEmpty, !filtered.isEmpty else {
            documents.removeAll()
            display(filtered, query: query)
            return nil
        }

        // Folding a full OCR index can take longer than the typing debounce.
        // The worker owns an immutable snapshot and never touches the vault.
        let text = self.recognizedText
        let task = Task.detached(priority: .userInitiated) { [weak self, documents] in
            var updated = [UUID: Document](minimumCapacity: filtered.count)
            var matches = [VaultItem]()
            for item in filtered where !item.isPreviewHidden {
                guard !Task.isCancelled else { return }
                let words = text[item.id] ?? ""
                let document: Document
                if let cached = documents[item.id], cached.item == item, cached.text == words {
                    document = cached
                } else {
                    document = Document(item: item, text: words,
                        folded: LibraryOrganization.searchDocument(item, recognizedText: words))
                }
                updated[item.id] = document
                if LibraryOrganization.matches(document: document.folded, terms: terms) { matches.append(item) }
            }
            // Only an uncovered matching snap can contribute an album to
            // Search. A filename, tag or OCR hit alone is not an album hit.
            var albums = [String: [VaultItem]]()
            var accepted = [String: Bool]()
            for item in matches {
                guard !Task.isCancelled else { return }
                for name in item.albumNames {
                    if accepted[name] == nil {
                        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                        accepted[name] = LibraryOrganization.matches(document: folded, terms: terms)
                    }
                    if accepted[name] == true { albums[name, default: []].append(item) }
                }
            }
            await self?.finishSearch(matches, documents: updated, query: query, albums: albums)
        }
        searchTask = task
        if itemsChanged || textChanged { documents.removeAll() }
        // A changed or newly hidden item cannot remain tappable while searching.
        if itemsChanged || changedQuery || text.isEmpty {
            display([], query: query)
        }
        return task
    }

    private func finishSearch(_ matches: [VaultItem], documents: [UUID: Document], query: LibraryQuery,
                              albums: [String: [VaultItem]]) {
        // Recheck on the main actor. A replacement query or lock can cancel
        // between the worker finishing and the main actor handling its result.
        guard !Task.isCancelled else { return }
        searchTask = nil
        self.documents = documents
        display(matches, query: query, albums: albums)
    }

    private func display(_ items: [VaultItem], query: LibraryQuery, albums: [String: [VaultItem]] = [:]) {
        displayedSearch = query.search
        matchedAlbums = albums
        cachedCover = nil
        displayedFilter = query.filter
        displayedSource = query.dateSource
        displayedNewestFirst = query.newestFirst
        visible = items
        revision = UUID()
        sections = LibraryPresentation.sections(items, source: query.dateSource, newestFirst: query.newestFirst,
            manualOrder: query.filter == "Recently Deleted" || query.filter == "Hidden" ? query.manualOrder : nil)
    }
}
#endif
