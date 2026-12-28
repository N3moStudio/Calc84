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
    @AppStorage("library.albumSort") private var sort: AlbumSortOrder = .custom
    private var names: [String] {
        LibraryOrganization.orderedAlbums(Set(vault.items.filter(\.visible).flatMap(\.albumNames)),
                                          preferences: vault.albumPreferences, sort: sort, directory: vault.albumDirectory)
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

/// The editor and the album list share the same ordering and concealment.
/// An incomplete manual selection leaves numbered spaces for the next taps.
struct AlbumCoverTiles: View {
    let tiles: [VaultItem]
    let engine: VaultEngine
    var slots: Int? = nil
    var numbered = false

    var body: some View {
        let count = slots ?? tiles.count
        HStack(spacing: 2) {
            ForEach(0..<min(2, count), id: \.self) { column in
                VStack(spacing: 2) {
                    tile(at: column)
                    if column + 2 < count { tile(at: column + 2) }
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func tile(at index: Int) -> some View {
        if tiles.indices.contains(index) {
            LibraryThumbnail(item: tiles[index], engine: engine)
                .overlay(alignment: .topTrailing) {
                    if numbered { CoverBadge(position: index + 1) }
                }
        } else {
            Color.secondary.opacity(0.12).overlay {
                if slots == 1 { Image(systemName: "photo") }
                else { Text("\(index + 1)").font(.headline.monospacedDigit()) }
            }
        }
    }
}

private struct CoverBadge: View {
    let position: Int?
    var body: some View {
        Group {
            if let position { Text(position.formatted()).monospacedDigit() }
            else { Image(systemName: "checkmark") }
        }
        .font(.caption.bold()).dynamicTypeSize(.medium ... .xxxLarge)
        .frame(width: 24, height: 24)
        .foregroundStyle(.black).background(.white, in: Circle())
        .shadow(color: .black.opacity(0.35), radius: 3)
        .padding(5).accessibilityHidden(true)
    }
}

struct AlbumCustomizationView: View {
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    let name: String
    @State private var pinned: Bool
    @State private var chosen: [UUID]
    private enum CoverMode: String, CaseIterable {
        case automatic = "Automatic"
        case one = "One Photo"
        case four = "Four Photos"

        var symbol: String {
            switch self {
            case .automatic: "sparkles"
            case .one: "photo"
            case .four: "square.grid.2x2"
            }
        }
        var required: Int {
            switch self { case .automatic: 0; case .one: 1; case .four: 4 }
        }
    }
    @State private var mode: CoverMode

    init(name: String, preference: AlbumPreference) {
        self.name = name
        _pinned = State(initialValue: preference.pinned)
        _chosen = State(initialValue: preference.collageIDs ?? preference.coverID.map { [$0] } ?? [])
        _mode = State(initialValue: preference.collageIDs != nil ? .four : preference.coverID != nil ? .one : .automatic)
    }

    private func instructions(count: Int, unavailable: Bool) -> String {
        if count == 0 { return "Add snaps to this album to choose a cover." }
        if unavailable { return "A cover snap is in Recently Deleted. Restore it or choose Automatic to start over." }
        if count < 4 { return "Add more snaps to choose Four Photos." }
        switch mode {
        case .automatic: return "Uses the first four snaps added to this album."
        case .one: return "Choose one snap to fill the cover."
        case .four:
            switch chosen.count {
            case 0: return "Choose the top left snap first."
            case 1: return "Choose the top right snap next."
            case 2: return "Choose the bottom left snap next."
            case 3: return "Choose the bottom right snap next."
            default: return "All four positions are filled."
            }
        }
    }

    private func choose(_ id: UUID) {
        if mode == .one { chosen = [id] }
        else if let index = chosen.firstIndex(of: id) { chosen.remove(at: index) }
        else if chosen.count < 4 { chosen.append(id) }
    }

    private func coverOption(_ item: VaultItem) -> some View {
        let index = chosen.firstIndex(of: item.id)
        return Button { choose(item.id) } label: {
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { LibraryThumbnail(item: item, engine: vault.engine) }
                .clipShape(shape)
                .overlay(alignment: .topTrailing) {
                    if let index {
                        shape.strokeBorder(.white, lineWidth: 2)
                        CoverBadge(position: mode == .four ? index + 1 : nil)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(mode == .four && chosen.count == 4 && index == nil)
        .opacity(mode == .four && chosen.count == 4 && index == nil ? 0.48 : 1)
        .accessibilityLabel("Use \(item.overviewName) as album cover")
        .accessibilityValue(mode == .four ? index.map { "Position \($0 + 1) of 4" } ?? "" : "")
        .accessibilityAddTraits(index != nil ? .isSelected : [])
    }

    private func coverChoice(_ choice: CoverMode, count: Int) -> some View {
        Button {
            guard mode != choice else { return }
            mode = choice
            chosen = []
        } label: {
            let stacked = textSize >= .xxLarge
            let layout = stacked ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
            layout {
                Image(systemName: choice.symbol).font(.title3)
                Text(choice.rawValue).font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                if stacked {
                    Spacer(minLength: 4)
                    if mode == choice { Image(systemName: "checkmark") }
                }
            }
            .frame(maxWidth: .infinity, minHeight: stacked ? 48 : 66)
            .padding(.horizontal, stacked ? 12 : 2)
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            .background(Calc84Palette.color(.text, theme: theme).opacity(mode == choice ? 0.19 : 0),
                        in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(count < choice.required ? 0.4 : 1)
        .accessibilityLabel(choice.rawValue)
        .accessibilityAddTraits(mode == choice ? .isSelected : [])
        .disabled(count < choice.required)
    }

    var body: some View {
        let items = vault.items.filter { $0.visible && $0.deletedAt == nil && $0.albumNames.contains(name) }
        let unavailable = chosen.contains { id in !items.contains { $0.id == id } }
        let preview = mode == .automatic
            ? AlbumPreference().coverItems(in: items, album: name)
            : chosen.compactMap { id in items.first { $0.id == id } }
        let arrangement = textSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        let surface = Calc84Palette.color(.surface, theme: theme)
        ScrollView {
            VStack(spacing: 16) {
                if !items.isEmpty && !unavailable {
                    AlbumCoverTiles(tiles: preview, engine: vault.engine,
                        slots: mode == .automatic ? nil : mode.required, numbered: mode == .four)
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 210)
                        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                }
                VStack(spacing: 10) {
                    arrangement {
                        ForEach(CoverMode.allCases, id: \.self) { coverChoice($0, count: items.count) }
                    }
                    .padding(4)
                    .background(surface, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                    Text(instructions(count: items.count, unavailable: unavailable))
                        .font(.subheadline).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                Toggle(isOn: $pinned) { Label("Pin Album", systemImage: "pin") }
                    .monochromeSwitch()
                    .accessibilityLabel("Pin Album")
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                if mode != .automatic {
                    HStack {
                        Text(mode == .one ? "Choose a Photo" : "Choose Four Photos")
                            .font(.headline).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if mode == .four { Text("\(chosen.count) of 4").font(.subheadline).monospacedDigit() }
                    }.padding(.top, 4)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                              count: textSize.isAccessibilitySize ? 2 : 4), spacing: 4) {
                        ForEach(items) { item in coverOption(item) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .foregroundStyle(Calc84Palette.color(.text, theme: theme))
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark") {
                    let preference = AlbumPreference(pinned: pinned, coverID: mode == .one ? chosen.first : nil,
                                                     collageIDs: mode == .four ? chosen : nil)
                    let ticket = vault.generation
                    Task {
                        guard vault.unlocked, ticket == vault.generation else { return }
                        if await vault.setAlbumPreference(preference, name: name), ticket == vault.generation { dismiss() }
                    }
                }
                .labelStyle(.iconOnly)
                .disabled(!vault.unlocked || vault.busy || unavailable || chosen.count != mode.required)
            }
        }
        .alert("Couldn’t Save Album", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
            Button("Close", role: .cancel) { vault.message = nil }
        } message: { Text(vault.message ?? "") }
    }
}
#endif
