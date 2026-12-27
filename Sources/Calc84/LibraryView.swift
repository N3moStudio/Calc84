#if os(iOS)
import SwiftUI
import CalcCore
import PhotosUI
#if canImport(_PhotosUI_SwiftUI)
import _PhotosUI_SwiftUI

#endif
import UniformTypeIdentifiers

struct LibraryView: View {
    let close: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @State private var navigation = LibraryTabNavigation()
    @State private var selectingTabs = Set<LibraryTab>()

    static func searchPrompt(scope: String, largeText: Bool, theme: Calc84Theme) -> Text {
        Text(largeText ? "Search" : scope).foregroundColor(Calc84Palette.color(.muted, theme: theme))
    }

    var body: some View {
        destinations
            // Each authenticated session owns its picker bindings. A late
            // delivery to an old pane cannot write into a replacement session.
            .id(vault.generation)
            .accessibilityHidden(vault.photoImportReview != nil)
            .allowsHitTesting(vault.photoImportReview == nil)
            .overlay {
                if let review = vault.photoImportReview {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { }
                        ScrollView {
                            PhotoImportReviewView(review: review) {
                                if vault.photoImportReview?.id == review.id { vault.photoImportReview = nil }
                            }
                            .frame(maxWidth: .infinity).padding(24)
                        }
                            .scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(.center)
                    }
                }
            }
    }

    @ViewBuilder private var destinations: some View {
        let selected = Binding(get: { navigation.selected }, set: { tab in
            guard vault.unlocked else { return }
            let selecting = selectingTabs.contains(navigation.selected)
            navigation.select(tab, selecting: selecting)
        })
        if #available(iOS 18.0, *) {
            TabView(selection: selected) {
                Tab("Library", systemImage: LibraryTab.library.symbol, value: LibraryTab.library) { pane(.library) }
                Tab("Albums", systemImage: LibraryTab.albums.symbol, value: LibraryTab.albums) { pane(.albums) }
                Tab("Search", systemImage: LibraryTab.search.symbol, value: LibraryTab.search) { pane(.search) }
            }
        } else {
            TabView(selection: selected) {
                ForEach(LibraryTab.allCases, id: \.self) { tab in
                    pane(tab).tabItem { Label(tab.rawValue, systemImage: tab.symbol) }.tag(tab)
                }
            }
        }
    }

    private func pane(_ tab: LibraryTab) -> some View {
        LibraryPane(session: vault.generation, pageTab: tab, navigation: $navigation,
                    selecting: selectionBinding(for: tab), close: close)
    }

    private func selectionBinding(for tab: LibraryTab) -> Binding<Bool> {
        Binding(get: { selectingTabs.contains(tab) }, set: { selecting in
            if selecting { selectingTabs.insert(tab) } else { selectingTabs.remove(tab) }
        })
    }
}

private extension LibraryTab {
    var symbol: String {
        switch self {
        case .library: "photo.on.rectangle"
        case .albums: "rectangle.stack"
        case .search: "magnifyingglass"
        }
    }
}

private struct LibraryExportSelection: Identifiable {
    let id = UUID()
    let items: [VaultItem]
}

private struct LibraryPane: View {
    let session: UUID
    let pageTab: LibraryTab
    @Binding var navigation: LibraryTabNavigation
    @Binding var selecting: Bool
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @EnvironmentObject private var shared: SharedBackupModel
    @EnvironmentObject private var sharedFiles: SharedFilesModel
    @Environment(\.dynamicTypeSize) private var textSize
    @StateObject private var content = LibraryContentStore()
    @Environment(\.calc84Theme) private var theme
    @AppStorage("libraryDateSource") private var dateSource = LibraryDateSource.captured.rawValue
    @AppStorage("libraryNewestFirst") private var newestFirst = true
    @AppStorage("lastEncryptedExport") private var lastExport = 0.0
    @AppStorage("libraryNeedsBackup") private var needsBackup = true
    @State private var today = Calendar.current.startOfDay(for: Date())
    @State private var choosingMonth = false
    @State private var monthJump: LibraryMonthJump?
    let close: () -> Void
    @State private var photos: [PhotosPickerItem] = []
    @State private var files = false
    @State private var settings = false
    @State private var managingHidden = false
    @State private var backupCenter = false
    private var glassTint: GlassTint { .clear }

