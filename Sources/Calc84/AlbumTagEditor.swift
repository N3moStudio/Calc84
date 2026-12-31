#if os(iOS)
import SwiftUI
import CalcCore

struct AlbumTagEditor: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    let ids: Set<UUID>
    let close: () -> Void
    @State private var mode = OrganizationMode.add
    private struct Draft {
        var chosen = Set<String>()
        var newAlbum = ""
        var tags = ""
        var pickedTags = Set<String>()
    }
    @State private var draft = Draft()
    @State private var otherDraft = Draft()
    @FocusState private var editingName: Bool
    @FocusState private var editingTags: Bool
    @State private var showingTags = false
    @State private var savedTags: [String] = []
    @State private var tagRevision = UUID()
    @AppStorage("library.albumSort") private var sort: AlbumSortOrder = .custom
    private var names: [String] {
        LibraryOrganization.orderedAlbums(Set(vault.items.filter(\.visible).flatMap(\.albumNames)),
                                          preferences: vault.albumPreferences, sort: sort, directory: vault.albumDirectory)
    }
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

    // Keep unfinished edits when switching modes. Never treat a pending
    // addition as permission to remove that tag or album.
    private var modeSelection: Binding<OrganizationMode> {
        Binding(get: { mode }, set: { next in
            guard mode != next else { return }
            editingName = false
            editingTags = false
            let previous = draft
            draft = otherDraft
            otherDraft = previous
            mode = next
        })
    }

    private var albumsToApply: [String] { LibraryOrganization.names(draft.chosen.sorted() + [draft.newAlbum]) }
    private var typedTags: [String] { LibraryOrganization.names(draft.tags.components(separatedBy: ","), limit: 64) }
    // An existing tag may itself contain a comma. Never split a tapped name.
    private var tagsToApply: [String] { LibraryOrganization.names(typedTags + draft.pickedTags.sorted(), limit: 64) }
    private var muted: Color { Calc84Palette.color(.muted, theme: theme) }
    private var nameTooLong: Bool { draft.newAlbum.trimmingCharacters(in: .whitespacesAndNewlines).count > 100 }

    var body: some View {
        let summary = SelectionSummary(ids: ids, items: vault.items)
        let albums = names
        let chosen = albumsToApply, labels = tagsToApply, action = mode
        // Never infer a hidden membership through the button or its explanation.
        let unchanged = nameTooLong ? nil : summary?.unchangedReason(albums: chosen, tags: labels, mode: action)
        let canApply = vault.unlocked && !vault.busy && !ids.isEmpty && !nameTooLong && unchanged == nil &&
            (!chosen.isEmpty || !labels.isEmpty)
        let namePrompt = mode == .add ? "New album name" : "Album name"
        ThemedForm {
            Section {
                Picker("Action", selection: modeSelection) {
                    Text("Add").tag(OrganizationMode.add)
                    Text("Remove").tag(OrganizationMode.remove)
                }.pickerStyle(.segmented)
            } footer: {
                if let unchanged {
                    Text(unchanged)
                } else {
                    Text(mode == .add ? "\(ids.count) selected. Choose an album or tag, then tap Add."
                                      : "\(ids.count) selected. Choose what to remove. Your snaps stay in Library.")
                }
            }
            Section {
                TextField(namePrompt, text: $draft.newAlbum, prompt: Text(namePrompt).foregroundColor(muted))
                    .accessibilityLabel(namePrompt)
                    .accessibilityIdentifier("album.name")
                    .autocorrectionDisabled()
                    .focused($editingName)
                    .submitLabel(.done)
                    .onSubmit { editingName = false }
                if nameTooLong { Text("Use up to 100 characters.").font(.footnote).foregroundStyle(muted) }
            } header: {
                Text(mode == .add ? "New Album (optional)" : "Remove by Name (optional)")
            }
            Section {
                tagOptions(canSuggestTags: mode == .remove ? !(summary?.tags ?? savedTags).isEmpty : !savedTags.isEmpty)
            }
            if showingTags {
                ReusableTagChoices(mode: mode, count: ids.count, summary: summary, names: savedTags,
                                   selected: Set(tagsToApply), toggle: toggleTag)
            }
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
                    Button {
                        guard canApply else { return }
                        let session = vault.generation
                        Task {
                            guard vault.unlocked, vault.generation == session else { return }
                            if await vault.organize(ids: ids, albums: chosen, tags: labels, mode: action) { close() }
                        }
                    } label: {
                        Text(mode == .add ? "Add" : "Remove")
                            .opacity(canApply ? 1 : 0.6)
                    }
                    .disabled(!canApply)
                    .accessibilityLabel(action == .add ? "Add" : "Remove")
                    .accessibilityHint(Text(unchanged ?? ""))
                    .id(action)
                }
            }
            .onChange(of: vault.items) { _, _ in
                // Do not retain an inferred tag after its source becomes private.
                draft.pickedTags.removeAll()
                otherDraft.pickedTags.removeAll()
                savedTags.removeAll()
                tagRevision = UUID()
            }
            .task(id: showingTags ? tagRevision : nil) {
                guard showingTags, vault.unlocked else { savedTags = []; return }
                let session = vault.generation, snapshot = vault.items
                let worker = Task.detached(priority: .userInitiated) { LibraryOrganization.reusableTags(in: snapshot) }
                let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, vault.unlocked, session == vault.generation, snapshot == vault.items else { return }
                savedTags = result
            }
            .alert("Couldn’t Organize", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
    }

    private func albumChoice(_ name: String, summary: SelectionSummary?) -> some View {
        let selected = draft.chosen.contains(name)
        let count = summary?.memberships[name] ?? 0
        return Button {
            editingName = false
            editingTags = false
            if !draft.chosen.insert(name).inserted { draft.chosen.remove(name) }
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
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(count > 0 ? "\(count) of \(ids.count) already here" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func tagOptions(canSuggestTags: Bool) -> some View {
        Button {
            editingName = false
            editingTags = false
            showingTags.toggle()
        } label: {
            HStack {
                Label("Tags", systemImage: "tag")
                Spacer()
                if !tagsToApply.isEmpty {
                    Text(tagsToApply.count.formatted()).foregroundStyle(muted)
                } else if !showingTags {
                    Text(mode == .add ? "Choose or create" : "Choose tags")
                        .font(.subheadline).foregroundStyle(muted)
                }
                Image(systemName: showingTags ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold)).foregroundStyle(muted).accessibilityHidden(true)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("album.tags")
        .accessibilityValue(showingTags ? "Expanded" : "Collapsed")
        if showingTags {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Tags", text: $draft.tags, prompt: Text(mode == .add ? "Type a new tag" : "Type a tag to remove").foregroundColor(muted))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("album.tags.field")
                    .focused($editingTags).submitLabel(.done).onSubmit { editingTags = false }
                    .frame(minHeight: 44)
                Text(canSuggestTags ? "Tap a tag below or use commas between tags." : "Use commas between tags.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
    }

    private func toggleTag(_ name: String) {
        editingTags = false
        editingName = false
        if typedTags.contains(name) {
            draft.tags = typedTags.filter { $0 != name }.joined(separator: ", ")
            draft.pickedTags.remove(name)
        } else if !draft.pickedTags.insert(name).inserted {
            draft.pickedTags.remove(name)
        }
    }
}

/// Suggestions belong only to the open editor. Never build a separate tag
/// history that would outlive the last uncovered photo using a label.
private struct ReusableTagChoices: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    let mode: OrganizationMode
    let count: Int
    let summary: AlbumTagEditor.SelectionSummary?
    let names: [String]
    let selected: Set<String>
    let toggle: (String) -> Void
    @State private var search = ""
    @State private var limit = 5
    @FocusState private var finding: Bool

    private var available: [String] {
        // In Remove, only suggest tags that would change this selection.
        // For a covered or mixed selection never infer its existing tags.
        guard let summary else { return names }
        if mode == .remove { return summary.tags }
        if summary.tagCounts.isEmpty { return names }
        return summary.tags + names.filter { summary.tagCounts[$0] == nil }
    }

    var body: some View {
        let options = available
        let matches = search.isEmpty || options.count <= 5 ? options : options.filter { $0.localizedStandardContains(search) }
        Section {
            if !options.isEmpty && vault.unlocked {
                if options.count > 5 {
                    TextField("Find a tag", text: $search)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($finding).submitLabel(.done).onSubmit { finding = false }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("album.tags.search")
                }
                ForEach(matches.prefix(limit), id: \.self) { name in
                    choice(name)
                }
                if matches.isEmpty {
                    Text("No matching tags").foregroundStyle(.secondary)
                } else if matches.count > limit {
                    Button("Show More Tags") { limit += 20 }.frame(minHeight: 44)
                }
            }
        } header: {
            if !options.isEmpty && vault.unlocked {
                Text(mode == .remove && summary != nil ? "Tags on Selection" : "Saved Tags")
            }
        }
        .onChange(of: search) { _, _ in limit = 5 }
        .onChange(of: mode) { _, _ in search = ""; limit = 5 }
        .onChange(of: names) { _, _ in search = ""; limit = 5 }
    }

    private func choice(_ name: String) -> some View {
        let picked = selected.contains(name)
        let members = summary?.tagCounts[name] ?? 0
        let status = members > 0 ? "\(members) of \(count) tagged" : ""
        let muted = Calc84Palette.color(.muted, theme: theme)
        return Button {
            finding = false
            toggle(name)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(picked ? Calc84Palette.color(.accent, theme: theme) : muted)
                Text(verbatim: name).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !status.isEmpty { Text(status).font(.caption).foregroundStyle(muted) }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(status))
        .accessibilityAddTraits(picked ? .isSelected : [])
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
