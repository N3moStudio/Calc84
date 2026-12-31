import Foundation

/// Drafts live only while an editor is open. Existing backup labels are kept
/// verbatim. New entries share one spelling in Details and in batch editing.
public struct TagDraft: Equatable, Sendable {
    public let original: [String]
    public private(set) var current: [String]
    public var input = ""
    public private(set) var removed: [String] = []

    public init(tags: [String]) {
        original = tags
        current = tags
    }

    public static func editable(_ item: VaultItem) -> Bool {
        item.visible && item.deletedAt == nil && !item.isPreviewHidden
    }

    /// Map a space immediately, so the keyboard and the finished pill agree.
    /// Commas still let someone paste several tags at once.
    public static func typing(_ raw: String) -> String {
        var result = ""
        result.reserveCapacity(raw.utf8.count)
        for character in raw.lowercased() {
            if character.isWhitespace {
                if let last = result.last, last != ",", last != "-" { result.append("-") }
            } else {
                result.append(character)
            }
        }
        return result
    }

    public static func normalized(_ name: String) -> String {
        typing(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var typed: [String] {
        input.split(separator: ",").map { Self.normalized(String($0)) }.filter { !$0.isEmpty }
    }

    public var proposed: [String] {
        var found = Set(current.map(Self.normalized))
        return current + typed.filter { found.insert($0).inserted }
    }

    public var issue: String? {
        if typed.contains(where: { $0.count > 64 }) { return "Use up to 64 characters per tag." }
        if proposed.count > 32 { return "Use up to 32 tags per snap." }
        return nil
    }

    public var canSave: Bool { issue == nil && proposed != original }
    public var additions: [String] { proposed.filter { !original.contains($0) } }
    public var removals: [String] { original.filter { !proposed.contains($0) } }

    /// Return the matched tag for feedback when Return is pressed twice.
    @discardableResult
    public mutating func submit() -> String? {
        guard issue == nil else { return nil }
        let result = proposed
        let duplicate = result == current ? typed.first : nil
        current = result
        input = ""
        return duplicate
    }

    public mutating func add(_ name: String) {
        guard current.count < 32, !name.isEmpty, name.count <= 64 else { return }
        let key = Self.normalized(name)
        guard !current.contains(where: { Self.normalized($0) == key }) else { return }
        current.append(name)
        if typed.count == 1, typed.first == key { input = "" }
    }

    public mutating func remove(_ name: String) {
        guard let index = current.firstIndex(of: name) else { return }
        current.remove(at: index)
        if !removed.contains(name) { removed.append(name) }
    }

    /// Preserve the shelf order during moves. A just-removed new tag can be
    /// put back without retyping it, but isn't saved outside this draft.
    public func suggestions(in saved: [String], query: String = "", limit: Int = 12) -> [String] {
        guard limit > 0 else { return [] }
        let search = Self.normalized(query)
        var found = Set(current.map(Self.normalized))
        var result: [String] = []
        for name in [saved, removed].joined() {
            let key = Self.normalized(name)
            if (search.isEmpty || key.localizedStandardContains(search)) && found.insert(key).inserted {
                result.append(name)
                if result.count == limit { break }
            }
        }
        return result
    }
}

/// Membership changes made in one sheet have one commit point.
public struct OrganizationChanges: Equatable, Sendable {
    public var addAlbums: [String] = []
    public var removeAlbums: [String] = []
    public var addTags: [String] = []
    public var removeTags: [String] = []

    public init() {}

    public init(albums: [String], tags: [String], mode: OrganizationMode) {
        if mode == .add { addAlbums = albums; addTags = tags }
        else { removeAlbums = albums; removeTags = tags }
    }

    public var isEmpty: Bool {
        addAlbums.isEmpty && removeAlbums.isEmpty && addTags.isEmpty && removeTags.isEmpty
    }
}
