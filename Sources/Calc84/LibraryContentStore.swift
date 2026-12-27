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
}

/// Only item/query changes rebuild the index. A selection sweep never sorts it.
@MainActor
final class LibraryContentStore: ObservableObject {
    @Published private(set) var sections: [LibrarySection] = []
    private(set) var hasHiddenPreviews = false
    private(set) var visible: [VaultItem] = []
    private(set) var albumItems: [VaultItem] = []
    private(set) var smartCounts: [LibrarySmartAlbum: Int] = [:]
    private(set) var revision = UUID()
    private var items: [VaultItem] = []
    private var query: LibraryQuery?
    private var recognizedText: [UUID: String] = [:]
    private var documents: [UUID: (item: VaultItem, folded: String)] = [:]

    func visibleSelection(_ selection: Set<UUID>) -> Set<UUID> {
        guard !selection.isEmpty else { return [] }
        return selection.intersection(visible.lazy.map(\.id))
    }

    func update(items: [VaultItem], query: LibraryQuery, recognizedText: [UUID: String]? = nil) {
        let textChanged = recognizedText.map { $0 != self.recognizedText } ?? false
        let itemsChanged = self.items != items
        guard itemsChanged || self.query != query || textChanged else { return }
        let text = recognizedText ?? self.recognizedText
        let terms = query.search.isEmpty ? [] : LibraryOrganization.searchTerms(query.search)
        // Ordinary browsing needs no folded copy of the entire library. During
        // search, reuse unchanged documents across OCR batches and item edits.
        if terms.isEmpty {
            documents.removeAll()
        } else if itemsChanged || textChanged || documents.isEmpty {
            var updated = [UUID: (item: VaultItem, folded: String)](minimumCapacity: items.count)
            for item in items where item.visible && !item.isPreviewHidden {
                if let cached = documents[item.id], (!itemsChanged || cached.item == item),
                   !textChanged || text[item.id] == self.recognizedText[item.id] {
                    updated[item.id] = cached
                } else {
                    updated[item.id] = (item, LibraryOrganization.searchDocument(item, recognizedText: text[item.id] ?? ""))
                }
            }
            documents = updated
        }
        self.recognizedText = text
        if !itemsChanged, self.query == query, terms.isEmpty { return }
        if itemsChanged {
            self.items = items
            albumItems = items.filter { $0.visible && $0.deletedAt == nil }
            hasHiddenPreviews = albumItems.contains(where: \.isPreviewHidden)
        }
        self.query = query
        let smart = LibrarySmartAlbum(route: query.filter)
        let index = SmartAlbumIndex(today: query.albumDay, unprotected: query.unprotected)
        if query.includeSmartCounts {
            smartCounts = albumItems.reduce(into: [:]) { counts, item in
                for group in index.memberships(of: item) { counts[group, default: 0] += 1 }
            }
        }
        let deleted = query.filter == "Recently Deleted"
        let candidates = deleted ? items.filter { $0.visible && $0.deletedAt != nil } : albumItems
        let all = query.filter == "All" || query.filter == "All Items" || deleted
        let album = query.filter.hasPrefix("album:") ? String(query.filter.dropFirst(6)) : nil
        visible = all && terms.isEmpty ? candidates : candidates.filter { item in
            if !terms.isEmpty {
                guard let document = documents[item.id], LibraryOrganization.matches(document: document.folded, terms: terms) else { return false }
            }
            if all { return true }
            if let smart { return index.memberships(of: item).contains(smart) }
            switch query.filter {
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
        revision = UUID()
        sections = LibraryPresentation.sections(visible, source: query.dateSource, newestFirst: query.newestFirst)
    }
}
#endif
