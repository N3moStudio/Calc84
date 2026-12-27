#if os(iOS)
import SwiftUI
import CalcCore

struct AlbumTagEditor: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    let ids: Set<UUID>
    let close: () -> Void
    @State private var mode = OrganizationMode.add
    @State private var chosen = Set<String>()
    @State private var newAlbum = ""
    @FocusState private var editingName: Bool
    @FocusState private var editingTags: Bool
    @State private var tags = ""
    @State private var showingTags = false
    private var names: [String] {
        Set(vault.items.filter(\.visible).flatMap(\.albumNames)).union(vault.albumPreferences.keys).sorted {
            let a = vault.albumPreferences[$0]?.pinned == true, b = vault.albumPreferences[$1]?.pinned == true
            return a == b ? $0.localizedStandardCompare($1) == .orderedAscending : a
        }
    }
    /// A covered selection can still be organized. Its tags and memberships
    /// must stay out of both the visible summary and the accessibility tree.
    struct SelectionSummary {
        let tags: [String]
        let memberships: [String: Int]

        init?(ids: Set<UUID>, items: [VaultItem]) {
            let selected = items.filter { ids.contains($0.id) }
            guard !ids.isEmpty, selected.count == ids.count,
                  selected.allSatisfy({ $0.visible && $0.deletedAt == nil && !$0.isPreviewHidden }) else { return nil }
            tags = Set(selected.flatMap { $0.tags ?? [] }).sorted()
            memberships = selected.reduce(into: [:]) { counts, item in
                for name in Set(item.albumNames) { counts[name, default: 0] += 1 }
            }
        }
    }

    private var albumsToApply: [String] { LibraryOrganization.names(chosen.sorted() + [newAlbum]) }
    private var tagsToApply: [String] { LibraryOrganization.names(tags.components(separatedBy: ","), limit: 64) }
    private var muted: Color { Calc84Palette.color(.muted, theme: theme) }
    private var nameTooLong: Bool { newAlbum.trimmingCharacters(in: .whitespacesAndNewlines).count > 100 }

    var body: some View {
        let summary = SelectionSummary(ids: ids, items: vault.items)
        let albums = names
        let namePrompt = mode == .add ? "New album name" : "Album name"
        ThemedForm {
            Section {
                Picker("Action", selection: $mode) {
                    Text("Add").tag(OrganizationMode.add)
                    Text("Remove").tag(OrganizationMode.remove)
                }.pickerStyle(.segmented)
            } footer: {
                Text(mode == .add ? "\(ids.count) selected. Adding to albums keeps one copy."
                                  : "\(ids.count) selected. Removing from albums keeps the originals in Library.")
            }
            Section {
                TextField(namePrompt, text: $newAlbum, prompt: Text(namePrompt).foregroundColor(muted))
                    .accessibilityLabel(namePrompt)
                    .accessibilityIdentifier("album.name")
                    .autocorrectionDisabled()
                    .focused($editingName)
                    .submitLabel(.done)
                    .onSubmit { editingName = false }
                if nameTooLong { Text("Use up to 100 characters.").font(.footnote).foregroundStyle(muted) }
            } header: {
                Text(mode == .add ? "New Album" : "Remove by Name")
            }
            Section { tagOptions(summary) }
            if !albums.isEmpty {
                Section {
                    ForEach(albums, id: \.self) { name in
                        albumChoice(name, summary: summary)
                    }
                } header: {
                    Text(mode == .add ? "Choose Existing Albums" : "Remove from Albums")
                }
            }
        }.navigationTitle("Albums & Tags").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .add ? "Add" : "Remove") {
                        let session = vault.generation
                        let albums = albumsToApply, labels = tagsToApply, action = mode
                        Task {
                            guard vault.unlocked, vault.generation == session else { return }
                            if await vault.organize(ids: ids, albums: albums, tags: labels, mode: action) { close() }
                        }
                    }.disabled(!vault.unlocked || vault.busy || ids.isEmpty || nameTooLong ||
                               (albumsToApply.isEmpty && tagsToApply.isEmpty))
                }
            }
            .alert("Couldn’t Organize", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
    }

    private func albumChoice(_ name: String, summary: SelectionSummary?) -> some View {
        let selected = chosen.contains(name)
        let count = summary?.memberships[name] ?? 0
        return Button {
            editingName = false
            editingTags = false
            if !chosen.insert(name).inserted { chosen.remove(name) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(selected ? Calc84Palette.color(.accent, theme: theme) : muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).multilineTextAlignment(.leading)
                    if count > 0 {
                        Text("\(count) of \(ids.count) already here").font(.caption).foregroundStyle(muted)
                    }
                }
                Spacer(minLength: 0)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func tagOptions(_ summary: SelectionSummary?) -> some View {
        Button {
            editingName = false
            editingTags = false
            showingTags.toggle()
        } label: {
            HStack {
                Label("Tags (optional)", systemImage: "tag")
                Spacer()
                if !tagsToApply.isEmpty { Text(tagsToApply.count.formatted()).foregroundStyle(muted) }
                Image(systemName: showingTags ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(muted).accessibilityHidden(true)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("album.tags")
        .accessibilityValue(showingTags ? "Expanded" : "Collapsed")
        if showingTags {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Tags", text: $tags, prompt: Text("travel, receipts").foregroundColor(muted))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("album.tags.field")
                    .focused($editingTags).submitLabel(.done).onSubmit { editingTags = false }
                    .frame(minHeight: 44)
                if let summary, !summary.tags.isEmpty {
                    Text("Current tags · " + summary.tags.joined(separator: ", ")).font(.footnote).foregroundStyle(muted)
                }
                Text("Tags apply to the selected snaps. Separate tags with commas and find them in Search. Each snap can have 24 albums and 32 tags.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
    }
}

struct AlbumCustomizationView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    let name: String
    @State private var pinned: Bool
    @State private var cover: UUID?
    init(name: String, preference: AlbumPreference) {
        self.name = name; _pinned = State(initialValue: preference.pinned); _cover = State(initialValue: preference.coverID)
    }
    private var items: [VaultItem] { vault.items.filter { $0.visible && $0.deletedAt == nil && $0.albumNames.contains(name) } }
    var body: some View {
        ThemedForm {
            Section { Toggle("Pin Album", isOn: $pinned) }
            Section {
                Button { cover = nil } label: {
                    HStack { Text("Automatic Collage"); Spacer(); if cover == nil { Image(systemName: "checkmark") } }
                }
                ForEach(items) { item in
                    Button { cover = item.id } label: {
                        HStack {
                            LibraryThumbnail(item: item, engine: vault.engine).frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
                            Text(item.overviewName).foregroundStyle(Calc84Palette.color(.text)).lineLimit(2)
                            Spacer()
                            if cover == item.id { Image(systemName: "checkmark") }
                        }
                    }.accessibilityLabel("Use \(item.overviewName) as album cover")
                }
            } header: { Text("Album cover") } footer: { Text("Only items in this album can be its cover. A deleted cover falls back to the collage.") }
        }.navigationTitle(name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { if await vault.setAlbumPreference(.init(pinned: pinned, coverID: cover), name: name) { dismiss() } } }.disabled(vault.busy)
                }
            }
            .alert("Couldn’t Save Album", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
    }
}
#endif
