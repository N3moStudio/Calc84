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
    @State private var addSession: UUID?
    @State private var timeline: LibraryTimeline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.calc84Theme) private var theme

    init(close: @escaping () -> Void, timeline: LibraryTimeline = LibraryTimeline()) {
        self.close = close
        _timeline = State(initialValue: timeline)
    }

    static func searchPrompt(scope: String, largeText: Bool, theme: Calc84Theme) -> Text {
        Text(largeText ? "Search" : scope).foregroundColor(Calc84Palette.color(.muted, theme: theme))
    }

    var body: some View {
        GeometryReader { frame in
            let docked = canDockAdd(in: frame.size)
            destinations(docked: docked)
                .overlay(alignment: .bottom) {
                    if navigation.selected == .library, !selectingTabs.contains(.library), vault.unlocked {
                        if timeline.compact {
                            LibraryTimelineDock(state: $timeline) { navigation.select(.search) }
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                        } else if docked {
                            dockAdd(session: vault.generation)
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.92)))
                        }
                    }
                }
        }
            // Each authenticated session owns its picker bindings. A late
            // delivery to an old pane cannot write into a replacement session.
            .id(vault.generation)
            .onChange(of: vault.generation) { _, _ in timeline = LibraryTimeline() }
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

    // The separated Search control leaves room for Add on the portrait
    // phone dock. A standard tab bar has no gap, so keep Add in the header.
    private func canDockAdd(in size: CGSize) -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        return UIDevice.current.userInterfaceIdiom == .phone && size.width >= 390 &&
            size.height > size.width
    }

    private func dockAdd(session: UUID) -> some View {
        Button {
            guard vault.unlocked, vault.generation == session, navigation.selected == .library,
                  !selectingTabs.contains(.library), !vault.busy else { return }
            addSession = session
        } label: {
            Image(systemName: "plus").font(.title2.weight(.semibold))
                .dynamicTypeSize(.xSmall ... .xxxLarge)
                .foregroundStyle(Calc84Palette.color(vault.busy ? .muted : .text, theme: theme))
                .frame(width: 56, height: 56).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(Calc84Glass(tint: .clear, shape: Circle()))
        .accessibilityLabel("Add to Library")
        .disabled(vault.busy)
        // Keep Search, the main tab group and their native gestures intact.
        .padding(.trailing, 98).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    @ViewBuilder private func destinations(docked: Bool) -> some View {
        let selected = Binding(get: { navigation.selected }, set: { tab in
            guard vault.unlocked else { return }
            let selecting = selectingTabs.contains(navigation.selected)
            if tab == .library && navigation.selected == .library && timeline.level != .all && !selecting {
                timeline = LibraryTimeline()
                return
            }
            navigation.select(tab, selecting: selecting)
        })
        if #available(iOS 18.0, *) {
            TabView(selection: selected) {
                Tab("Library", systemImage: LibraryTab.library.symbol, value: LibraryTab.library) { pane(.library, docked: docked) }
                Tab("Collections", systemImage: LibraryTab.albums.symbol, value: LibraryTab.albums) { pane(.albums) }
                Tab(value: LibraryTab.search, role: .search) { pane(.search) } label: {
                    Label("Search", systemImage: navigation.selected == .search ? "magnifyingglass.circle.fill" : LibraryTab.search.symbol)
                }
            }
        } else {
            TabView(selection: selected) {
                ForEach(LibraryTab.allCases, id: \.self) { tab in
                    pane(tab).tabItem { Label(tab.rawValue, systemImage: tab.symbol) }.tag(tab)
                }
            }
        }
    }

    private func pane(_ tab: LibraryTab, docked: Bool = false) -> some View {
        let session = vault.generation
        let adding = Binding<Bool>(get: {
            tab == .library && addSession == session
        }, set: { presented in
            guard tab == .library, session == vault.generation else { return }
            addSession = presented ? session : nil
        })
        return LibraryPane(session: session, pageTab: tab, navigation: $navigation, timeline: $timeline,
                           selecting: selectionBinding(for: tab), dockedAdd: docked, adding: adding, close: close)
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
        case .library: "photo.on.rectangle.fill"
        case .albums: "rectangle.stack.fill"
        case .search: "magnifyingglass"
        }
    }
}

private extension ToolbarContent {
    @ToolbarContentBuilder
    func albumGlassBackground() -> some ToolbarContent {
        if #available(iOS 26.0, *) { sharedBackgroundVisibility(.hidden) }
        else { self }
    }
}