    @State private var searchFilter = "All"
    private var filter: String {
        switch pageTab {
        case .library: navigation.libraryFilter
        case .albums: navigation.albumPath.last ?? "All"
        case .search: searchFilter
        }
    }
    private var filteringUnfiledSnaps: Bool { filter == LibraryQuery.notInAnAlbum }
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var photoIndexingEnabled = false
    @State private var showingPhotoIndexing = false
    private var searching: Bool { pageTab == .search }
    private var searchScope: String {
        photoIndexingEnabled ? "Search names, albums, tags or text" : "Search names, albums or tags"
    }
    private var isActive: Bool { navigation.selected == pageTab }
    private enum AddDestination { case photos, files, backup }
    @State private var adding = false
    @State private var pendingAdd: AddDestination?
    @State private var photoPicker = false
    @State private var awaitingPhotos = false
    @State private var addingBackup = false
    @State private var removeReceived = false
    @State private var selection = Set<UUID>()
    @State private var deletion: LibraryDeletion?
    @State private var protection: ProtectionRequest?
    @State private var albumSheet = false
    @State private var exportSelection: LibraryExportSelection?
    private var showingAlbums: Bool { pageTab == .albums }
    private var visible: [VaultItem] { content.visible }
    private var sections: [LibrarySection] { content.sections }
    private var query: LibraryQuery {
        var query = LibraryQuery(filter: filter, search: search, dateSource: LibraryDateSource(rawValue: dateSource) ?? .captured, newestFirst: newestFirst)
        if showingAlbums && isActive {
            query.albumDay = today
            query.includeSmartCounts = navigation.albumPath.isEmpty
            if query.includeSmartCounts || filter == LibrarySmartAlbum.unprotected.route {
                // Refresh after Files changes too, even when no cloud receipt changes.
                _ = (lastExport, needsBackup)
                query.unprotected = cloud.backupHealth(for: vault).unprotectedIDs
            }
        }
        return query
    }
    // A successful import can be several pushes deep in a sheet. Dismiss
    // its owner, then select Library without unwinding the user's album path.
    private func viewLibraryAfterImport(_ sheet: Binding<Bool>) -> () -> Void {
        {
            guard sheet.wrappedValue, isActive, vault.unlocked, vault.generation == session else { return }
            sheet.wrappedValue = false
            if navigation.selected != .library { navigation.select(.library) }
        }
    }

