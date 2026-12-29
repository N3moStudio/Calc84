import Foundation

/// A description of the additions in a details-only restore. Dates, filenames,
/// favorite choices and the original files are outside this operation.
public struct BackupMissingDetails: Sendable, Equatable {
    public let total: Int
    public private(set) var updating = 0
    public private(set) var photosOnly = true
    public private(set) var albums = [BackupOrganizationPreview.Album]()
    public private(set) var tags = [String: Int]()
    public private(set) var photoLock = 0
    public private(set) var hidePreview = 0
    public private(set) var neverUpload = [CloudProvider: Int]()
    public private(set) var privateAlbums = 0
    public private(set) var privateTags = 0
    /// Only visible, changed originals may supply a thumbnail.
    public private(set) var previewIDs = [UUID]()

    static func changes(in plan: ImportReview, manifest: VaultManifest,
                        positions: [UUID: Int]) throws -> Self? {
        guard !plan.matches.isEmpty, plan.matches.allSatisfy({
            $0.copies.first?.local == true && $0.copies.first?.item.deletedAt == nil
        }) else { return nil }
        let local = manifest.cloudPreferences ?? .init()
        var result = Self(total: plan.matches.count)
        var albums = [String: Set<UUID>]()
        var privateMemberships = Set<UUID>()
        var all = ImportReview.Placements(), visible = ImportReview.Placements()
        for match in plan.matches {
            try Task.checkCancellation()
            guard let id = match.copies.first?.id.item, let slot = positions[id] else { throw VaultError.changed }
            // The representative can carry stricter locks from other local
            // copies. Compare them against the item that will actually change.
            let existing = manifest.items[slot]
            let concealed = match.concealedInOverview
            var names = Set<String>(), labels = Set<String>()
            var blocked = Set<CloudProvider>()
            var needsLock = false
            for copy in match.copies {
                blocked.formUnion(copy.blocked)
                needsLock = needsLock || copy.item.isDeletionProtected
                guard !copy.local else { continue }
                names.formUnion(LibraryOrganization.names(copy.item.albumNames))
                labels.formUnion(LibraryOrganization.names(copy.item.tags ?? [], limit: 64))
                all.include(copy, merging: true, excluding: plan.localAlbums)
                if !concealed { visible.include(copy, merging: true, excluding: plan.localAlbums) }
            }
            names.subtract(existing.albumNames)
            labels.subtract(existing.tags ?? [])
            // Never advertise a change that would exceed an item's limits.
            // The ordinary manual-copy review remains available.
            guard existing.albumNames.count + names.count <= 24,
                  (existing.tags?.count ?? 0) + labels.count <= 32 else { return nil }
            let lock = needsLock && !existing.isDeletionProtected
            let hide = concealed && !existing.isPreviewHidden
            let exclusions = blocked.filter { !local[$0].blocked.contains(id) }
            guard lock || hide || !names.isEmpty || !labels.isEmpty || !exclusions.isEmpty else { continue }
            result.updating += 1
            if lock { result.photoLock += 1 }
            if hide { result.hidePreview += 1 }
            for provider in exclusions { result.neverUpload[provider, default: 0] += 1 }
            if concealed {
                if !names.isEmpty { privateMemberships.insert(id) }
                if !labels.isEmpty { result.privateTags += 1 }
                result.photosOnly = false
                continue
            }
            if !ImportReview.isImage(existing.contentType) { result.photosOnly = false }
            if result.previewIDs.count < 2 { result.previewIDs.append(id) }
            for name in names { albums[name, default: []].insert(id) }
            for tag in labels { result.tags[tag, default: 0] += 1 }
        }
        guard result.updating > 0 else { return nil }
        if !albums.isEmpty {
            guard let folders = try? visible.folders(in: plan),
                  let actual = try? all.folders(in: plan) else {
                try Task.checkCancellation()
                return nil
            }
            for name in albums.keys.sorted() {
                guard let ids = albums[name] else { continue }
                let isNew = !plan.localAlbums.contains(name)
                // A hidden copy can determine the placement of a new album.
                // Never reveal that private folder or promise the wrong one.
                if isNew && actual[name] != folders[name] {
                    privateMemberships.formUnion(ids)
                    continue
                }
                let folder = isNew ? folders[name] : plan.localDirectory.folders.first {
                    $0.id == plan.localDirectory.folderID(for: name)
                }?.name
                result.albums.append(.init(name: name, folder: folder, isNew: isNew, additions: ids.count))
            }
        }
        result.privateAlbums = privateMemberships.count
        return result
    }
}
