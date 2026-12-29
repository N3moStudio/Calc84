import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Names safe to display for this selection. This result carries no file URLs,
/// recovery credentials, thumbnails, or references back into the vault.
public struct BackupOrganizationPreview: Equatable, Sendable {
    public struct Album: Equatable, Sendable {
        public let name: String
        public let folder: String?
        public let isNew: Bool
        public let additions: Int
    }

    public let added: Int
    public let photosOnly: Bool
    public let skipped: Int
    public let albums: [Album]
    public let tags: [String]
    public let hasCaseVariants: Bool
}

extension ImportReview {
    struct Placements {
        var added = [UUID: Set<String>]()
        var merged = [UUID: Set<String>]()

        mutating func include(_ copy: ReviewCopy, merging: Bool, excluding: Set<String> = []) {
            guard let source = copy.id.source, !copy.item.albumNames.isEmpty else { return }
            let names = copy.item.albumNames.filter { !excluding.contains($0) }
            if merging { merged[source, default: []].formUnion(names) }
            else { added[source, default: []].formUnion(names) }
        }

        func folders(in plan: ImportReview) throws -> [String: String] {
            var directory = plan.localDirectory
            // Apply the same precedence as importParts: new items first, then
            // matched copies, preserving backup order within each pass.
            for pass in [added, merged] {
                for source in plan.sources {
                    guard let names = pass[source.id], let incoming = plan.sourceDirectories[source.id] else { continue }
                    try Task.checkCancellation()
                    try directory.merge(incoming, selectedAlbums: names)
                }
            }
            let names = Dictionary(uniqueKeysWithValues: directory.folders.map { ($0.id, $0.name) })
            return directory.entries.compactMapValues { entry in entry.folder.flatMap { names[$0] } }
        }
    }

    /// Project the reviewed records without decrypting originals again. Count
    /// each new membership once, even if multiple backups attach the same tag
    /// or album to a single snap. Explicit copies remain separate.
    public func organizationPreview(selected: Set<ReviewItemID>, skipDuplicates: Bool) -> BackupOrganizationPreview? {
        guard let (_, skipped) = try? importSelection(selected, skipDuplicates: skipDuplicates) else { return nil }
        var all = Placements(), visible = Placements()
        var additions = [String: Int]()
        var tags = Set<String>(), types = Set<String>()
        var hasPrivateNames = false
        var photosOnly = true
        for group in matches {
            if Task.isCancelled { return nil }
            let local = group.copies.first(where: \.local)?.item
            let privateGroup = group.concealedInOverview || local?.deletedAt != nil
            var counted = Set(skipDuplicates ? local?.albumNames ?? [] : [])
            for copy in group.copies where !copy.local {
                let merging = skipped.contains(copy.id)
                guard merging || selected.contains(copy.id) else { continue }
                all.include(copy, merging: merging)
                if privateGroup {
                    photosOnly = false
                    hasPrivateNames = hasPrivateNames || !copy.item.albumNames.isEmpty
                    continue
                }
                visible.include(copy, merging: merging)
                types.insert(copy.item.contentType)
                tags.formUnion(copy.item.tags ?? [])
                for name in copy.item.albumNames where !skipDuplicates || counted.insert(name).inserted {
                    additions[name, default: 0] += 1
                }
            }
        }
        guard !additions.isEmpty || !tags.isEmpty,
              let folders = try? visible.folders(in: self) else { return nil }
        // Withheld copies can win a folder conflict. Never reveal the private
        // destination, or promise the alternate placement from a visible copy.
        guard let actual = hasPrivateNames ? try? all.folders(in: self) : folders else { return nil }
        let albums = additions.compactMap { name, count -> BackupOrganizationPreview.Album? in
            guard folders[name] == actual[name] else { return nil }
            return .init(name: name, folder: folders[name], isNew: !localAlbums.contains(name), additions: count)
        }.sorted {
            let lhs = $0.folder ?? "", rhs = $1.folder ?? ""
            return lhs == rhs ? $0.name < $1.name : lhs < rhs
        }
        guard !albums.isEmpty || !tags.isEmpty, !Task.isCancelled else { return nil }
        let lowercased = Set(tags.map { $0.lowercased() })
        let orderedTags = tags.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return BackupOrganizationPreview(added: selected.count, photosOnly: photosOnly && types.allSatisfy(Self.isImage),
                                         skipped: skipped.count, albums: albums, tags: orderedTags,
                                         hasCaseVariants: lowercased.count < tags.count)
    }

    static func isImage(_ type: String) -> Bool {
        #if canImport(UniformTypeIdentifiers)
        UTType(type)?.conforms(to: .image) == true
        #else
        ["public.image", "public.jpeg", "public.heic", "public.png", "public.tiff"].contains(type)
        #endif
    }
}