    private var selectedItems: [VaultItem] { visible.filter { selection.contains($0.id) } }
    var body: some View {
        NavigationStack(path: showingAlbums ? $navigation.albumPath : .constant([])) {
            screen(albumDetail: false)
                .navigationTitle(pageTab.rawValue)
                .toolbar(.hidden, for: .navigationBar)
                .toolbar(selecting ? .hidden : .visible, for: .tabBar)
                .navigationDestination(for: String.self) { route in
                    screen(albumDetail: true)
                        .navigationTitle(selecting ? "\(selection.count.formatted()) Selected" : albumTitle(route))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar(.visible, for: .navigationBar)
                        .toolbar(selecting ? .hidden : .visible, for: .tabBar)
                        .toolbar {
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                if selecting {
                                    protectSelection
                                    Button("Cancel") { selection = []; selecting = false }
                                }
                                else {
                                    Button("Lock", systemImage: "lock.fill") { vault.lock(); close() }
                                    Button("Settings", systemImage: "gearshape") { settings = true }
                                }
                            }
                        }
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting { actionBar.modifier(AdaptiveLibraryBar()) }
        }
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
        .sheet(isPresented: $settings) {
            NavigationStack {
                VaultSettingsView(onViewLibrary: viewLibraryAfterImport($settings)).environmentObject(vault)
            }
        }
        .sheet(isPresented: $managingHidden) {
            NavigationStack {
                PhotoLockView(hiding: true, initiallyHidden: true)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { managingHidden = false }
                                .accessibilityIdentifier("library.hidden.done")
                        }
                    }
            }
        }
        .sheet(isPresented: $choosingMonth) {
            LibraryMonthPicker(sections: sections, source: LibraryDateSource(rawValue: dateSource) ?? .captured) {
                monthJump = $0
            }
        }
        .sheet(isPresented: $showingPhotoIndexing) {
            NavigationStack {
                PrivateSearchSettings(search: vault.textSearch)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingPhotoIndexing = false } } }
            }
        }
        .sheet(isPresented: $backupCenter) {
            NavigationStack {
                BackupSettingsView(onViewLibrary: viewLibraryAfterImport($backupCenter))
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { backupCenter = false } } }
            }
        }
        .sheet(isPresented: $adding, onDismiss: routeAdd) { addSheet }
        .onChange(of: adding) { _, presented in
            if presented { awaitingPhotos = false }
        }
        .sheet(isPresented: $addingBackup) {
            NavigationStack { BackupImportView(onViewLibrary: viewLibraryAfterImport($addingBackup)) }
        }
        .sheet(item: $exportSelection) { selection in
            ExportMediaView(items: selection.items).environmentObject(vault)
        }
        .sheet(item: $protection) { request in
            SelectionProtectionSheet(request: request)
        }
        .sheet(isPresented: $albumSheet) { albumEditor }
        .sheet(isPresented: $files) {
            NavigationStack { SharedFilesImportView(onViewLibrary: viewLibraryAfterImport($files)) }
        }
        .sheet(item: fileReview) {
            FileImportReviewView(review: $0).environmentObject(vault)
        }
        .photosPicker(isPresented: $photoPicker, selection: $photos, maxSelectionCount: 250, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: photos) { _, value in
            guard !value.isEmpty else { return }
            photos = []
            // The system may clear isPresented before delivering the selection.
            guard awaitingPhotos, session == vault.generation, vault.unlocked else { return }
            awaitingPhotos = false
            vault.importPhotos(value)
        }
        .onChange(of: content.revision) { _, _ in
            selection = content.visibleSelection(selection)
        }
        .onChange(of: selection) { _, value in if value.isEmpty { selecting = false } }
        .onChange(of: search) { _, _ in
            selection = []
            content.cancelPendingSearch()
        }
        .onChange(of: isActive) { _, active in if !active { searchFocused = false } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Calendar.current.startOfDay(for: Date())
        }
        .onChange(of: navigation.albumPath) { _, _ in if showingAlbums { selection = []; selecting = false } }
        .onReceive(vault.$items) { items in
            // Concealment changes must reach inactive tabs before they reappear.
            if isActive { vault.textSearch.prune(items: items) }
            content.update(items: items, query: query)
        }
        .task(id: query) {
            guard isActive else { return }
            let value = query
            if !value.search.isEmpty { do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return } }
            guard !Task.isCancelled else { return }
            content.update(items: vault.items, query: value)
        }
        .onReceive(vault.textSearch.$index) { index in
            guard searching else { return }
            photoIndexingEnabled = index.enabled
            guard isActive else { return }
            content.update(items: vault.items, query: query, recognizedText: index.enabled ? index.entries : [:])
        }
        .task(id: isActive) {
            guard isActive else { return }
            today = Calendar.current.startOfDay(for: Date())
            let index = vault.textSearch.index
            content.update(items: vault.items, query: query, recognizedText: searching && index.enabled ? index.entries : [:])
            await vault.refreshLibraryExtras()
        }
        .libraryDeletionAlert($deletion) { selection = []; selecting = false }
        .onReceive(vault.privacyInterruption) { _ in cancelAdd() }
        .onChange(of: vault.unlocked) { _, unlocked in
            if !unlocked {
                content.update(items: [], query: query, recognizedText: [:])
                cancelAdd(); protection = nil; managingHidden = false; selection = []; search = ""
            }
        }
        .confirmationDialog("Remove the received copy?", isPresented: $removeReceived, titleVisibility: .visible) {
            Button("Remove Received Copy", role: .destructive) { shared.discard() }
        } message: { Text("The original backup in Files stays where it is. You can choose it again with the Files picker.") }
        .alert("Couldn’t Complete", isPresented: Binding(get: { isActive && !settings && vault.photoImportReview == nil && vault.fileImportReview == nil && vault.message != nil }, set: { if !$0 && isActive { vault.message = nil } })) {
            Button("Close", role: .cancel) { vault.message = nil }
        } message: { Text(vault.message ?? "") }
    }
    private func albumTitle(_ route: String) -> String {
        if let smart = LibrarySmartAlbum(route: route) { return smart.title }
        return route.hasPrefix("album:") ? String(route.dropFirst(6)) : route == "All" ? "All Items" : route
    }
    private func screen(albumDetail: Bool) -> some View {
        VStack(spacing: 0) {
            if !albumDetail { header }
            if pageTab == .library && !selecting {
                BackupReminderView { backupCenter = true }
            }
            if shared.entry != nil || shared.working || shared.error != nil { receivedBackup }
            if sharedFiles.hasPending { receivedFiles }
            if searching { searchField }
            if !showingAlbums || albumDetail { filters }
            if albumDetail, let smart = LibrarySmartAlbum(route: filter), !visible.isEmpty {
                Text(smart.detail).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 15).padding(.vertical, 6)
            }
            if vault.busy {
                if let request = vault.pendingBackup, vault.unlocked, request.generation == session {
                    resumeBackup(requestID: request.id)
                } else if vault.importing || cloud.running {
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Text(vault.importing ? "Importing" : (cloud.activeProvider?.title ?? "Cloud"))
                                .fontWeight(.semibold)
                            if vault.importing { Text(vault.importCount).monospacedDigit() }
                            Spacer(minLength: 0)
                            if vault.importing { Button("Cancel") { vault.cancelImport() }.frame(minHeight: 44) }
                            else { Button("Pause") { cloud.pause() }.frame(minHeight: 44) }
                        }.font(.subheadline)
                        ProgressView(value: vault.importing ? vault.progress : cloud.progress)
                            .progressViewStyle(.linear)
                            .accessibilityLabel(vault.importing ? "Importing" : cloud.phase)
                    }.padding(.horizontal, 15).padding(.bottom, 6)
                } else {
                    OperationProgressView(title: "Working", detail: vault.status, progress: nil)
                        .padding(12).background(Calc84Palette.color(.surface, theme: theme))
                }
            }
            if vault.failedImportCount > 0 && !vault.busy {
                Button("Retry \(vault.failedImportCount) Unimported Items") { vault.retryImports() }.frame(minHeight: 44)
            }
            if showingAlbums && !albumDetail {
                AlbumLibraryView(items: content.albumItems, engine: vault.engine, smartCounts: content.smartCounts) { value in
                    navigation.openAlbum(value); selection = []
                }
            } else {
                MemoryGrid(sections: sections, engine: vault.engine, columns: textSize.isAccessibilitySize ? 2 : 3,
                    style: .clearGlass, grouping: "Snaps", selection: selection, selecting: selecting,
                    busy: vault.busy, setSelection: { selection = $0; selecting = !$0.isEmpty },
                    identity: filter + "|" + search + "|" + dateSource + "|" + String(newestFirst), open: open, action: itemAction,
                    viewerVault: vault, documentSession: pageTab == .library ? session : nil,
                    contentRevision: content.revision, beginSelection: { item in selection = [item.id]; selecting = true }, theme: theme, jump: monthJump, indicators: cloud.indicators(for: vault.cloudPreferences))
                    .opacity(visible.isEmpty ? 0 : 1)
                    .overlay {
                        // Keep the presentation owner alive if unfavoriting the
                        // current photo empties this query while its viewer is open.
                        if visible.isEmpty && content.isSearching {
                            ProgressView("Searching…")
                        } else if visible.isEmpty {
                            emptyLibrary
                        }
                    }
            }
        }
        .background(Calc84Palette.color(.canvas, theme: theme))
    }
    private var searchField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    .accessibilityHidden(true)
                TextField(searchScope, text: $search, prompt: LibraryView.searchPrompt(
                    scope: searchScope, largeText: textSize.isAccessibilitySize, theme: theme))
                    .accessibilityLabel(searchScope)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                if !search.isEmpty {
                    Button(action: clearSearch) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Clear Search Query")
                }
            }
            .frame(minHeight: 44)
            .padding(.leading, 14)
            .padding(.trailing, search.isEmpty ? 14 : 0)
            .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 12))
            if textSize.isAccessibilitySize {
                Text(searchScope)
                    .font(.caption)
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }
    private func clearSearch() {
        search = ""
        searchFocused = true
    }
    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label(emptyTitle, systemImage: filter == "Recently Deleted" ? "trash" : "photo.on.rectangle")
        } description: {
            Text(vault.pendingBackup != nil && search.isEmpty && ["All", "Photos", "Videos"].contains(filter)
                ? "Save or cancel the backup before adding more items."
                : !search.isEmpty ? (photoIndexingEnabled ? "Try a different name, album, tag or word inside an indexed photo." : "Try a different name, album or tag. Turn on Photo Indexing to search words in photos.")
                : filter == "Recently Deleted" ? "Deleted items stay here until you remove them permanently."
                : filter == "Favorites" ? "Open a snap and use its options menu to add it to Favs."
                : filter == "Photos" ? "Tap Add to import photos, or clear this filter to see everything."
                : filter == "Videos" ? "Tap Add to import videos, or clear this filter to see everything."
                : filteringUnfiledSnaps ? "Snaps appear here until you add them to an album."
                : filter.hasPrefix("album:") ? "Select snaps in Library and choose Add to Album."
                : LibrarySmartAlbum(route: filter)?.detail ?? "Add photos, videos, files or a backup.")
        } actions: {
            if !search.isEmpty {
                VStack(spacing: 8) {
                    Button("Clear Search", systemImage: "xmark.circle", action: clearSearch)
                        .buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)
                    if !photoIndexingEnabled {
                        Button("Photo Indexing") { showingPhotoIndexing = true }
                            .frame(minHeight: 44)
                    }
                }
            }
            else if !showingAlbums && filter != "All" {
                Button("Show All Snaps", systemImage: "rectangle.grid.2x2", action: resetFilter)
                    .buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)
                    .accessibilityHint("Clears the current library filter.")
            }
            else if pageTab == .library && filter == "All" && !selecting && !vault.busy {
                Button { adding = true } label: {
                    Label("Add Photos or Files", systemImage: "plus")
                        .foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
                }
                .tint(Calc84Palette.color(.accent, theme: theme))
                .buttonStyle(.borderedProminent).controlSize(.large)
                .accessibilityHint("Choose photos, videos, files or a backup.")
            }
        }
    }
    private var emptyTitle: String {
        if !search.isEmpty { return filteringUnfiledSnaps ? "No Unfiled Matches" : "No Matches" }
        if let smart = LibrarySmartAlbum(route: filter) {
            return smart == .anniversary ? "No Memories Today" : smart == .unprotected ? "No Unprotected Items" : "No \(smart.title)"
        }
        switch filter {
        case "Recently Deleted": return "Nothing Deleted"
        case "Photos": return "No Photos"
        case "Videos": return "No Videos"
        case "Favorites": return "No Favs Yet"
        case LibraryQuery.notInAnAlbum: return "No Unfiled Snaps"
        default: return filter.hasPrefix("album:") ? "This Album Is Empty" : "Your memories go here"
        }
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { vault.lock(); close() } label: {
                    librarySymbol("lock.fill")
                }.accessibilityLabel("Lock & Return to Calculator")
                    .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
                if !textSize.isAccessibilitySize { headerTitle }
                Spacer(minLength: 0)
                if selecting {
                    protectSelection
                    Button("Cancel") { selection = []; selecting = false }
                        .font(.body.weight(.semibold)).fixedSize(horizontal: true, vertical: false).frame(minHeight: 44)
                } else { headerActions }
            }
            // Give large text its own row instead of shrinking it beside the controls.
            if textSize.isAccessibilitySize { headerTitle.padding(.horizontal, 2) }
        }.padding(.horizontal, 14).padding(.vertical, Calc84Layout.headerInset)
    }
    private func librarySymbol(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.title3.weight(.semibold))
            .dynamicTypeSize(.xSmall ... .xxxLarge)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
    @ViewBuilder private var protectSelection: some View {
        if filter != "Recently Deleted" {
            Button {
                guard vault.unlocked, isActive, session == vault.generation, !selection.isEmpty,
                      selection == content.visibleSelection(selection) else { return }
                protection = ProtectionRequest(ids: selection, session: session)
            } label: {
                ViewThatFits(in: .horizontal) {
                    Text("Protect").font(.body.weight(.semibold)).fixedSize()
                    Image(systemName: "shield")
                }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Protect")
            .accessibilityHint("Hide previews, prevent deletion or block cloud uploads.")
            .accessibilityIdentifier("library.protect")
            .disabled(vault.busy || selection.isEmpty)
        }
    }
    @ViewBuilder private var headerActions: some View {
        let add = Button { adding = true } label: {
            librarySymbol("plus")
        }
        .accessibilityLabel("Add to Library").disabled(vault.busy)
        let settingsButton = Button { settings = true } label: { librarySymbol("gearshape") }
            .accessibilityLabel("Settings")
        #if targetEnvironment(simulator) && CALC84_REVIEW_B
        HStack(spacing: 0) {
            add
            Divider().frame(height: 20).accessibilityHidden(true)
            settingsButton
        }.modifier(Calc84Glass(tint: glassTint, shape: Capsule(), interactive: false))
        #else
        add.foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
            .background(Calc84Palette.color(.accent, theme: theme).opacity(vault.busy ? 0.45 : 1), in: Circle())
        settingsButton.modifier(Calc84Glass(tint: glassTint, shape: Circle()))
        #endif
    }
    private var headerTitle: some View {
        Text(selecting ? "\(selection.count.formatted()) \(selection.count == 1 ? "Snap Selected" : "Snaps Selected")" : showingAlbums ? "Albums" : searching ? "Search" : "Library")
            .font(Calc84Layout.headerFont).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
    private func resumeBackup(requestID: UUID) -> some View {
        Button {
            // The existing Backups screen owns the picker and its cancellation.
            guard isActive, vault.unlocked, session == vault.generation,
                  vault.pendingBackup?.id == requestID else { return }
            backupCenter = true
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Resume Backup").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Calc84Palette.color(.text, theme: theme))
                    Text("Save the encrypted copy to Files or cancel.")
                        .font(.caption).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    .accessibilityHidden(true)
            }.frame(minHeight: 44).padding(.horizontal, 14).padding(.vertical, 8)
                .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("Resume Backup")
            .accessibilityHint("Save the encrypted copy to Files or cancel.")
            .accessibilityIdentifier("backup.resume")
            .padding(.horizontal, 14).padding(.bottom, 8)
    }
    private var receivedFiles: some View {
        Button { files = true } label: {
            HStack(spacing: 12) {
                if sharedFiles.working { ProgressView().frame(width: 28) }
                else { Image(systemName: sharedFiles.error == nil ? "doc.on.doc" : "exclamationmark.circle").font(.title2).frame(width: 28) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(sharedFiles.working ? "Preparing files…" : sharedFiles.error != nil ? "Files need attention" : "\(sharedFiles.entries.count.formatted()) \(sharedFiles.entries.count == 1 ? "file received" : "files received")")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Calc84Palette.color(.text, theme: theme))
                    Text(sharedFiles.working ? "Your received copies are being processed" : sharedFiles.error != nil ? "Review the import" : "Ready to import into your library")
                        .font(.caption).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }.frame(minHeight: 44).padding(14)
                .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).padding(.horizontal, 14).padding(.bottom, 8)
    }
    private var receivedBackup: some View {
        HStack(spacing: 6) {
            Button { addingBackup = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.badge.arrow.up").font(.title2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(shared.working ? "Receiving backup…" : shared.error != nil ? "Review received backup" : "Backup received")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Calc84Palette.color(.text, theme: theme))
                        Text("Import into your library").font(.caption).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }.fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
            }.disabled(shared.working || vault.busy)
            Button("Remove Received Copy", systemImage: "xmark") { removeReceived = true }
                .labelStyle(.iconOnly).font(.system(size: 22)).frame(width: 44, height: 44).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                .disabled(shared.working || vault.busy)
        }.padding(.leading, 14).padding(.vertical, 7)
            .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 14).padding(.bottom, 8)
    }
    private var filters: some View {
        Group {
            if showingAlbums { countAndSort }
            else if textSize.isAccessibilitySize { stackedFilters }
            else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        snapCount.fixedSize(horizontal: true, vertical: false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        // Measure the complete labels before deciding to stack.
                        filterButtons.fixedSize(horizontal: true, vertical: false)
                        hiddenShortcut.fixedSize(horizontal: true, vertical: false)
                        sortMenu
                    }
                    stackedFilters
                }
            }
        }.padding(.horizontal, 16).padding(.bottom, 8)
    }
    private var stackedFilters: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                snapCount
                Spacer(minLength: 0)
                hiddenShortcut
                sortMenu
            }
            ViewThatFits(in: .horizontal) {
                filterButtons.fixedSize(horizontal: true, vertical: false)
                // Keep all actions discoverable at accessibility sizes. Only
                // scroll if even a pair of controls is wider than the window.
                VStack(alignment: .leading, spacing: 8) {
                    filterRow(Array(filterValues.prefix(2)))
                    filterRow(Array(filterValues.dropFirst(2)))
                }.fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal) {
                    filterButtons.fixedSize(horizontal: true, vertical: false)
                }.scrollIndicators(.visible)
                    .accessibilityLabel("Snap filters")
                    .accessibilityHint(pageTab == .library && filter != "All"
                        ? "Swipe horizontally for All, Photos, Videos and Favs."
                        : "Swipe horizontally for Photos, Videos and Favs.")
            }
        }
    }
    @ViewBuilder private var hiddenShortcut: some View {
        if pageTab == .library && !selecting && content.hasHiddenPreviews {
            Button { managingHidden = true } label: {
                Text("Hidden").font(.subheadline.weight(.semibold))
                    .fixedSize().frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(Calc84Palette.color(.accent, theme: theme))
            .accessibilityHint("Manage hidden previews for photos and videos.")
            .accessibilityIdentifier("library.hidden")
        }
    }
    private var countAndSort: some View {
        HStack(spacing: 8) { snapCount; Spacer(minLength: 0); sortMenu }
    }
    private var canJumpToMonth: Bool { visible.contains { !$0.isPreviewHidden } }
    private var sortHint: Text {
        if canJumpToMonth {
            return showingAlbums ? Text("Jump to a month.") : Text("Jump to a month or filter by album membership.")
        }
        return showingAlbums ? Text("Change the sort order.") : Text("Change the sort order or filter by album membership.")
    }
    private var sortMenu: some View {
        let order = newestFirst ? "newest first" : "oldest first"
        let albumScope = filteringUnfiledSnaps ? ", \(LibraryQuery.notInAnAlbum)" : ""
        return Menu {
            sortAndFilterOptions
        } label: {
            Image(systemName: filteringUnfiledSnaps ? "line.3.horizontal.decrease.circle.fill" : "arrow.up.arrow.down")
                .font(.system(size: 22)).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Sort Snaps")
        .accessibilityValue("\((LibraryDateSource(rawValue: dateSource) ?? .captured).title), \(order)\(albumScope)")
        .accessibilityHint(sortHint)
    }
    @ViewBuilder private var sortAndFilterOptions: some View {
        Picker("Sort by", selection: $dateSource) {
            ForEach(LibraryDateSource.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }
        Toggle("Newest First", isOn: $newestFirst)
        if canJumpToMonth {
            Button("Jump to Month", systemImage: "calendar") { choosingMonth = true }
        }
        if !showingAlbums {
            Section("Filter") {
                Toggle(LibraryQuery.notInAnAlbum, isOn: Binding(
                    get: { filteringUnfiledSnaps },
                    set: { setFilter($0 ? LibraryQuery.notInAnAlbum : "All") }
                ))
            }
        }
    }
    private var snapCount: some View {
        Group {
            if showingAlbums { countLabel.frame(maxWidth: .infinity, alignment: .leading) }
            else {
                Button(action: resetFilter) {
                    countLabel.frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Clears the current filter.")
            }
        }.frame(minHeight: 44)
            .contextMenu { sortAndFilterOptions }
    }
    private func setFilter(_ value: String) {
        guard isActive, vault.unlocked, vault.generation == session, filter != value else { return }
        switch pageTab {
        case .library: navigation.libraryFilter = value
        case .search: searchFilter = value
        case .albums: return
        }
        selection = []
    }
    private func resetFilter() {
        setFilter("All")
    }
    private var countLabel: some View {
        let count = "\(visible.count.formatted()) \(visible.count == 1 ? "Snap" : "Snaps")"
        return Text(filteringUnfiledSnaps ? "\(count) Without Albums" : count).font(.subheadline.weight(.semibold)).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private func filterLabel(_ value: String) -> some View {
        let text = value == "Favorites" ? "Favs" : value
        #if targetEnvironment(simulator) && CALC84_REVIEW_B
        if value == "All" {
            Text(text).font(.subheadline.weight(.semibold)).fixedSize()
        } else {
            Image(systemName: value == "Photos" ? "photo" : value == "Videos" ? "video" : "heart")
                .font(.body.weight(.medium)).dynamicTypeSize(.xSmall ... .xxxLarge)
                .accessibilityLabel(text)
        }
        #else
        Text(text).font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: true, vertical: true)
        #endif
    }
    private var filterValues: [String] {
        pageTab == .library && filter != "All"
            ? ["All", "Photos", "Videos", "Favorites"] : ["Photos", "Videos", "Favorites"]
    }
    private var filterButtons: some View { filterRow(filterValues) }
    private func filterRow(_ values: [String]) -> some View {
        HStack(spacing: Calc84Layout.filterSpacing) {
            ForEach(values, id: \.self) { value in
                let selected = filter == value
                Button { setFilter(selected ? "All" : value) } label: {
                    filterLabel(value)
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .fixedSize(horizontal: true, vertical: true)
                        .foregroundStyle(Calc84Palette.color(selected ? .onAccent : .text, theme: theme))
                        .background(Calc84Palette.color(selected ? .accent : .surface, theme: theme), in: Capsule())
                        .overlay { Capsule().strokeBorder(Calc84Palette.color(.text, theme: theme).opacity(selected ? 0 : 0.22)) }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CalcKeyStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint(value == "All" || selected ? Text("Show all snaps.") : Text("Filter the library."))
            }
        }
    }
    private func cancelAdd() {
        awaitingPhotos = false
        pendingAdd = nil
        photos = []
        adding = false
        photoPicker = false
        files = false
        addingBackup = false
        backupCenter = false
    }

    private var fileReview: Binding<FileImportReview?> {
        let id = vault.fileImportReview?.id
        return Binding(get: { isActive ? vault.fileImportReview : nil }, set: { value in
            // A late dismissal must not clear a newer review.
            guard isActive, let id, vault.fileImportReview?.id == id, value == nil else { return }
            vault.fileImportReview = nil
        })
    }

    private var addSheet: some View {
        NavigationStack {
            ThemedList {
                Button { pendingAdd = .photos; adding = false } label: {
                    Label("Photos & Videos", systemImage: "photo.on.rectangle").frame(minHeight: 44)
                }
                Button { pendingAdd = .files; adding = false } label: { Label("Import from Files", systemImage: "folder").frame(minHeight: 44) }
                Button { pendingAdd = .backup; adding = false } label: { Label("From a Backup", systemImage: "externaldrive.badge.plus").frame(minHeight: 44) }
            }.navigationTitle("Add to Library").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { adding = false } } }
        }.presentationDetents([.medium, .large])
    }
    private func routeAdd() {
        defer { pendingAdd = nil }
        guard session == vault.generation, vault.unlocked, let destination = pendingAdd else { return }
        switch destination {
        case .photos: awaitingPhotos = true; photoPicker = true
        case .files: files = true
        case .backup: addingBackup = true
        }
    }
    private var actionBar: some View {
        let canDelete = selectedItems.contains { !$0.isDeletionProtected }
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            if filter == "Recently Deleted" {
                Button { Task { await vault.updateMany(selectedItems, deleted: false); selection = [] } } label: {
                    selectionActionLabel("Restore", symbol: "arrow.uturn.backward")
                }
            } else {
                Button {
                    let items = selectedItems
                    if !items.isEmpty { exportSelection = LibraryExportSelection(items: items) }
                } label: {
                    selectionActionLabel("Share", symbol: "square.and.arrow.up")
                }
                .accessibilityLabel("Share")
                .accessibilityIdentifier("library.selection.share")
                Button { albumSheet = true } label: {
                    selectionActionLabel("Add to Album", symbol: "rectangle.stack.badge.plus")
                }
                .accessibilityLabel("Add to Album")
                .accessibilityIdentifier("library.selection.album")
            }
            Button(role: .destructive) {
                deletion = LibraryDeletion(items: selectedItems, generation: vault.generation, permanently: filter == "Recently Deleted")
            } label: {
                selectionActionLabel("Delete", symbol: "trash")
            }
            .disabled(!canDelete)
            .opacity(canDelete ? 1 : 0.4)
            .accessibilityLabel("Delete")
            .accessibilityHint("Locked items stay in your library.")
            .accessibilityIdentifier("library.selection.delete")
        }.padding(6).disabled(vault.busy || selection.isEmpty)
    }
    private func selectionActionLabel(_ title: String, symbol: String) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 4))
        return layout {
            Image(systemName: symbol)
            Text(title).font(textSize.isAccessibilitySize ? .body : .caption)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, minHeight: 48).contentShape(Rectangle())
    }
    private func open(_ item: VaultItem) {
        if selecting { if !selection.insert(item.id).inserted { selection.remove(item.id) } }
    }
    private func itemAction(_ action: String, _ item: VaultItem) {
        switch action {
        case "favorite": vault.update(item, favorite: item.favorite != true)
        case "export": exportSelection = LibraryExportSelection(items: [item])
        case "album": selection = [item.id]; albumSheet = true
        case "delete": deletion = LibraryDeletion(items: [item], generation: vault.generation, permanently: item.deletedAt != nil)
        case "restore": vault.update(item, deleted: false)
        default: break
        }
    }
    private var albumEditor: some View {
        NavigationStack {
            AlbumTagEditor(ids: content.visibleSelection(selection)) { albumSheet = false; selection = [] }
        }
    }
}
private struct AdaptiveLibraryBar: ViewModifier {
    @Environment(\.dynamicTypeSize) private var textSize
    func body(content: Content) -> some View {
        Group {
            if textSize.isAccessibilitySize {
                content.modifier(Calc84Glass(tint: .clear, shape: RoundedRectangle(cornerRadius: 24), interactive: false))
            } else {
                content.modifier(FloatingLibraryBar())
            }
        }
        .padding(.horizontal, textSize.isAccessibilitySize ? 14 : 30)
        .padding(.vertical, 8)
    }
}
#endif
