import Foundation

public enum AlbumSortOrder: String, CaseIterable, Sendable {
    case created = "Sort by Date Created"
    case modified = "Sort by Date Modified"
    case name = "Sort by Name"
    case custom = "Sort by Custom Order"
}

public struct AlbumFolder: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public fileprivate(set) var name: String
    public let created: Date
    public fileprivate(set) var modified: Date
}

public enum AlbumFolderChange: Sendable {
    case create(String)
    case rename(UUID, String)
    case delete(UUID)
    case move(Set<String>, to: UUID?)
}

/// Stored only in the encrypted manifest. Folders organize albums without
/// changing any item's memberships or duplicating media.
public struct AlbumDirectory: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var created: Date
        var modified: Date
        var folder: UUID?
    }
    public private(set) var folders: [AlbumFolder] = []
    var entries: [String: Entry] = [:]
    public init() {}

    public func folderID(for album: String) -> UUID? { entries[album]?.folder }

    /// Split the sorted album names once, including empty albums that have
    /// preferences but no photos yet. A folder's children only appear inside it.
    public func contents(of orderedAlbums: [String]) -> (root: [String], inFolders: [UUID: [String]]) {
        var root = [String]()
        var inFolders = [UUID: [String]]()
        for name in orderedAlbums {
            if let id = folderID(for: name) {
                inFolders[id, default: []].append(name)
            } else {
                root.append(name)
            }
        }
        return (root, inFolders)
    }

    public func folders(sortedBy sort: AlbumSortOrder) -> [AlbumFolder] {
        folders.sorted {
            switch sort {
            case .custom: return false // stable creation or imported order
            case .created where $0.created != $1.created: return $0.created > $1.created
            case .modified where $0.modified != $1.modified: return $0.modified > $1.modified
            default: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }

    mutating func touch(_ names: Set<String>, now: Date = Date()) {
        var changed = Set<UUID>()
        for name in names {
            entries[name, default: .init(created: now, modified: now)].modified = now
            if let id = entries[name]?.folder { changed.insert(id) }
        }
        for index in folders.indices where changed.contains(folders[index].id) { folders[index].modified = now }
    }

    private enum FolderError: LocalizedError {
        case duplicate, invalid, full
        var errorDescription: String? {
            switch self {
            case .duplicate: "This folder already exists."
            case .invalid: "Use a folder name of 1 to 100 characters."
            case .full: "This library has reached its folder limit."
            }
        }
    }

    mutating func apply(_ change: AlbumFolderChange, albums: Set<String>, now: Date = Date()) throws {
        func clean(_ raw: String, except id: UUID? = nil) throws -> String {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...100).contains(value.count) else { throw FolderError.invalid }
            guard !folders.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(value) == .orderedSame }) else {
                throw FolderError.duplicate
            }
            return value
        }
        switch change {
        case .create(let raw):
            guard folders.count < 500 else { throw FolderError.full }
            let name = try clean(raw)
            folders.append(.init(id: UUID(), name: name, created: now, modified: now))
        case .rename(let id, let raw):
            guard let i = folders.firstIndex(where: { $0.id == id }) else { throw VaultError.changed }
            let name = try clean(raw, except: id)
            folders[i].name = name
            folders[i].modified = now
        case .delete(let id):
            guard let i = folders.firstIndex(where: { $0.id == id }) else { throw VaultError.changed }
            folders.remove(at: i)
            for name in entries.keys where entries[name]?.folder == id {
                entries[name]?.folder = nil
                entries[name]?.modified = now
            }
        case .move(let names, let target):
            guard !names.isEmpty, names.isSubset(of: albums),
                  target == nil || folders.contains(where: { $0.id == target }) else { throw VaultError.changed }
            touch(names, now: now)
            for name in names { entries[name]?.folder = target }
            if let i = folders.firstIndex(where: { $0.id == target }) { folders[i].modified = now }
        }
    }

    /// Partial imports and cloud projections carry only folders represented
    /// by selected albums. Full setup additionally restores empty folders.
    func subset(_ names: Set<String>, includeEmpty: Bool = false) -> Self {
        var result = self
        result.entries = entries.filter { names.contains($0.key) }
        if !includeEmpty {
            let referenced = Set(result.entries.values.compactMap(\.folder))
            result.folders = folders.filter { referenced.contains($0.id) }
        }
        return result
    }

    /// Both review and import preserve a local album's placement. Discarded
    /// placements cannot introduce empty folders during a selected import.
    mutating func merge(_ source: Self, selectedAlbums: Set<String>) throws {
        guard !selectedAlbums.isEmpty else { return }
        let placements = selectedAlbums.filter { entries[$0] == nil }
        if !placements.isEmpty { try merge(source.subset(placements)) }
    }

    mutating func merge(_ source: Self) throws {
        var ids = [UUID: UUID]()
        let localIDs = Set(folders.map(\.id))
        for incoming in source.folders {
            // A local rename can free the old name for a different folder.
            // A stable ID must win regardless of the current display order.
            if localIDs.contains(incoming.id) {
                ids[incoming.id] = incoming.id
            } else if let existing = folders.first(where: {
                $0.name.caseInsensitiveCompare(incoming.name) == .orderedSame
            }) {
                ids[incoming.id] = existing.id
            } else {
                guard folders.count < 500 else { throw FolderError.full }
                folders.append(incoming)
                ids[incoming.id] = incoming.id
            }
        }
        for (name, var entry) in source.entries where entries[name] == nil {
            if let id = entry.folder {
                guard let mapped = ids[id] else { throw VaultError.invalidBackup }
                entry.folder = mapped
            }
            entries[name] = entry
        }
    }

    func validate() throws {
        let ids = Set(folders.map(\.id))
        guard folders.count <= 500, ids.count == folders.count,
              Set(folders.map { $0.name.lowercased() }).count == folders.count,
              folders.allSatisfy({ (1...100).contains($0.name.count) }),
              entries.count <= VaultLimits.itemCount * 24 + 500,
              entries.allSatisfy({ (1...100).contains($0.key.count) && ($0.value.folder.map(ids.contains) ?? true) })
        else { throw VaultError.invalidBackup }
    }
}

extension VaultManifest {
    var albumNames: Set<String> {
        var names = Set(albumPreferences?.keys.map { $0 } ?? [])
        for item in items where item.visible { names.formUnion(item.albumNames) }
        return names
    }

    mutating func touchAlbums(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        if albumDirectory == nil { albumDirectory = .init() }
        albumDirectory?.touch(names)
    }

    mutating func pruneAlbums() {
        guard let directory = albumDirectory else { return }
        let existing = albumNames
        if !directory.entries.keys.allSatisfy(existing.contains) {
            albumDirectory = directory.subset(existing, includeEmpty: true)
        }
    }
}