private struct LibraryExportSelection: Identifiable {
    let id = UUID()
    let items: [VaultItem]
}

/// Store only a builder, never the nested view value. Each layer returns
/// before SwiftUI evaluates the next body. Eagerly calling the pane's
/// getters in sequence overflowed the iPhone stack when unlocking.
/// Keep this boundary outside individual cells so grid identity is unchanged.
private struct LibraryPaneLayer<Content: View>: View {
    private let build: @MainActor () -> Content

    init(@ViewBuilder _ build: @escaping @MainActor () -> Content) {
        self.build = build
    }

    var body: some View { build() }
}

private struct LibraryPane: View {
    let session: UUID
    let pageTab: LibraryTab
    @Binding var navigation: LibraryTabNavigation
    @Binding var timeline: LibraryTimeline
    @Binding var selecting: Bool
    let dockedAdd: Bool
    @Binding var adding: Bool
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @EnvironmentObject private var shared: SharedBackupModel
    @EnvironmentObject private var sharedFiles: SharedFilesModel
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var content = LibraryContentStore()
    @StateObject private var deletedOrder = UtilityOrder(.recentlyDeleted)
    @StateObject private var hiddenOrder = UtilityOrder(.hidden)
    @State private var temporaryPreviewSession: UUID?
    @Environment(\.calc84Theme) private var theme
    @AppStorage("libraryDateSource") private var dateSource = LibraryDateSource.captured.rawValue
    @AppStorage("libraryNewestFirst") private var storedNewestFirst: Bool?
    private var newestFirst: Bool { storedNewestFirst ?? (pageTab != .library) }
    // Change the reset key and the corresponding sections in one pass.
    // SwiftUI delivers the sort preference before the content store updates.
    private var newestAtBottom: Bool { pageTab == .library && !content.displayedNewestFirst }
    private var floatsOverGrid: Bool {
        if #available(iOS 26.0, *) { return !selecting && (pageTab == .library || showingAlbums) }
        return false
    }
    @AppStorage("lastEncryptedExport") private var lastExport = 0.0
    @AppStorage("libraryNeedsBackup") private var needsBackup = true
    @State private var today = Calendar.current.startOfDay(for: Date())
    let close: () -> Void
    @State private var files = false
    @State private var settings = false
    @State private var backupCenter = false
    private var glassTint: GlassTint { .clear }

