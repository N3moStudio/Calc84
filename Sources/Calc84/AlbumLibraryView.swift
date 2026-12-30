#if os(iOS)
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import CalcCore

enum AlbumCreation: String, Identifiable {
    case album, folder
    var id: String { rawValue }
}

struct AlbumLibraryView: View {
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.pixelLength) private var pixelLength
    let items: [VaultItem]
    let engine: VaultEngine
    let smartCounts: [LibrarySmartAlbum: Int]
    @Binding var allAlbums: Bool
    @Binding var creation: AlbumCreation?
    let lock: () -> Void
    let open: (String) -> Void

    private struct EditingAlbum: Identifiable { let name: String; var id: String { name } }
    private enum Scope: String { case all = "All", albums = "Albums", folders = "Folders" }
    private enum ListLayout {
        static let cover: CGFloat = 60
        static let labelGap: CGFloat = 12
        static let rowGap: CGFloat = 10
    }
    private enum FolderAction: Identifiable {
        case rename(AlbumFolder), add(AlbumFolder), move(String)
        var id: Int {
            switch self { case .rename: 1; case .add: 2; case .move: 3 }
        }
    }
    private enum Utility: String, Identifiable {
        case duplicates, hidden
        var id: String { rawValue }
    }

    @AppStorage("library.utilitiesExpanded") private var utilitiesExpanded = true
    @AppStorage("library.pinnedExpanded") private var pinnedExpanded = true
    @AppStorage("library.albumsExpanded") private var albumsExpanded = true
    @AppStorage("library.albumSort") private var sort: AlbumSortOrder = .custom
    @AppStorage("library.albumList") private var asList = false
    @State private var editing: EditingAlbum?
    @State private var ordering = false
    @State private var moreUtilities = false
    @State private var utility: Utility?
    @State private var scope = Scope.all
    @State private var folderID: UUID?
    @State private var folderAction: FolderAction?
    @State private var deleting: AlbumFolder?

    private var directory: AlbumDirectory { vault.albumDirectory }
    private var currentFolder: AlbumFolder? { directory.folders.first { $0.id == folderID } }
    private var displaySort: AlbumSortOrder {
        sort == .custom && !vault.albumPreferences.values.contains(where: { $0.rank != nil }) ? .name : sort
    }
    private var surface: Color { Calc84Palette.color(.surface, theme: theme) }
    private var muted: Color { Calc84Palette.color(.muted, theme: theme) }
    private var ink: Color { Calc84Palette.color(.text, theme: theme) }
    private var busy: Bool { vault.busy || !vault.unlocked }

    var body: some View {
        let grouped = items.reduce(into: [String: [VaultItem]]()) { groups, item in
            for name in item.albumNames { groups[name, default: []].append(item) }
        }
        let names = LibraryOrganization.orderedAlbums(Set(grouped.keys), preferences: vault.albumPreferences,
                                                      sort: sort, directory: directory)
        Group {
            if allAlbums { albumBrowser(names, grouped: grouped) }
            else { collections(names, grouped: grouped) }
        }
        .onChange(of: allAlbums) { _, active in if !active { folderID = nil } }
        .sheet(item: $creation) { request in
            NavigationStack {
                switch request {
                case .album:
                    NewAlbumView {
                        if scope == .folders { scope = .all }
                        albumsExpanded = true
                    }
                case .folder:
                    AlbumFolderNameView(folder: nil) {
                        if scope == .albums { scope = .all }
                        albumsExpanded = true
                    }
                }
            }.presentationDetents([.medium, .large])
        }
        .sheet(item: $utility) { request in
            NavigationStack {
                Group {
                    switch request {
                    case .duplicates: ExactCopiesView()
                    case .hidden: PhotoLockView(hiding: true, initiallyHidden: true)
                    }
                }.toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { utility = nil } }
                }
            }
        }
        .sheet(isPresented: $ordering) {
            let order = LibraryOrganization.orderedAlbums(Set(grouped.keys), preferences: vault.albumPreferences)
            NavigationStack {
                AlbumOrderView(names: order, preferences: vault.albumPreferences) { sort = .custom }
            }
        }
        .sheet(item: $editing) { album in NavigationStack {
            AlbumCustomizationView(name: album.name, preference: vault.albumPreferences[album.name] ?? .init())
        } }
        .sheet(item: $folderAction) { action in
            NavigationStack {
                switch action {
                case .rename(let folder): AlbumFolderNameView(folder: folder)
                case .add(let folder): FolderAlbumsView(folder: folder, names: names)
                case .move(let album): MoveAlbumView(album: album)
                }
            }
        }
        .alert("Delete Folder?", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), presenting: deleting) { folder in
            Button("Delete Folder", role: .destructive) {
                let session = vault.generation
                Task {
                    if session == vault.generation, await vault.changeFolder(.delete(folder.id)) { folderID = nil }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Albums return to the Albums screen. All snaps stay in their albums.") }
    }

    private func collections(_ names: [String], grouped: [String: [VaultItem]]) -> some View {
        let pinned = names.filter { vault.albumPreferences[$0]?.pinned == true }
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                utilities
                if !pinned.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        heading("Pinned", expanded: $pinnedExpanded, id: "album.pinned")
                        if pinnedExpanded {
                            previewStrip(pinned, grouped: grouped, pinned: true)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        heading("Albums & Folders", expanded: $albumsExpanded, id: "album.previews")
                        Button { creation = .album } label: {
                            ViewThatFits(in: .horizontal) {
                                Label("New Album", systemImage: "plus").font(.subheadline.weight(.semibold)).fixedSize()
                                Image(systemName: "rectangle.stack.badge.plus").font(.title3)
                            }
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("album.new").accessibilityLabel("New Album")
                        .disabled(busy)
                    }.padding(.trailing, 16)
                    if albumsExpanded {
                        previewStrip(names, grouped: grouped, pinned: false)
                        Button { folderID = nil; allAlbums = true } label: {
                            Text("See All Albums").font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .modifier(Calc84Glass(tint: .clear, shape: Capsule()))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("album.seeAll")
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func heading(_ title: String, expanded: Binding<Bool>, id: String) -> some View {
        Button { expanded.wrappedValue.toggle() } label: {
            HStack(spacing: 8) {
                Text(title).font(.title2.bold()).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(muted)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityLabel(title)
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, 16)
    }

    private var utilities: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: textSize.isAccessibilitySize ? 1 : 2)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 0) {
                heading("Utilities", expanded: $utilitiesExpanded, id: "album.utilities")
                if utilitiesExpanded {
                    Button { moreUtilities.toggle() } label: {
                        Image(systemName: moreUtilities ? "ellipsis.circle.fill" : "ellipsis.circle")
                            .font(.title3).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("More Utilities")
                    .accessibilityValue(moreUtilities ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("album.moreUtilities")
                    .padding(.trailing, 8)
                }
            }
            if utilitiesExpanded {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                    shortcut("Favorites", symbol: "heart") { open("Favorites") }
                    shortcut("Duplicates", symbol: "square.on.square") { utility = .duplicates }.disabled(busy)
                    shortcut("Hidden", symbol: "eye.slash") { utility = .hidden }.disabled(busy)
                    shortcut("Recently Deleted", symbol: "trash") { open("Recently Deleted") }
                    if moreUtilities {
                        shortcut("All Items", symbol: "square.grid.2x2", count: items.count) { open("All") }
                        ForEach(LibrarySmartAlbum.allCases) { group in
                            shortcut(group.title, symbol: group.symbol, count: smartCounts[group] ?? 0) { open(group.route) }
                                .accessibilityHint(group.detail)
                                .accessibilityIdentifier("album.smart." + group.rawValue)
                        }
                    }
                }.padding(.horizontal, 16)
            }
        }
    }

    private func shortcut(_ title: String, symbol: String, count: Int? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(muted)
                Text(title).font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let count { Text(count.formatted()).font(.caption).foregroundStyle(muted) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(minHeight: 44).background(surface, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(count?.formatted() ?? "")
    }

    private func previewStrip(_ names: [String], grouped: [String: [VaultItem]], pinned: Bool) -> some View {
        let side: CGFloat = textSize.isAccessibilitySize ? 212 : pinned ? 130 : 170
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                if !pinned {
                    folders(names, list: false, side: side)
                }
                ForEach(names.filter { pinned || directory.folderID(for: $0) == nil }, id: \.self) { name in
                    album(name, values: grouped[name] ?? [], list: false).frame(width: side, height: side)
                }
                if names.isEmpty && directory.folders.isEmpty {
                    coverCard("All Items", count: items.count, list: false, tiles: Array(items.prefix(4))) {
                        open("All")
                    }.frame(width: side, height: side)
                }
            }.padding(.horizontal, 16)
        }.frame(height: side).scrollIndicators(.hidden)
    }

    private func albumBrowser(_ names: [String], grouped: [String: [VaultItem]]) -> some View {
        let folder = currentFolder
        let visible = names.filter { name in
            if let folder { return directory.folderID(for: name) == folder.id }
            return scope == .albums || (scope == .all && directory.folderID(for: name) == nil)
        }
        let includeFolders = folder == nil && scope != .albums && !directory.folders.isEmpty
        let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: asList || textSize.isAccessibilitySize ? 1 : 2)
        return VStack(spacing: 8) {
            browserHeader(folder, count: names.count)
            ScrollView {
                if folder == nil && scope != .all {
                    Button { scope = .all } label: {
                        Label(scope.rawValue, systemImage: "xmark.circle.fill")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.accessibilityHint("Show all albums and folders.").padding(.horizontal, 16)
                }
                if visible.isEmpty && !includeFolders {
                    emptyBrowser(folder)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: asList ? ListLayout.rowGap : 16) {
                        if includeFolders { folders(names, list: asList) }
                        ForEach(visible, id: \.self) { name in
                            album(name, values: grouped[name] ?? [], list: asList)
                                .overlay(alignment: .top) {
                                    if asList && (includeFolders || name != visible.first) { listSeparator }
                                }
                        }
                    }
                    .background {
                        if asList {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(surface).padding(-8)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                }
            }.id(folder?.id)
        }
    }

    // Keep the line inside the existing row gap, aligned with the title.
    private var listSeparator: some View {
        Rectangle().fill(ink.opacity(0.12))
            .frame(height: pixelLength)
            .padding(.leading, ListLayout.cover + ListLayout.labelGap)
            .offset(y: -ListLayout.rowGap / 2)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder private func emptyBrowser(_ folder: AlbumFolder?) -> some View {
        if let folder {
            ContentUnavailableView {
                Label("Empty Folder", systemImage: "folder")
            } description: {
                Text("Choose albums to put in this folder.")
            } actions: {
                Button("Add Albums") { folderAction = .add(folder) }
                    .accessibilityIdentifier("album.addToFolder").disabled(busy)
            }
        } else if scope == .folders {
            ContentUnavailableView {
                Label("No Folders", systemImage: "folder")
            } description: {
                Text("Folders keep related albums together.")
            } actions: { Button("New Folder") { creation = .folder }.disabled(busy) }
        } else {
            ContentUnavailableView {
                Label("No Albums", systemImage: "rectangle.stack")
            } description: {
                Text("Select snaps in Library and choose Add to Album.")
            } actions: { Button("New Album") { creation = .album }.disabled(busy) }
        }
    }

    private func browserHeader(_ folder: AlbumFolder?, count: Int) -> some View {
        let title = Text(folder?.name ?? "Albums").font(.title2.bold())
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if folder != nil { folderID = nil } else { allAlbums = false }
                } label: { browserSymbol("chevron.backward") }
                .accessibilityLabel(folder == nil ? "Back to Collections" : "Back to Albums")
                if !textSize.isAccessibilitySize { title.lineLimit(2) }
                else { Spacer(minLength: 0) }
                Button(action: lock) { browserSymbol("lock") }.accessibilityLabel("Lock & Return to Calculator")
                if let folder {
                    Button { folderAction = .add(folder) } label: { browserSymbol("plus") }
                        .accessibilityLabel("Add Albums").disabled(busy)
                    Menu { folderCommands(folder) } label: { browserSymbol("ellipsis") }
                        .menuOrder(.fixed).accessibilityLabel("Folder Options")
                        .accessibilityIdentifier("album.folderOptions")
                } else {
                    Menu {
                        Button("New Album", systemImage: "rectangle.stack.badge.plus") { creation = .album }
                        Button("New Folder", systemImage: "folder.badge.plus") { creation = .folder }
                    } label: { browserSymbol("plus") }
                    .accessibilityLabel("Create Album or Folder").disabled(busy)
                    albumOptions(count: count)
                }
            }
            if textSize.isAccessibilitySize { title }
        }.padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func browserSymbol(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(ink)
            .frame(width: 44, height: 44)
            .modifier(Calc84Glass(tint: .clear, shape: Circle()))
    }

    private func albumOptions(count: Int) -> some View {
        Menu {
            ControlGroup {
                Button("Album Cover", systemImage: "square.grid.2x2") { asList = false }
                    .accessibilityAddTraits(asList ? [] : .isSelected)
                Button("List View", systemImage: "list.bullet") { asList = true }
                    .accessibilityAddTraits(asList ? .isSelected : [])
            }.labelStyle(.titleAndIcon)
            Divider()
            ForEach(AlbumSortOrder.allCases, id: \.self) { order in
                Button {
                    if order == .custom { ordering = true } else { sort = order }
                } label: {
                    if displaySort == order { Label(order.rawValue, systemImage: "checkmark") }
                    else { Text(order.rawValue) }
                }.disabled(order == .custom && (count < 2 || vault.busy || !vault.unlocked))
            }
            Divider()
            Menu("Filter", systemImage: "line.3.horizontal.decrease") {
                Picker("Filter", selection: $scope) {
                    Label("All", systemImage: "square.grid.2x2").tag(Scope.all)
                    Label("Albums", systemImage: "rectangle.stack").tag(Scope.albums)
                    Label("Folders", systemImage: "folder").tag(Scope.folders)
                }.pickerStyle(.inline)
            }
            Button("New Folder", systemImage: "folder.badge.plus") { creation = .folder }
                .disabled(vault.busy || !vault.unlocked)
        } label: { browserSymbol("ellipsis") }
        .menuOrder(.fixed)
        .accessibilityLabel("Album Options")
        .accessibilityValue("\(displaySort.rawValue), \(asList ? "List View" : "Album Cover"), \(scope.rawValue)")
        .accessibilityIdentifier("album.options")
    }

    @ViewBuilder private func folderCommands(_ folder: AlbumFolder) -> some View {
        Group {
            Button("Add Albums", systemImage: "plus") { folderAction = .add(folder) }
            Button("Rename Folder", systemImage: "pencil") { folderAction = .rename(folder) }
            Button("Delete Folder", systemImage: "trash", role: .destructive) { deleting = folder }
        }.disabled(vault.busy || !vault.unlocked)
    }

    private func folders(_ names: [String], list: Bool, side: CGFloat? = nil) -> some View {
        let counts = names.reduce(into: [UUID: Int]()) { result, name in
            if let id = directory.folderID(for: name) { result[id, default: 0] += 1 }
        }
        let sorted = directory.folders(sortedBy: displaySort)
        return ForEach(sorted) { folder in
            coverCard(folder.name, count: counts[folder.id] ?? 0, list: list, folder: true, tiles: []) {
                folderID = folder.id
                allAlbums = true
            }
            .frame(width: side, height: side)
            .contextMenu { folderCommands(folder) }
            .overlay(alignment: .top) {
                if list && folder.id != sorted.first?.id { listSeparator }
            }
        }
    }

    private func album(_ name: String, values: [VaultItem], list: Bool) -> some View {
        let preference = vault.albumPreferences[name] ?? .init()
        let tiles = preference.coverItems(in: values, album: name)
        return coverCard(name, count: values.count, list: list, pinned: preference.pinned, tiles: tiles) {
            open("album:" + name)
        }
        .contextMenu {
            Button("Customize Album", systemImage: "gearshape") { editing = .init(name: name) }
            Button("Move to Folder", systemImage: "folder") { folderAction = .move(name) }
                .disabled(directory.folders.isEmpty || busy)
        }
        .accessibilityActions {
            Button("Customize Album") { editing = .init(name: name) }
            if !directory.folders.isEmpty && !busy {
                Button("Move to Folder") { folderAction = .move(name) }
            }
        }
    }

    private func coverCard(_ name: String, count: Int, list: Bool, folder: Bool = false, pinned: Bool = false,
                           tiles: [VaultItem], action: @escaping () -> Void) -> some View {
        let unit = folder ? (count == 1 ? "album" : "albums") : (count == 1 ? "item" : "items")
        let summary = "\(count.formatted()) \(unit)"
        let cover = GeometryReader { _ in
            if tiles.isEmpty {
                surface.overlay {
                    Image(systemName: folder ? "folder" : "photo.on.rectangle")
                        .font(.system(size: list ? 24 : 38, weight: .medium)).foregroundStyle(muted)
                }
            } else { AlbumCoverTiles(tiles: tiles, engine: engine) }
        }.aspectRatio(1, contentMode: .fit)
        return Button(action: action) {
            Group {
                if list {
                    HStack(spacing: ListLayout.labelGap) {
                        cover.frame(width: ListLayout.cover, height: ListLayout.cover)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(name).multilineTextAlignment(.leading)
                                if pinned { Image(systemName: "pin.fill").font(.caption) }
                            }.font(.body.weight(.semibold)).foregroundStyle(ink)
                            Text(summary).font(.caption).foregroundStyle(muted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(muted)
                    }
                } else {
                    cover
                        .overlay {
                            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                        }
                        .overlay(alignment: .bottomLeading) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(name).multilineTextAlignment(.leading)
                                    .lineLimit(textSize.isAccessibilitySize ? 3 : 2)
                                if allAlbums && pinned {
                                    Image(systemName: "pin.fill").font(.caption)
                                        .fixedSize().accessibilityHidden(true)
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 2)
                            .padding(10)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape([.interaction, .accessibility], Rectangle())
        }
        // Keep the native button and its activation action. Replacing it with
        // an ignored-children element can drop the button role on empty cards.
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: name + ", " + summary))
        .accessibilityValue(pinned ? "Pinned" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(folder ? "folder.card" : "album.card")
    }
}

private struct AlbumOrderView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var pinned: [String]
    @State private var albums: [String]
    let saved: () -> Void

    init(names: [String], preferences: [String: AlbumPreference], saved: @escaping () -> Void) {
        _pinned = State(initialValue: names.filter { preferences[$0]?.pinned == true })
        _albums = State(initialValue: names.filter { preferences[$0]?.pinned != true })
        self.saved = saved
    }

    var body: some View {
        ThemedList {
            if !pinned.isEmpty { section("Pinned", names: $pinned) }
            if !albums.isEmpty { section("Albums", names: $albums) }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Custom Order").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(vault.busy)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(vault.busy) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    let order = pinned + albums
                    let session = vault.generation
                    Task {
                        if session == vault.generation, await vault.setAlbumOrder(order) {
                            saved()
                            dismiss()
                        }
                    }
                }.disabled(vault.busy || !vault.unlocked)
            }
        }
        .alert("Couldn’t Save Order", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
            Button("Close", role: .cancel) { vault.message = nil }
        } message: { Text(vault.message ?? "") }
    }

    private func section(_ title: String, names: Binding<[String]>) -> some View {
        Section {
            ForEach(names.wrappedValue, id: \.self) { name in
                Text(name)
                    .accessibilityActions {
                        if names.wrappedValue.first != name {
                            Button("Move Up") { move(name, by: -1, in: names) }
                        }
                        if names.wrappedValue.last != name {
                            Button("Move Down") { move(name, by: 1, in: names) }
                        }
                    }
            }
            .onMove { indices, destination in names.wrappedValue.move(fromOffsets: indices, toOffset: destination) }
        } header: {
            Text(title)
        } footer: {
            if title == "Pinned" { Text("Pinned albums stay at the top. Drag within each group to reorder.") }
        }
    }

    private func move(_ name: String, by delta: Int, in names: Binding<[String]>) {
        guard let index = names.wrappedValue.firstIndex(of: name),
              names.wrappedValue.indices.contains(index + delta) else { return }
        names.wrappedValue.swapAt(index, index + delta)
    }
}

private struct NewAlbumView: View {
    let saved: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @FocusState private var editing: Bool

    var body: some View {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = vault.albumPreferences[name] != nil ||
            vault.items.contains { $0.visible && $0.albumNames.contains(name) }
        ThemedForm {
            Section {
                TextField("Album name", text: $draft,
                          prompt: Text("Album name").foregroundColor(Calc84Palette.color(.muted, theme: theme)))
                    .autocorrectionDisabled().submitLabel(.done).focused($editing)
                    .onSubmit { editing = false }
                    .accessibilityIdentifier("album.create.name")
            } footer: {
                if duplicate { Text("This album already exists. Choose another name.") }
                else if name.count > 100 { Text("Use up to 100 characters.") }
                else { Text("Touch and hold a snap in Library, tap Add to Album, then select this album.") }
            }
        }
        .navigationTitle("New Album").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(vault.busy)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(vault.busy) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    let session = vault.generation
                    Task {
                        guard vault.generation == session, vault.unlocked else { return }
                        if await vault.setAlbumPreference(.init(), name: name, createOnly: true) {
                            saved()
                            dismiss()
                        }
                    }
                }.disabled(vault.busy || !vault.unlocked || duplicate || !(1...100).contains(name.count))
            }
        }
        .alert("Couldn’t Create Album", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
            Button("Close", role: .cancel) { vault.message = nil }
        } message: { Text(vault.message ?? "") }
    }
}

