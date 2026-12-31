#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

struct AlbumLibraryView: View {
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.pixelLength) private var pixelLength
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dismiss) private var dismiss
    let memberships: AlbumMembershipIndex
    let engine: VaultEngine
    let smartCounts: [LibrarySmartAlbum: Int]?
    let route: String?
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
    private enum Creation: String, Identifiable {
        case album, folder
        var id: String { rawValue }
    }

    @AppStorage("library.utilitiesExpanded") private var utilitiesExpanded = true
    @AppStorage("library.pinnedExpanded") private var pinnedExpanded = true
    @AppStorage("library.albumSort") private var sort: AlbumSortOrder = .custom
    @AppStorage("library.albumList") private var asList = false
    @State private var creation: Creation?
    @State private var editing: EditingAlbum?
    @State private var ordering = false
    @State private var scope = Scope.all
    @State private var folderAction: FolderAction?
    @State private var deleting: AlbumFolder?

    private var directory: AlbumDirectory { vault.albumDirectory }
    private var currentFolder: AlbumFolder? {
        guard let route, route.hasPrefix("folder:"),
              let id = UUID(uuidString: String(route.dropFirst("folder:".count))) else { return nil }
        return directory.folders.first { $0.id == id }
    }
    private var disclosureAnimation: Animation? { reduceMotion ? nil : .smooth(duration: 0.36) }
    private var displaySort: AlbumSortOrder {
        sort == .custom && !vault.albumPreferences.values.contains(where: { $0.rank != nil }) ? .name : sort
    }
    private var surface: Color { Calc84Palette.color(.surface, theme: theme) }
    private var muted: Color { Calc84Palette.color(.muted, theme: theme) }
    private var ink: Color { Calc84Palette.color(.text, theme: theme) }
    private var busy: Bool { vault.busy || !vault.unlocked }

    var body: some View {
        if route == "utilities:all" {
            CollectionUtilitiesList(favorites: memberships.favoriteCount, counts: smartCounts, busy: busy, open: open)
        } else {
            albums
        }
    }

    private var albums: some View {
        let names = LibraryOrganization.orderedAlbums(memberships.names, preferences: vault.albumPreferences,
                                                      sort: sort, directory: directory)
        let albums = directory.contents(of: names)
        return Group {
            if route == nil {
                collections(albums.root, children: albums.inFolders)
            } else if route == "albums:all" {
                albumBrowser(albums.root, children: albums.inFolders, folder: nil, count: names.count)
            } else if let folder = currentFolder {
                albumBrowser(albums.inFolders[folder.id] ?? [], children: [:], folder: folder, count: names.count)
            } else {
                // A folder can disappear while its screen is on the stack.
                Color.clear.onAppear { dismiss() }
            }
        }
        .sheet(item: $creation) { request in
            NavigationStack {
                switch request {
                case .album:
                    NewAlbumView {
                        if scope == .folders { scope = .all }
                    }
                case .folder:
                    AlbumFolderNameView(folder: nil) {
                        if scope == .albums { scope = .all }
                    }
                }
            }.presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $ordering) {
            let order = LibraryOrganization.orderedAlbums(memberships.names, preferences: vault.albumPreferences)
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
                    guard session == vault.generation else { return }
                    _ = await vault.changeFolder(.delete(folder.id))
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Albums return to the Albums screen. All snaps stay in their albums.") }
    }

    private func collections(_ names: [String], children: [UUID: [String]]) -> some View {
        let pinned = names.filter { vault.albumPreferences[$0]?.pinned == true }
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                CollectionUtilityPreview(expanded: $utilitiesExpanded, busy: busy, open: open)
                if !pinned.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        heading("Pinned", expanded: $pinnedExpanded, id: "album.pinned")
                        if pinnedExpanded {
                            previewStrip(pinned, children: nil)
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Button { open("albums:all") } label: {
                        HStack(spacing: 6) {
                            Text("Albums & Folders").font(.title2.bold()).multilineTextAlignment(.leading)
                            Image(systemName: "chevron.forward")
                                .font(.body.weight(.semibold)).foregroundStyle(muted)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("album.seeAll")
                    .accessibilityLabel("Albums & Folders").accessibilityAddTraits(.isHeader)
                    .accessibilityHint("View, create and organize albums and folders.")
                    .padding(.horizontal, 16)
                    previewStrip(names, children: children)
                }
            }
            .animation(disclosureAnimation, value: utilitiesExpanded)
            .animation(disclosureAnimation, value: pinnedExpanded)
            .padding(.bottom, 24)
        }
    }

    private func heading(_ title: String, expanded: Binding<Bool>, id: String) -> some View {
        Button { expanded.wrappedValue.toggle() } label: {
            HStack(spacing: 8) {
                Text(title).font(.title2.bold()).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(muted)
                    .rotationEffect(.degrees(expanded.wrappedValue ? (layoutDirection == .rightToLeft ? -90 : 90) : 0))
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

    private func previewStrip(_ names: [String], children: [UUID: [String]]?) -> some View {
        let side: CGFloat = textSize.isAccessibilitySize ? 212 : children == nil ? 130 : 170
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                if let children {
                    folders(children, list: false, side: side)
                }
                ForEach(names, id: \.self) { name in
                    album(name, list: false).frame(width: side, height: side)
                }
                if names.isEmpty && directory.folders.isEmpty {
                    Button { open("albums:all") } label: {
                        VStack(spacing: 12) {
                            Image(systemName: "rectangle.stack").font(.largeTitle)
                            Text("No Albums Yet").font(.subheadline.weight(.semibold))
                        }
                        .multilineTextAlignment(.center).foregroundStyle(muted)
                        .padding(10).frame(width: side, height: side)
                        .background(surface, in: RoundedRectangle(cornerRadius: 16))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Open Albums to create an album or folder.")
                }
            }.padding(.horizontal, 16)
        }.frame(height: side).scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func albumBrowser(_ names: [String], children: [UUID: [String]],
                              folder: AlbumFolder?, count: Int) -> some View {
        let visible = folder == nil && scope == .folders ? [] : names
        let includeFolders = folder == nil && scope != .albums && !directory.folders.isEmpty
        let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: asList || textSize.isAccessibilitySize ? 1 : 2)
        return ScrollView {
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
                    if includeFolders { folders(children, list: asList) }
                    ForEach(visible, id: \.self) { name in
                        album(name, list: asList)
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
                .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 24)
            }
        }
        .background(Calc84Palette.color(.canvas, theme: theme))
        .navigationTitle(folder?.name ?? "Albums")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                browserActions(folder, count: count)
            }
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
            ContentUnavailableView("No Folders", systemImage: "folder",
                                   description: Text("Tap + to create a folder."))
        } else if scope == .albums && !directory.folders.isEmpty {
            ContentUnavailableView("No Albums Here", systemImage: "rectangle.stack",
                                   description: Text("Clear the filter to open a folder or tap + to create an album."))
        } else {
            ContentUnavailableView("No Albums", systemImage: "rectangle.stack",
                                   description: Text("Tap + to create an album or folder."))
        }
    }

    @ViewBuilder private func browserActions(_ folder: AlbumFolder?, count: Int) -> some View {
        if let folder {
            Button("Add Albums", systemImage: "plus") { folderAction = .add(folder) }
                .labelStyle(.iconOnly).disabled(busy)
            Menu("Folder Options", systemImage: "ellipsis") {
                folderCommands(folder)
                Divider()
                lockCommand
            }
            .labelStyle(.iconOnly).menuOrder(.fixed)
            .accessibilityIdentifier("album.folderOptions")
        } else {
            Menu("Create Album or Folder", systemImage: "plus") {
                Button("New Album", systemImage: "rectangle.stack.badge.plus") { creation = .album }
                Button("New Folder", systemImage: "folder.badge.plus") { creation = .folder }
            }
            .labelStyle(.iconOnly).menuOrder(.fixed)
            .accessibilityIdentifier("collections.add")
            .disabled(busy)
            albumOptions(count: count)
        }
    }

    private var lockCommand: some View {
        Button("Lock & Return to Calculator", systemImage: "lock.fill", action: lock)
    }

    private func albumOptions(count: Int) -> some View {
        Menu("Album Options", systemImage: "ellipsis") {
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
            Divider()
            lockCommand
        }
        .labelStyle(.iconOnly).menuOrder(.fixed)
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

    private func folders(_ children: [UUID: [String]], list: Bool, side: CGFloat? = nil) -> some View {
        let sorted = directory.folders(sortedBy: displaySort)
        return ForEach(sorted) { folder in
            coverCard(folder.name, count: children[folder.id]?.count ?? 0, list: list, folder: true, tiles: []) {
                open("folder:" + folder.id.uuidString)
            }
            .frame(width: side, height: side)
            .contextMenu { folderCommands(folder) }
            .overlay(alignment: .top) {
                if list && folder.id != sorted.first?.id { listSeparator }
            }
        }
    }

    private func album(_ name: String, list: Bool) -> some View {
        let preference = vault.albumPreferences[name] ?? .init()
        let cover = memberships.cover(named: name, preference: preference)
        return coverCard(name, count: cover.count, list: list, pinned: preference.pinned, tiles: cover.tiles) {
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
                                if route != nil && pinned {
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
                else { Text("Touch and hold a snap in Library, tap Albums & Tags, then select this album.") }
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
        let size: MediaPreviewDecoder.Size
    }
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    let item: VaultItem
    let engine: VaultEngine
    var size: MediaPreviewDecoder.Size = .album
    @State private var image: UIImage?
    @State private var loaded: ThumbnailRequest?
    @State private var visible = false
    @State private var request = UUID()
    private var concealed: Bool {
        guard vault.unlocked else { return true }
        guard engine === vault.engine else { return item.isPreviewHidden }
        guard item.isPreviewHidden else { return !vault.permitsOverview(item.id, generation: vault.generation) }
        return !vault.permitsThumbnail(item.id, generation: vault.generation)
    }
    private var currentRequest: ThumbnailRequest {
        ThumbnailRequest(id: item.id, hidden: concealed, engine: ObjectIdentifier(engine),
                         generation: vault.generation, accessID: item.isPreviewHidden ? vault.previewAccess?.id : nil, size: size)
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
        }.onAppear { visible = true }
        .task(id: visible ? key : nil) {
            guard visible else { return }
            let generation = vault.generation, ticket = UUID()
            guard loaded != key || image == nil else { return }
            request = ticket; image = nil; loaded = nil
            guard !concealed else { return }
            guard item.thumbnailID != nil || (item.byteCount <= 8 * 1024 * 1024 && UTType(item.contentType)?.conforms(to: .image) == true),
                  let data = try? await engine.contents(id: item.thumbnailID ?? item.id), !Task.isCancelled else { return }
            let decoded = await MediaPreviewDecoder.decode(.data(data), size: size, priority: .userInitiated)
            guard !Task.isCancelled, visible, request == ticket, vault.generation == generation,
                  !concealed, key == currentRequest else { return }
            loaded = key; image = decoded
        }.onDisappear { visible = false; request = UUID(); loaded = nil; image = nil }.accessibilityHidden(true)
    }
}
#endif