    @State private var searchFilter = "All"
    private var filter: String {
        switch pageTab {
        case .library: navigation.libraryFilter
        case .albums: navigation.albumPath.last.map { isDirectory($0) ? "All" : $0 } ?? "All"
        case .search: searchFilter
        }
    }
    private var filteringUnfiledSnaps: Bool { filter == LibraryQuery.notInAnAlbum }
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var albumsExpanded = true
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var photoIndexingEnabled = false
    @State private var showingPhotoIndexing = false
    private var searching: Bool { pageTab == .search }
    private var searchScope: String {
        photoIndexingEnabled ? "Search names, albums, tags or text" : "Search names, albums or tags"
    }
    private var isActive: Bool { navigation.selected == pageTab }
    private var browsingPeriods: Bool { pageTab == .library && timeline.level != .all }
    private var compactDock: Bool { pageTab == .library && timeline.compact }
    private func changeDock(_ compact: Bool) {
        guard isActive, pageTab == .library, !selecting, !browsingPeriods, timeline.compact != compact,
              vault.unlocked, session == vault.generation else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.34)) { timeline.compact = compact }
    }
    private enum AddDestination { case photos, files, backup }
    @State private var pendingAdd: AddDestination?
    @State private var photoPicker = false
    @State private var photoRequest: UUID?
    @State private var addingBackup = false
    @State private var removeReceived = false
    @State private var selection = Set<UUID>()
    @State private var deletion: LibraryDeletion?
    @State private var protection: ProtectionRequest?
    @State private var albumSheet = false
    @State private var customizingAlbum = false
    @State private var addingToAlbum = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var exportSelection: LibraryExportSelection?
    private var showingAlbums: Bool { pageTab == .albums }
    private var visible: [VaultItem] { content.displayedFilter == filter ? content.visible : [] }
    private var sections: [LibrarySection] { content.displayedFilter == filter ? content.sections : [] }
    @State private var leadingSection: (revision: UUID, index: Int)?
    private var denseLibrary: Bool { pageTab == .library && visible.count >= 5 && !textSize.isAccessibilitySize }
    private var observeLeadingSection: ((Int) -> Void)? {
        guard denseLibrary else { return nil }
        return { [revision = content.revision] index in
            leadingSection = (revision, index)
        }
    }
    private var leadingMonth: LibrarySection? {
        guard denseLibrary, scenePhase == .active, vault.unlocked, vault.generation == session else { return nil }
        let index = leadingSection.flatMap { $0.revision == content.revision ? $0.index : nil }
            ?? (newestAtBottom ? sections.count - 1 : 0)
        return sections.indices.contains(index) ? sections[index] : nil
    }
    private var headerMonth: Date? {
        guard filter == "All", let group = leadingMonth else { return nil }
        return LibraryOverviewMonth.headerDate(group) { vault.permitsOverview($0, generation: session) }
    }
    private var hiddenGrid: Bool { showingAlbums && filter == "Hidden" }
    private var utilityOrder: UtilityOrder? {
        if hiddenGrid { return hiddenOrder }
        return showingAlbums && filter == "Recently Deleted" ? deletedOrder : nil
    }
    private var gridOrder: String {
        utilityOrder?.identity ?? (content.displayedSource.rawValue + "|" + String(content.displayedNewestFirst))
    }
    private var query: LibraryQuery {
        let source = utilityOrder?.source ?? LibraryDateSource(rawValue: dateSource) ?? .captured
        var query = LibraryQuery(filter: filter, search: search, dateSource: source,
                                 newestFirst: utilityOrder?.newestFirst ?? newestFirst)
        query.manualOrder = utilityOrder?.manualOrder
        if showingAlbums && isActive {
            query.albumDay = today
            query.includeSmartCounts = navigation.albumPath.isEmpty || navigation.albumPath.last == "utilities:all"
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
    private var directoryPath: Binding<[String]> {
        showingAlbums ? $navigation.albumPath : .constant([])
    }

    private var paneRoot: some View {
        LibraryPaneLayer { screen(albumDetail: false) }
            .allowsHitTesting(!browsingPeriods)
            .accessibilityHidden(browsingPeriods)
            .overlay {
                if pageTab == .library {
                    LibraryHighlightsLayer(state: $timeline, sections: sections, revision: content.revision,
                        source: content.displayedSource, newestFirst: content.displayedNewestFirst,
                        session: session, leadingDate: headerMonth)
                }
            }
            .navigationTitle(pageTab.rawValue)
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(selecting || compactDock ? .hidden : .visible, for: .tabBar)
            .toolbarBackground(floatsOverGrid ? .hidden : .automatic, for: .tabBar)
            .navigationDestination(for: String.self) { route in
                albumDestination(route)
            }
    }

    private var paneNavigation: some View {
        NavigationStack(path: directoryPath) { LibraryPaneLayer { paneRoot } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { actionBar.modifier(AdaptiveLibraryBar()) }
            }
            .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
    }

    private var settingsSheets: some View {
        LibraryPaneLayer { paneNavigation }
            .sheet(isPresented: $settings) {
                NavigationStack {
                    VaultSettingsView(onViewLibrary: viewLibraryAfterImport($settings)).environmentObject(vault)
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
    }

    private var backupSheets: some View {
        LibraryPaneLayer { settingsSheets }
            .sheet(isPresented: $adding, onDismiss: routeAdd) { addSheet }
            .onChange(of: adding) { _, presented in
                if presented { photoRequest = nil }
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
    }

    private var presentingPreviewOptions: Binding<Bool> {
        Binding(get: { temporaryPreviewSession != nil }, set: { if !$0 { temporaryPreviewSession = nil } })
    }

    private var albumSheets: some View {
        LibraryPaneLayer { backupSheets }
            .sheet(isPresented: $albumSheet) { albumEditor }
            .sheet(isPresented: presentingPreviewOptions) {
                if let ticket = temporaryPreviewSession, vault.generation == ticket, vault.unlocked {
                    TemporaryPreviewSheet(session: ticket)
                }
            }
            .sheet(isPresented: $addingToAlbum) {
                if showingAlbums, filter.hasPrefix("album:") {
                    NavigationStack { AlbumSnapPicker(name: albumTitle(filter), generation: session) }
                }
            }
            .sheet(isPresented: $customizingAlbum) {
                if showingAlbums, filter.hasPrefix("album:") {
                    let name = albumTitle(filter)
                    NavigationStack {
                        AlbumCustomizationView(name: name, preference: vault.albumPreferences[name] ?? .init())
                    }
                }
            }
    }

    private var importPickers: some View {
        LibraryPaneLayer { albumSheets }
            .sheet(isPresented: $files) {
                NavigationStack { SharedFilesImportView(onViewLibrary: viewLibraryAfterImport($files)) }
            }
            .sheet(item: fileReview) {
                FileImportReviewView(review: $0).environmentObject(vault)
            }
            .photosPicker(isPresented: $photoPicker, selection: photoSelection, maxSelectionCount: 250, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current, photoLibrary: .shared())
            .onChange(of: photoPicker) { _, presented in
                if !presented, let photoRequest { vault.photoPickerDismissed(photoRequest) }
            }
    }

    private var selectionChanges: some View {
        LibraryPaneLayer { importPickers }
            .onChange(of: content.revision) { _, _ in
                selection = content.visibleSelection(selection)
                if pageTab == .library && visible.isEmpty { timeline = LibraryTimeline() }
            }
            .onChange(of: gridOrder) { _, _ in
                if pageTab == .library { timeline = LibraryTimeline() }
            }
            .onChange(of: filter) { _, _ in
                if pageTab == .library { timeline = LibraryTimeline() }
            }
            .onChange(of: selection) { _, value in if value.isEmpty { selecting = false } }
            .onChange(of: selecting) { _, active in if active { searchFocused = false } }
            .onChange(of: search) { _, _ in
                selection = []
                content.cancelPendingSearch()
            }
            .onChange(of: isActive) { _, active in if !active { searchFocused = false } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                today = Calendar.current.startOfDay(for: Date())
            }
            .onChange(of: navigation.albumPath) { _, _ in if showingAlbums { selection = []; selecting = false } }
    }

    private var contentUpdates: some View {
        LibraryPaneLayer { selectionChanges }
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
    }

    var body: some View {
        LibraryPaneLayer { contentUpdates }
            .libraryDeletionAlert($deletion) { selection = []; selecting = false }
            .onReceive(vault.privacyInterruption) { _ in cancelAdd() }
            .onChange(of: vault.unlocked) { _, unlocked in
                if !unlocked {
                    content.update(items: [], query: query, recognizedText: [:])
                    cancelAdd(); protection = nil; selection = []; search = ""; temporaryPreviewSession = nil
                }
            }
            .confirmationDialog("Remove the received copy?", isPresented: $removeReceived, titleVisibility: .visible) {
                Button("Remove Received Copy", role: .destructive) { shared.discard() }
            } message: { Text("The original backup in Files stays where it is. You can choose it again with the Files picker.") }
            .alert("Couldn’t Complete", isPresented: Binding(get: { isActive && !settings && vault.photoImportReview == nil && vault.fileImportReview == nil && vault.message != nil }, set: { if !$0 && isActive { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
    }
    private func isDirectory(_ route: String) -> Bool {
        route == "albums:all" || route == "utilities:all" || route.hasPrefix("folder:")
    }

    @ViewBuilder private func albums(_ route: String?) -> some View {
        if vault.unlocked, vault.generation == session {
            if let memberships = content.albumMemberships(matching: vault.items) {
                AlbumLibraryView(memberships: memberships, engine: vault.engine, smartCounts: content.activeSmartCounts,
                                 route: route, lock: { vault.lock(); close() }) { value in
                    navigation.openAlbum(value)
                    selection = []
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private func albumDestination(_ route: String) -> some View {
        if isDirectory(route) {
            albums(route)
                .toolbar(.visible, for: .navigationBar)
                .toolbar(.visible, for: .tabBar)
        } else {
            LibraryPaneLayer { screen(albumDetail: true) }
                .navigationTitle(selecting ? "\(selection.count.formatted()) Selected" : albumTitle(route))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbar(selecting ? .hidden : .visible, for: .tabBar)
                .toolbarBackground(floatsOverGrid ? .hidden : .automatic, for: .tabBar)
                .toolbar {
                    if route.hasPrefix("album:"), !selecting {
                        ToolbarItem(placement: .topBarTrailing) { albumActions(route) }
                            .albumGlassBackground()
                    } else {
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            if selecting {
                                protectSelection
                                Button("Cancel") { selection = []; selecting = false }
                            } else {
                                Button("Lock", systemImage: "lock.fill") { vault.lock(); close() }
                                Button("Settings", systemImage: "gearshape") { settings = true }
                            }
                        }
                    }
                }
        }
    }

    private func albumTitle(_ route: String) -> String {
        if let smart = LibrarySmartAlbum(route: route) { return smart.title }
        return route.hasPrefix("album:") ? String(route.dropFirst(6)) : route == "All" ? "All Items" : route
    }
    private func screen(albumDetail: Bool) -> some View {
        VStack(spacing: 0) {
            if !albumDetail { LibraryPaneLayer { header } }
            LibraryPaneLayer { notices(albumDetail: albumDetail) }
            LibraryPaneLayer { operationStatus }
            LibraryPaneLayer { libraryContent(albumDetail: albumDetail) }
        }
        .background(Calc84Palette.color(.canvas, theme: theme))
    }

    @ViewBuilder private func notices(albumDetail: Bool) -> some View {
        if pageTab == .library && !selecting && !vault.busy {
            if vault.photoProgress != nil || vault.photoImportIssue != nil {
                PhotoImportBanner(resume: resumePhotos)
                    .id(vault.photoProgress?.id)
            } else if !vault.hasFailedFileImports {
                BackupReminderView { backupCenter = true }
            }
            if vault.hasFailedFileImports {
                let count = vault.failedImportCount
                Button {
                    guard isActive, vault.unlocked, vault.generation == session,
                          vault.hasFailedFileImports else { return }
                    vault.retryImports()
                } label: {
                    Text(count == 1 ? "Retry 1 File" : "Retry \(count) Files")
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
            }
        }
        if shared.entry != nil || shared.working || shared.error != nil { receivedBackup }
        if sharedFiles.hasPending { receivedFiles }
        if !selecting {
            if searching { searchField }
            if albumDetail { filters }
        }
        if albumDetail, !selecting, let smart = LibrarySmartAlbum(route: filter), !visible.isEmpty {
            Text(smart.detail).font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 15).padding(.vertical, 6)
        }
    }

    @ViewBuilder private var operationStatus: some View {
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
    }

    @ViewBuilder private func libraryContent(albumDetail: Bool) -> some View {
        if showingAlbums && !albumDetail {
            albums(nil)
        } else {
            MemoryGrid(sections: sections, engine: vault.engine, columns: textSize.isAccessibilitySize ? 2 : (pageTab == .library || hiddenGrid ? 5 : 3),
                style: .photoLibrary, grouping: "Snaps", selection: selection, selecting: selecting,
                busy: vault.busy, setSelection: { selection = $0; selecting = !$0.isEmpty },
                identity: filter + "|" + search + "|" + gridOrder, open: open, action: itemAction,
                viewerVault: vault, documentSession: pageTab == .library ? session : nil,
                contentRevision: content.revision, beginSelection: { item in selection = [item.id]; selecting = true }, theme: theme,
                indicators: cloud.indicators(for: vault.cloudPreferences),
                albumCover: albumDetail ? albumCover : nil, leadingSectionChanged: observeLeadingSection,
                newestAtBottom: newestAtBottom, floatingDock: floatsOverGrid,
                focus: pageTab == .library ? timeline.focus : nil, compactDock: compactDock,
                requestDock: pageTab == .library && !browsingPeriods && !selecting && isActive ? changeDock : nil)
                .opacity(visible.isEmpty ? 0 : 1)
                .overlay {
                    // Keep the presentation owner alive if unfavoriting the
                    // current photo empties this query while its viewer is open.
                    if visible.isEmpty && (content.isSearching || content.displayedFilter != filter) {
                        ProgressView("Searching…")
                    } else if visible.isEmpty {
                        LibraryPaneLayer { emptyLibrary }
                    }
                }
                .ignoresSafeArea(.container, edges: floatsOverGrid ? .bottom : [])
                .padding(.bottom, pageTab == .library && !selecting && !floatsOverGrid ? 16 : 0)
        }
    }

    private var albumCover: GridAlbumCover? {
        guard filter.hasPrefix("album:"), !visible.isEmpty else { return nil }
        let name = albumTitle(filter)
        return content.albumCover(named: name, preference: vault.albumPreferences[name] ?? .init())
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
                sortMenu
            }
            .frame(minHeight: 44)
            .padding(.leading, 14)
            .background(Calc84Palette.color(.surface, theme: theme), in: Capsule())
            if !searchFocused, verticalSize != .compact, !textSize.isAccessibilitySize,
               filter == content.displayedFilter, search == content.displayedSearch,
               !content.matchedAlbums.isEmpty {
                albumHits
            }
            if searchFilter != "All" || !search.isEmpty {
                HStack {
                    if filter != "All" {
                        Text(filterTitle).font(.headline)
                        Spacer()
                    }
                    snapCount
                    if filter == "All" { Spacer() }
                }
            }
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
    private var albumHits: some View {
        DisclosureGroup("Albums", isExpanded: $albumsExpanded) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(content.matchedAlbums.keys.sorted(), id: \.self) { name in
                        let members = content.matchedAlbums[name] ?? []
                        let preference = vault.albumPreferences[name] ?? .init()
                        Button {
                            guard isActive, vault.unlocked, session == vault.generation,
                                  content.matchedAlbums[name] != nil else { return }
                            navigation.openAlbum("album:" + name)
                        } label: {
                            AlbumCoverTiles(tiles: preference.coverItems(in: members, album: name), engine: vault.engine)
                                .frame(width: 120, height: 120)
                                .overlay(alignment: .bottomLeading) {
                                    Text(name).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1)
                                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)],
                                                                   startPoint: .top, endPoint: .bottom))
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Open album \(name)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(height: 120)
        }
        .font(.headline)
        .padding(.vertical, 8)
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
                : !search.isEmpty && filter != "All" ? "Try the same words without the filter."
                : !search.isEmpty ? (photoIndexingEnabled ? "Try a different name, album, tag or word inside an indexed photo." : "Try a different name, album or tag. Turn on Photo Indexing to search words in photos.")
                : filter == "Recently Deleted" ? "Deleted items stay here until you remove them permanently."
                : hiddenGrid ? "Use Protect to hide previews in your Library."
                : filter == "Favorites" ? "Open a snap and use its options menu to add it to Favs."
                : filter == "Photos" ? "Tap + to import photos, or clear this filter to see everything."
                : filter == "Videos" ? "Tap + to import videos, or clear this filter to see everything."
                : filteringUnfiledSnaps ? "Snaps appear here until you add them to an album."
                : filter.hasPrefix("album:") ? "Select snaps in Library and choose Albums & Tags."
                : LibrarySmartAlbum(route: filter)?.detail ?? "Add photos, videos, files or a backup.")
        } actions: {
            if !search.isEmpty {
                VStack(spacing: 8) {
                    if filter != "All" {
                        Button("Search All Snaps", systemImage: "magnifyingglass", action: resetFilter)
                            .buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)
                            .accessibilityHint("Keeps your search and removes the filter.")
                    } else {
                        Button("Clear Search", systemImage: "xmark.circle", action: clearSearch)
                            .buttonStyle(.bordered).controlSize(.large).buttonBorderShape(.capsule)
                    }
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
        if !search.isEmpty {
            if filteringUnfiledSnaps { return "No Unfiled Matches" }
            return filter == "All" ? "No Matches" : "No Matches in \(filterTitle)"
        }
        if let smart = LibrarySmartAlbum(route: filter) {
            return smart == .anniversary ? "No Memories Today" : smart == .unprotected ? "No Unprotected Items" : "No \(smart.title)"
        }
        switch filter {
        case "Hidden": return "No Hidden Items"
        case "Recently Deleted": return "Nothing Deleted"
        case "Photos": return "No Photos"
        case "Videos": return "No Videos"
        case "Favorites": return "No Favs Yet"
        case LibraryQuery.notInAnAlbum: return "No Unfiled Snaps"
        default: return filter.hasPrefix("album:") ? "This Album Is Empty" : "Your memories go here"
        }
    }
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            if !textSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    headerTitle
                        .frame(width: pageTab == .library && !selecting ? 140 : nil, alignment: .leading)
                    Spacer(minLength: 0)
                    if dockedAdd && !selecting {
                        HStack(spacing: 16) { headerButtons }
                    } else { headerButtons }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                headerTitle
                HStack(spacing: dockedAdd && !selecting ? 16 : 8) {
                    headerButtons
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea(edges: .top))
    }
    @ViewBuilder private var headerButtons: some View {
        Button { vault.lock(); close() } label: { librarySymbol("lock.fill") }
            .accessibilityLabel("Lock & Return to Calculator")
            .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
        if selecting {
            protectSelection
                .modifier(Calc84Glass(tint: glassTint, shape: Capsule()))
            Button { selection = []; selecting = false } label: {
                Text("Cancel").font(.body.weight(.semibold)).padding(.horizontal, 8)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .modifier(Calc84Glass(tint: glassTint, shape: Capsule()))
        } else {
            headerActions
        }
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
                    Text("Protect").font(.body.weight(.semibold)).fixedSize().padding(.horizontal, 8)
                    Image(systemName: "shield")
                }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Protect")
            .accessibilityHint("Hide previews, prevent deletion or block cloud uploads.")
            .accessibilityIdentifier("library.protect")
            .disabled(vault.busy || selection.isEmpty)
        }
    }
    private var addSymbol: some View {
        librarySymbol("plus")
            .foregroundStyle(Calc84Palette.color(vault.busy ? .muted : .text, theme: theme))
    }
    @ViewBuilder private var headerActions: some View {
        switch pageTab {
        case .library:
            if !dockedAdd {
                Button { adding = true } label: { addSymbol }
                    .accessibilityLabel("Add to Library").disabled(vault.busy)
                    .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
            }
            sortMenu
            selectButton
        case .albums:
            Button { settings = true } label: { librarySymbol("gearshape") }
                .accessibilityLabel("Settings").accessibilityIdentifier("collections.settings")
                .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
        case .search:
            Button {
                searchFocused = false
                navigation.finishSearch()
            } label: {
                Text("Done").font(.body.weight(.semibold)).padding(.horizontal, 16)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("search.done")
            .modifier(Calc84Glass(tint: glassTint, shape: Capsule()))
        }
    }
    // The system's grouped toolbar icons measured 41 × 36 pt. Host one
    // stack so each button keeps the same hit area as the Library controls.
    private func albumActions(_ route: String) -> some View {
        Calc84GlassGroup {
            HStack(spacing: 8) {
                Button { vault.lock(); close() } label: { librarySymbol("lock.fill") }
                    .accessibilityLabel("Lock & Return to Calculator")
                    .accessibilityIdentifier("album.lock")
                    .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
                Button { addingToAlbum = true } label: { addSymbol }
                    .accessibilityLabel("Add Snaps")
                    .accessibilityIdentifier("album.addSnaps").disabled(vault.busy)
                    .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
                Button { customizingAlbum = true } label: { librarySymbol("gearshape") }
                    .accessibilityLabel("Customize \(albumTitle(route))")
                    .accessibilityIdentifier("album.customize")
                    .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
        }
        .fixedSize()
    }

    private var selectButton: some View {
        let unavailable = vault.busy || visible.isEmpty
        return Button { selection = []; selecting = true } label: {
            Text("Select").font(.body.weight(.semibold)).fixedSize()
                .foregroundStyle(Calc84Palette.color(unavailable ? .muted : .text, theme: theme))
                .padding(.horizontal, 14).frame(minHeight: 44)
        }
        .accessibilityIdentifier("library.select")
        .disabled(unavailable)
        .modifier(Calc84Glass(tint: glassTint, shape: Capsule()))
    }
    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(selecting ? "\(selection.count.formatted()) \(selection.count == 1 ? "Snap Selected" : "Snaps Selected")" : pageTab.rawValue)
                .font(selecting ? .title3.bold() : .largeTitle.bold())
                .monospacedDigit().fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true).accessibilityAddTraits(.isHeader)
            if !selecting && pageTab == .library {
                snapCount
            }
        }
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
    private var filterTitle: String {
        filter == "Favorites" ? "Favs" : filter
    }
    private var revealButton: some View {
        let active = vault.revealForSession
        return Button {
            if active { vault.endPreviewAccess() }
            else { temporaryPreviewSession = session }
        } label: {
            Label(active ? "End" : "Show", systemImage: active ? "eye.slash" : "eye")
                .labelStyle(.iconOnly)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
        }
        .accessibilityIdentifier(active ? "preview.end" : "preview.temporary")
        .accessibilityLabel(active ? "End Temporary Access" : "Show Temporarily")
        .accessibilityHint(active ? "Restore hidden previews and prompts." : "Choose a duration or the rest of this session.")
        .disabled(!active && (vault.busy || visible.isEmpty))
        .modifier(Calc84Glass(tint: glassTint, shape: Circle()))
    }

    private var filters: some View {
        HStack(spacing: 8) {
            // Native navigation bars shrink a leading Menu to 36 pt. Match
            // Recently Deleted and keep the title clear of Sort and Select.
            snapCount
            Spacer(minLength: 0)
            if hiddenGrid { revealButton }
            sortMenu
            selectButton
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }
    private var standardSort: SnapSortMenu {
        SnapSortMenu(source: $dateSource, newestFirst: Binding(get: { newestFirst }, set: { storedNewestFirst = $0 }),
                     identifier: showingAlbums ? "albums.sortMenu" : searching ? "search.filterMenu" : "library.filterMenu",
                     filterTitle: showingAlbums ? nil : filterTitle,
                     filter: showingAlbums ? nil : Binding(get: { filter }, set: setFilter))
    }

    @ViewBuilder private var sortMenu: some View {
        if let utilityOrder { UtilitySortMenu(order: utilityOrder, sections: sections) }
        else { standardSort }
    }
    @ViewBuilder private var snapCount: some View {
        let count = "\(visible.count.formatted()) \(visible.count == 1 ? "Snap" : "Snaps")"
        let label = Text(count).font(.subheadline.weight(.semibold)).monospacedDigit()
        let month = headerMonth
        if showingAlbums {
            label.frame(minHeight: 44)
        } else {
            Button(action: resetFilter) {
                ViewThatFits(in: .horizontal) {
                    if let month {
                        Text("\(month.formatted(.dateTime.month(.abbreviated).year())) · \(count)")
                            .font(.footnote.weight(.semibold)).monospacedDigit().fixedSize()
                    }
                    HStack(spacing: 4) {
                        if !searching && filter != "All" {
                            Text(filterTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("·")
                        }
                        label
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.82)
                .frame(minWidth: 44, minHeight: 28, alignment: .leading)
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(count)
            .accessibilityValue(month?.formatted(.dateTime.month(.wide).year()) ?? (filter == "All" ? "" : filterTitle))
            .accessibilityHint(filter == "All" ? "Hold for filters and sort order." : "Shows all snaps.")
            .contextMenu {
                standardSort.options
                if pageTab == .library, !visible.isEmpty {
                    Section {
                        Button("Years", systemImage: "calendar") { timeline.show(.years) }
                        Button("Months", systemImage: "calendar.day.timeline.left") { timeline.show(.months) }
                    }
                }
            }
        }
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
    // The system can lower isPresented before delivering the selection. Tie
    // both callbacks to one opening and never preselect the previous picks.
    private var photoSelection: Binding<[PhotosPickerItem]> {
        let request = photoRequest
        return Binding(get: { [] }, set: { picks in
            guard let request, request == photoRequest, session == vault.generation else { return }
            vault.pickedPhotos(picks, for: request)
        })
    }
    private func presentPhotos(retry: UUID? = nil) {
        guard let request = vault.beginPhotoPicker(session: session, retry: retry) else { return }
        photoRequest = request
        photoPicker = true
    }
    private func resumePhotos(id: UUID) {
        guard isActive, vault.unlocked, vault.generation == session, !vault.busy,
              vault.photoProgress?.id == id else { return }
        if let batch = vault.photoPickerForRetry(id) {
            presentPhotos(retry: batch)
        } else {
            vault.continuePhotoImport(id: id)
        }
    }
    private func cancelAdd() {
        photoRequest = nil
        pendingAdd = nil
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
        case .photos:
            guard vault.photoImportIssue == nil else {
                vault.message = "Check the unfinished import in Library before selecting more photos."
                return
            }
            presentPhotos()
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
                    selectionActionLabel("Albums & Tags", symbol: "rectangle.stack.badge.plus")
                }
                .accessibilityLabel("Albums & Tags")
                .accessibilityHint("Add or remove albums and tags for the selected snaps.")
                .accessibilityIdentifier("library.selection.album")
            }
            if !canDelete, !selection.isEmpty {
                Button {
                    deletion = LibraryDeletion(items: selectedItems, generation: vault.generation,
                                               permanently: filter == "Recently Deleted")
                } label: { selectionActionLabel("Review Locked", symbol: "lock.fill") }
                .accessibilityIdentifier("library.selection.reviewLocked")
                .accessibilityHint("Photo Lock prevents deletion. Review the selected items.")
            } else {
                Button(role: .destructive) {
                    deletion = LibraryDeletion(items: selectedItems, generation: vault.generation,
                                               permanently: filter == "Recently Deleted")
                } label: { selectionActionLabel("Delete", symbol: "trash") }
                .accessibilityLabel("Delete")
                .accessibilityHint("Photo Locked items stay in your library.")
                .accessibilityIdentifier("library.selection.delete")
            }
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
