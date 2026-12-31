#if os(iOS)
import SwiftUI
import CalcCore

struct AlbumTagEditor: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    let ids: Set<UUID>
    let close: () -> Void
    /// A covered selection can still be organized. Its tags and memberships
    /// must stay out of both the visible summary and the accessibility tree.
    struct SelectionSummary {
        private let count: Int
        let tagCounts: [String: Int]
        var tags: [String] { tagCounts.keys.sorted() }
        let memberships: [String: Int]

        init?(ids: Set<UUID>, items: [VaultItem]) {
            let selected = items.filter { ids.contains($0.id) }
            guard !ids.isEmpty, selected.count == ids.count,
                  selected.allSatisfy({ $0.visible && $0.deletedAt == nil && !$0.isPreviewHidden }) else { return nil }
            count = selected.count
            tagCounts = selected.reduce(into: [:]) { counts, item in
                for tag in Set(item.tags ?? []) { counts[tag, default: 0] += 1 }
            }
            memberships = selected.reduce(into: [:]) { counts, item in
                for name in Set(item.albumNames) { counts[name, default: 0] += 1 }
            }
        }

        // Compare the exact names the editor would submit. A single missing
        // addition or present removal still makes the entire draft actionable.
        func unchangedReason(albums: [String], tags: [String], mode: OrganizationMode) -> String? {
            let required = mode == .add ? count : 0
            guard !albums.isEmpty || !tags.isEmpty,
                  albums.allSatisfy({ memberships[$0, default: 0] == required }),
                  tags.allSatisfy({ tagCounts[$0, default: 0] == required }) else { return nil }
            if albums.isEmpty {
                let labels = tags.count == 1 ? "this tag" : "these tags"
                return mode == .add ? "Every selected snap already has \(labels)." : "No selected snaps have \(labels)."
            }
            if tags.isEmpty {
                let choices = albums.count == 1 ? "this album" : "these albums"
                return mode == .add ? "Every selected snap is already in \(choices)." : "No selected snaps are in \(choices)."
            }
            return mode == .add ? "These albums and tags already apply to every selected snap."
                                : "None of these albums or tags apply to the selected snaps."
        }
    }

    @State private var tags = TagDraft(tags: [])
    @State private var saved: [String] = []
    @State private var albums: [String] = []
    @State private var summary: SelectionSummary?
    @State private var ready = false
    @State private var saving = false
    @State private var expanded = false
    @State private var newAlbum = ""
    @State private var albumEdits: [String: Bool] = [:]
    @State private var removedPartial = Set<String>()
    @State private var removingCovered = false
    @State private var alternateCoveredDraft = (TagDraft(tags: []), "", [String: Bool]())
    @AppStorage("library.albumSort") private var sort: AlbumSortOrder = .custom
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var naming: Bool
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.34) }
    private var name: String { newAlbum.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var partial: [String: Int] {
        summary?.tagCounts.filter { $0.value < ids.count && !removedPartial.contains($0.key) } ?? [:]
    }

    private var edits: OrganizationChanges {
        var value = OrganizationChanges()
        value.addAlbums = albumEdits.keys.filter { albumEdits[$0] == true }.sorted()
        value.removeAlbums = albumEdits.keys.filter { albumEdits[$0] == false }.sorted()
        if !name.isEmpty {
            value.removeAlbums.removeAll { $0 == name }
            if summary?.unchangedReason(albums: [name], tags: [], mode: .add) == nil, !value.addAlbums.contains(name) {
                value.addAlbums.append(name)
            }
        }
        value.addTags = tags.additions
        value.removeTags = tags.removals + removedPartial.subtracting(tags.proposed).sorted()
        if removingCovered {
            value.removeTags = value.addTags
            value.addTags = []
            value.removeAlbums = value.addAlbums
            value.addAlbums = []
        }
        return value
    }

    private var canSave: Bool {
        ready && !saving && !vault.busy && !ids.isEmpty && tags.issue == nil &&
            name.count <= 100 && !edits.isEmpty
    }

    private var albumDetail: String {
        var common = Set(summary?.memberships.compactMap { $0.value == ids.count ? $0.key : nil } ?? [])
        for (key, chosen) in albumEdits {
            if chosen { common.insert(key) } else { common.remove(key) }
        }
        if !name.isEmpty { common.insert(name) }
        if common.count == 1 { return common.first ?? "" }
        return common.isEmpty ? "Choose" : "\(common.count) albums"
    }

    private var albumRow: some View {
        VStack(spacing: 0) {
            Button {
                naming = false
                withAnimation(motion) { expanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "rectangle.stack")
                    Text("Albums")
                    Spacer(minLength: 6)
                    Text(albumDetail).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90 : 0))
                }
                .frame(minHeight: 60).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("album.choices")
            .accessibilityHint(expanded ? "Collapse album choices" : "Choose or create an album")
            if expanded {
                Divider()
                TextField(removingCovered ? "Album name" : "New album name", text: $newAlbum)
                    .autocorrectionDisabled().submitLabel(.done).focused($naming)
                    .onSubmit { naming = false }.frame(minHeight: 52)
                    .accessibilityIdentifier("album.name")
                if name.count > 100 {
                    Text("Use up to 100 characters.").font(.footnote)
                } else if !name.isEmpty && summary?.memberships[name] == ids.count {
                    Text("Already in this album.").font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(albums, id: \.self) { album in
                    Divider()
                    albumChoice(album)
                }
            }
        }
        .padding(.horizontal, 17)
        .background(TagBoxes.panelColor, in: RoundedRectangle(cornerRadius: 24))
    }

    private func albumChoice(_ album: String) -> some View {
        let members = summary?.memberships[album] ?? 0
        let all = members == ids.count
        let picked = albumEdits[album] ?? all
        let mixed = albumEdits[album] == nil && members > 0 && !all
        return Button {
            naming = false
            if name == album { newAlbum = "" }
            if members > 0 && !all {
                if mixed { albumEdits[album] = true }
                else if picked { albumEdits[album] = false }
                else { albumEdits[album] = nil }
            } else {
                albumEdits[album] = picked == all ? !picked : nil
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: picked ? "checkmark.circle.fill" : mixed ? "minus.circle" : "circle")
                Text(verbatim: album).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if mixed { Text("\(members) of \(ids.count)").font(.caption).foregroundStyle(.secondary) }
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: album))
        .accessibilityValue(members > 0 ? "\(members) of \(ids.count) already here" : "")
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if summary == nil {
                    Picker("Action", selection: $removingCovered) {
                        Text("Add").tag(false)
                        Text("Remove").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: removingCovered) { _, _ in
                        // Changing direction never converts additions into
                        // removals. Returning to a draft restores the input.
                        let previous = (tags, newAlbum, albumEdits)
                        (tags, newAlbum, albumEdits) = alternateCoveredDraft
                        alternateCoveredDraft = previous
                    }
                    Text("Current tags and albums stay private for covered snaps.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                albumRow
                TagBoxes(draft: $tags, saved: saved, count: ids.count, partial: partial,
                         prefix: "album.tags", title: summary != nil ? "Current Tags" :
                            (removingCovered ? "Tags to Remove" : "Tags to Add"), removing: removingCovered) { tag in
                    removedPartial.insert(tag)
                }
                if !removedPartial.isEmpty {
                    ForEach(removedPartial.sorted(), id: \.self) { label in
                        if !tags.proposed.contains(label) {
                            Button("Undo removal of \(label)") { removedPartial.remove(label) }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
    }

    var body: some View {
        Group {
            if ready && vault.unlocked { editor }
            else { ProgressView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .navigationTitle("Albums & Tags").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(saving)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark", action: close).labelStyle(.iconOnly).disabled(saving)
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("Albums & Tags").font(.headline)
                    Text(ids.count == 1 ? "1 snap selected" : "\(ids.count) snaps selected")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", systemImage: "checkmark", action: save)
                    .labelStyle(.iconOnly).disabled(!canSave)
                    .accessibilityIdentifier("album.save")
            }
        }
        .task(id: ids) { await loadChoices() }
        .onChange(of: vault.items) { previous, updated in
            // A new camera shot can arrive while this sheet is open. An
            // append alone cannot invalidate the existing visible choices.
            if updated.count > previous.count && updated.starts(with: previous) { return }
            if !saving { ready = false; close() }
        }
        .alert("Couldn’t Organize", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
            Button("Close", role: .cancel) { vault.message = nil }
        } message: { Text(vault.message ?? "") }
    }

    private func loadChoices() async {
        guard !ids.isEmpty, vault.unlocked else { return }
        let session = vault.generation, snapshot = vault.items
        let preferences = vault.albumPreferences, order = sort, directory = vault.albumDirectory
        let selection = SelectionSummary(ids: ids, items: snapshot)
        let task = Task.detached(priority: .userInitiated) {
            let names = Set(snapshot.lazy.filter { $0.visible && !$0.isPreviewHidden && $0.deletedAt == nil }.flatMap(\.albumNames))
            let albums = LibraryOrganization.orderedAlbums(names, preferences: preferences, sort: order, directory: directory)
            return (albums, LibraryOrganization.reusableTags(in: snapshot))
        }
        let choices = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard !Task.isCancelled, vault.unlocked, vault.generation == session, snapshot == vault.items else { return }
        summary = selection
        albums = choices.0
        let common = selection?.tags.filter { selection?.tagCounts[$0] == ids.count } ?? []
        tags = TagDraft(tags: common)
        saved = partial.keys.sorted() + choices.1
        ready = true
    }

    private func save() {
        guard canSave else { return }
        let ticket = vault.generation, changes = edits, requireUncovered = summary != nil
        saving = true
        Task {
            defer { saving = false }
            guard vault.unlocked, vault.generation == ticket else { return }
            if await vault.organize(ids: ids, changes: changes, requireUncovered: requireUncovered) { close() }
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
                .overlay {
                    if index != nil { shape.strokeBorder(.white, lineWidth: 2) }
                }
                .overlay(alignment: .topTrailing) {
                    if let index { CoverBadge(position: mode == .four ? index + 1 : nil) }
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
