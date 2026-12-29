#if os(iOS)
import SwiftUI
import CalcCore

enum BackupReviewAction { case items, restoreDetails }

extension BackupMissingDetails {
    func itemCount(_ count: Int) -> String {
        let noun = photosOnly ? (count == 1 ? "photo" : "photos") : (count == 1 ? "item" : "items")
        return "\(count.formatted()) \(noun)"
    }

    var restoredSummary: String { "\(itemCount(updating)) updated. No extra copies." }
}

/// Only the engine's privacy-filtered projection supplies names and thumbnail IDs.
/// The confirmation never reads source records, filenames or credentials.
struct BackupRestorePreview {
    struct Change {
        let symbol: String
        let title: String
        var note: String? = nil
    }
    let title: String
    let subtitle: String
    let action: String
    let previewIDs: [UUID]
    let changes: [Change]

    init(_ details: BackupMissingDetails) {
        previewIDs = details.previewIDs
        let count = details.itemCount
        if details.updating == 1, let album = details.albums.first, details.albums.count == 1,
           (!album.isNew || album.folder == nil), details.tags.isEmpty,
           details.privateAlbums == 0, details.privateTags == 0,
           details.hidePreview == 0, details.photoLock == 0, details.neverUpload.isEmpty {
            title = "Add this \(details.photosOnly ? "photo" : "item") to \(album.name)."
            subtitle = "You’ll still have one copy."
            action = "Add to Album"
            changes = []
            return
        }
        title = "\(count(details.updating)) already in your Library"
        subtitle = "No extra copies."
        action = "Restore Details"
        var rows = [Change]()
        for album in details.albums {
            let text = album.isNew ? "Create \(album.name) and add \(count(album.additions))."
                                   : "Add \(count(album.additions)) to \(album.name)."
            rows.append(Change(symbol: "photo", title: text, note: album.folder.map { "In \($0)" }))
        }
        if details.privateAlbums > 0 {
            rows.append(Change(symbol: "photo", title: "Restore albums for \(count(details.privateAlbums))."))
        }
        for (tag, n) in details.tags.sorted(by: { $0.key < $1.key }) {
            rows.append(Change(symbol: "tag", title: "Tag \(count(n)) with “\(tag)”."))
        }
        if details.privateTags > 0 {
            rows.append(Change(symbol: "tag", title: "Restore tags for \(count(details.privateTags))."))
        }
        if details.photoLock > 0 {
            rows.append(Change(symbol: "lock.fill", title: "Turn on Photo Lock for \(count(details.photoLock)).",
                               note: "Blocks deletion and new cloud uploads."))
        }
        if details.hidePreview > 0 {
            rows.append(Change(symbol: "eye.slash", title: "Turn on Hide Preview for \(count(details.hidePreview))."))
        }
        for provider in CloudProvider.backupProviders {
            if let n = details.neverUpload[provider] {
                rows.append(Change(symbol: "icloud.slash", title: "Block new uploads to \(provider.title) for \(count(n))."))
            }
        }
        changes = rows
    }
}

struct BackupRestoreSheet: View {
    private let preview: BackupRestorePreview
    let confirm: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    private var surface: Color { Calc84Palette.color(.surface, theme: theme) }
    private var muted: Color { Calc84Palette.color(.muted, theme: theme) }

    init(details: BackupMissingDetails, confirm: @escaping () -> Void) {
        preview = BackupRestorePreview(details)
        self.confirm = confirm
    }

    var body: some View {
        VStack(spacing: 12) {
            Text("Restore from Backup").font(.headline).accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        thumbnails
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: preview.title).font(.body.weight(.medium))
                            Text(preview.subtitle).font(.subheadline).foregroundStyle(muted)
                        }
                    }
                    if !preview.changes.isEmpty { changes }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Button(role: .cancel) { dismiss() } label: {
                    Text("Cancel").font(.body.weight(.medium))
                        .padding(.horizontal, 16)
                        .frame(minWidth: 106, maxWidth: size.isAccessibilitySize ? .infinity : nil, minHeight: 50)
                        .background(surface, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityIdentifier("backup.cancelDetails")
                Button(preview.action, action: confirm)
                    .buttonStyle(ImportButtonStyle()).accessibilityIdentifier("backup.restoreDetails")
            }
        }
        .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 12)
        .foregroundStyle(Calc84Palette.color(.text, theme: theme))
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .modifier(StudioPresentation())
        .preferredColorScheme(theme.preferredScheme)
        .presentationDetents(size.isAccessibilitySize ? [.large] : [.height(height), .large])
        .presentationDragIndicator(.visible)
    }

    private var height: CGFloat {
        if preview.changes.isEmpty { return 184 }
        let rows = preview.changes.prefix(6)
        return 206 + CGFloat(rows.count * 56 + rows.filter { $0.note != nil }.count * 20)
    }

    @ViewBuilder private var thumbnails: some View {
        if !preview.previewIDs.isEmpty {
            HStack(spacing: 4) {
                ForEach(preview.previewIDs, id: \.self) { id in
                    if vault.permitsOverview(id, generation: vault.generation),
                       let item = vault.items.first(where: { $0.id == id && $0.deletedAt == nil }) {
                        Group {
                            if item.supportsConcealment {
                                LibraryThumbnail(item: item, engine: vault.engine)
                            } else {
                                Image(systemName: "doc.fill").frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(surface)
                            }
                        }
                        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }

    private var changes: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(preview.changes.indices, id: \.self) { index in
                let change = preview.changes[index]
                if index > 0 { Divider().padding(.leading, 40) }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Image(systemName: change.symbol).frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: change.title)
                        if let note = change.note {
                            Text(verbatim: note).font(.footnote).foregroundStyle(muted)
                        }
                    }
                }
                .padding(.vertical, 10).frame(minHeight: 54)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 16)
        .background(surface, in: RoundedRectangle(cornerRadius: 20))
    }
}
#endif
