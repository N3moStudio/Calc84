import Foundation

public struct AlbumPreference: Codable, Equatable, Sendable {
    public var pinned: Bool
    public var coverID: UUID?
    public init(pinned: Bool = false, coverID: UUID? = nil) { self.pinned = pinned; self.coverID = coverID }
}

public enum OrganizationMode: String, CaseIterable, Sendable { case add, remove }

public enum LibraryOrganization {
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
        let preferences = manifest.albumPreferences ?? [:]
        guard preferences.count <= 500 else { throw VaultError.invalidBackup }
        let requested = Set(preferences.values.compactMap(\.coverID))
        var covers: [UUID: [String]] = [:]
        for item in manifest.items {
            let names = item.albumNames
            let tags = item.tags ?? []
            guard names.count <= 24, names.allSatisfy({ !$0.isEmpty && $0.count <= 100 }),
                  tags.count <= 32, tags.allSatisfy({ !$0.isEmpty && $0.count <= 64 }) else { throw VaultError.invalidBackup }
            if !requested.isEmpty, item.visible, requested.contains(item.id) {
                covers[item.id] = names
            }
        }
        for (name, preference) in preferences {
            guard !name.isEmpty, name.count <= 100 else { throw VaultError.invalidBackup }
            if let id = preference.coverID, covers[id]?.contains(name) != true { throw VaultError.invalidBackup }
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
