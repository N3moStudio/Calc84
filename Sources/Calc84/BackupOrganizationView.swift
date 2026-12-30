#if os(iOS)
import SwiftUI
import CalcCore

extension BackupOrganizationPreview {
    static func skippedSummary(_ count: Int) -> String {
        count == 1 ? "1 duplicate will be skipped." : "\(count.formatted()) duplicates will be skipped."
    }
}

private extension BackupOrganizationPreview {
    var hasOrganization: Bool { !albums.isEmpty || !tags.isEmpty }

    func itemCount(_ count: Int, qualifier: String) -> String {
        let noun = photosOnly ? (count == 1 ? "photo" : "photos") : (count == 1 ? "item" : "items")
        return [count.formatted(), qualifier, noun].filter { !$0.isEmpty }.joined(separator: " ")
    }

    var summary: String {
        var parts = [itemCount(added, qualifier: "new")]
        if !albums.isEmpty { parts.append(albums.count == 1 ? "1 album" : "\(albums.count.formatted()) albums") }
        if !tags.isEmpty { parts.append(tags.count == 1 ? "1 tag" : "\(tags.count.formatted()) tags") }
        return parts.joined(separator: " · ")
    }

    var capitalizationNote: String {
        if tags.count == 2, let first = tags[0].first, let second = tags[1].first,
           first != second, first.uppercased() == second.uppercased(), tags[0].dropFirst() == tags[1].dropFirst() {
            return "These stay separate because of the capital \(first.uppercased())."
        }
        return "Tags with different capital letters stay separate."
    }
}

struct BackupOrganizationRow: View {
    let preview: BackupOrganizationPreview
    let open: () -> Void
    @Environment(\.calc84Theme) private var theme

    var body: some View {
        if preview.hasOrganization {
            Button(action: open) {
                HStack(spacing: 8) {
                    SettingsRow("Albums, folders & tags", symbol: "square.3.layers.3d", detail: preview.summary)
                    Image(systemName: "chevron.right").font(.subheadline.bold())
                        .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Albums, folders & tags")
            .accessibilityValue(Text(preview.summary))
            .accessibilityIdentifier("backup.organization")
            .padding(.horizontal, 14).padding(.vertical, 4)
        }
    }
}

/// A read-only projection of the current selection. Only the review screen can start an import.
struct BackupOrganizationSheet: View {
    let preview: BackupOrganizationPreview
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var size
    private var surface: Color { Calc84Palette.color(.surface, theme: theme) }
    private var muted: Color { Calc84Palette.color(.muted, theme: theme) }

    var body: some View {
        NavigationStack {
            ScrollView {
                if preview.hasOrganization {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(preview.itemCount(preview.added, qualifier: "new"))
                            .font(.title3.bold()).accessibilityAddTraits(.isHeader)
                        if !preview.albums.isEmpty { albumList }
                        if !preview.tags.isEmpty { tagList }
                        if preview.skipped > 0 {
                            Divider()
                            VStack(alignment: .leading, spacing: 4) {
                                Text(BackupOrganizationPreview.skippedSummary(preview.skipped)).font(.headline)
                                Text("We’ll keep one copy with all its tags and locks.")
                                    .font(.subheadline).foregroundStyle(muted)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
            }
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            .background(Calc84Palette.color(.canvas, theme: theme))
            .navigationTitle("Albums, folders & tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("backup.organization.done")
                }
            }
        }
        .modifier(StudioPresentation())
        .preferredColorScheme(theme.preferredScheme)
    }

    private var albumList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(preview.albums.indices, id: \.self) { index in
                let album = preview.albums[index]
                let startsFolder = index == 0 || preview.albums[index - 1].folder != album.folder
                let count = preview.itemCount(album.additions, qualifier: album.isNew ? "" : "more")
                let change = album.isNew ? "New album · \(count)" : count
                if index > 0 && (startsFolder || album.folder == nil) { Divider() }
                if startsFolder, let folder = album.folder {
                    Label { Text(verbatim: folder) } icon: { Image(systemName: "folder") }
                        .font(.headline).accessibilityLabel(Text(verbatim: folder))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 12)
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if album.folder != nil {
                        Image(systemName: "arrow.turn.down.right").foregroundStyle(muted).accessibilityHidden(true)
                    }
                    let detail = Text(change).font(.subheadline).foregroundStyle(muted)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: album.name).fixedSize()
                            Spacer(minLength: 0)
                            detail.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: album.name)
                            detail
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: album.name))
                .accessibilityValue(Text(change))
                .padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var tagList: some View {
        VStack(alignment: .leading, spacing: 8) {
            let heading = Text("Tags").font(.headline).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                if preview.tags.count <= 3 && !size.isAccessibilitySize {
                    HStack(spacing: 8) {
                        heading.padding(.trailing, 8)
                        ForEach(preview.tags, id: \.self) { tag($0) }
                    }.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: size.isAccessibilitySize ? 240 : 112))],
                              alignment: .leading) {
                        ForEach(preview.tags, id: \.self) { tag($0) }
                    }
                }
            }
            if preview.hasCaseVariants {
                Text(preview.capitalizationNote).font(.subheadline).foregroundStyle(muted)
            }
        }
    }

    private func tag(_ name: String) -> some View {
        Text(verbatim: name).font(.subheadline.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }
}
#endif