/// Small thumbnails only; originals are decoded by the full-screen viewer.
struct LibraryThumbnail: View {
    private struct ThumbnailRequest: Equatable {
        let id: UUID
        let hidden: Bool
        let engine: ObjectIdentifier
        let generation: UUID
        let accessID: UUID?
    }
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    let item: VaultItem
    let engine: VaultEngine
    @State private var image: UIImage?
    @State private var loaded: ThumbnailRequest?
    @State private var request = UUID()
    private var concealed: Bool {
        guard vault.unlocked else { return true }
        guard engine === vault.engine else { return item.isPreviewHidden }
        guard item.isPreviewHidden else { return !vault.permitsOverview(item.id, generation: vault.generation) }
        return !vault.permitsThumbnail(item.id, generation: vault.generation)
    }
    private var currentRequest: ThumbnailRequest {
        ThumbnailRequest(id: item.id, hidden: concealed, engine: ObjectIdentifier(engine),
                         generation: vault.generation, accessID: item.isPreviewHidden ? vault.previewAccess?.id : nil)
    }
    var body: some View {
        let key = currentRequest
        GeometryReader { geometry in
            ZStack {
                Calc84Palette.color(.surface, theme: theme)
                if concealed { HiddenCover() }
                else if loaded == key, let image { Image(uiImage: image).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped() }
                else { Image(systemName: "photo").foregroundStyle(.tertiary) }
            }
        }.task(id: key) {
            let generation = vault.generation, ticket = UUID()
            request = ticket; image = nil; loaded = nil
            guard !concealed else { return }
            guard item.thumbnailID != nil || (item.byteCount <= 8 * 1024 * 1024 && UTType(item.contentType)?.conforms(to: .image) == true),
                  let data = try? await engine.contents(id: item.thumbnailID ?? item.id), !Task.isCancelled else { return }
            let decoded = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil), let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 300, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
                return UIImage(cgImage: bitmap)
            }.value
            guard !Task.isCancelled, request == ticket, vault.generation == generation,
                  !concealed, key == currentRequest else { return }
            loaded = key; image = decoded
        }.onDisappear { request = UUID(); loaded = nil; image = nil }.accessibilityHidden(true)
    }
}
#endif
