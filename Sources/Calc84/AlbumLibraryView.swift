#if os(iOS)
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import CalcCore

struct AlbumLibraryView: View {
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dynamicTypeSize) private var textSize
    let items: [VaultItem]
    let engine: VaultEngine
    let smartCounts: [LibrarySmartAlbum: Int]
    let open: (String) -> Void
    private struct EditingAlbum: Identifiable { let name: String; var id: String { name } }
    @State private var editing: EditingAlbum?
    @State private var creating = false
    @AppStorage("library.utilitiesExpanded") private var utilitiesExpanded = true

    var body: some View {
        // A saved preference can represent an album before its first photo.
        let grouped = items.reduce(into: [String: [VaultItem]]()) { groups, item in
            for name in item.albumNames { groups[name, default: []].append(item) }
        }
        let names = Set(grouped.keys).union(vault.albumPreferences.keys).sorted {
            let a = vault.albumPreferences[$0]?.pinned == true, b = vault.albumPreferences[$1]?.pinned == true
            return a == b ? $0.localizedStandardCompare($1) == .orderedAscending : a
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button { creating = true } label: {
                    Label("New Album", systemImage: "rectangle.stack.badge.plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Calc84Palette.color(.accent, theme: theme))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 16))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("album.new")
                .disabled(vault.busy || !vault.unlocked)
                if names.isEmpty && !items.isEmpty {
                    Text("Touch and hold a snap in Library, then choose Add to Album to organize it or add tags.")
                        .font(.subheadline).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: textSize.isAccessibilitySize ? 1 : 2), alignment: .leading, spacing: 16) {
                    album("All items", values: items, filter: "All")
                    album("Favorites", values: items.filter { $0.favorite == true }, filter: "Favorites")
                    ForEach(names, id: \.self) { name in
                        VStack(alignment: .leading, spacing: 8) {
                            album(name, values: grouped[name] ?? [], filter: "album:" + name)
                                .contextMenu { Button("Customize Album", systemImage: "slider.horizontal.3") { editing = .init(name: name) } }
                            Button { editing = .init(name: name) } label: {
                                HStack {
                                    Label("Customize", systemImage: "slider.horizontal.3")
                                    Spacer(minLength: 4)
                                    if vault.albumPreferences[name]?.pinned == true { Image(systemName: "pin.fill") }
                                }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Calc84Palette.color(.accent, theme: theme))
                                .frame(minHeight: 44)
                                .contentShape([.interaction, .accessibility], Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Customize \(name)")
                            .accessibilityValue(vault.albumPreferences[name]?.pinned == true ? "Pinned" : "")
                        }
                    }
                }
                utility("Recently Deleted", symbol: "trash", route: "Recently Deleted",
                        count: vault.items.filter { $0.visible && $0.deletedAt != nil }.count)
                    .padding(.horizontal, 14)
                    .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 18))
                utilities
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .sheet(isPresented: $creating) {
            NavigationStack { NewAlbumView() }.presentationDetents([.medium, .large])
        }
        .sheet(item: $editing) { album in NavigationStack {
            AlbumCustomizationView(name: album.name, preference: vault.albumPreferences[album.name] ?? .init())
        } }
    }

    private var utilities: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { utilitiesExpanded.toggle() } label: {
                HStack {
                    Text("Utilities").font(.headline)
                    Spacer()
                    Image(systemName: utilitiesExpanded ? "chevron.up" : "chevron.down")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("album.utilities")
            .accessibilityLabel("Utilities")
            .accessibilityValue(utilitiesExpanded ? "Expanded" : "Collapsed")
            .accessibilityAddTraits(.isHeader)
            if utilitiesExpanded {
                VStack(spacing: 0) {
                    ForEach(LibrarySmartAlbum.allCases) { group in
                        if group != .anniversary { Divider().padding(.leading, 37) }
                        utility(group.title, symbol: group.symbol, route: group.route, count: smartCounts[group] ?? 0)
                            .accessibilityHint(group.detail)
                            .accessibilityIdentifier("album.smart." + group.rawValue)
                    }
                }.padding(.horizontal, 14)
                    .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private func utility(_ title: String, symbol: String, route: String, count: Int) -> some View {
        Button { open(route) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 25).foregroundStyle(Calc84Palette.color(.accent, theme: theme))
                Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(count.formatted()).monospacedDigit().foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme)).accessibilityHidden(true)
            }.padding(.vertical, 6).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func album(_ name: String, values: [VaultItem], filter: String) -> some View {
        Button { open(filter) } label: {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { _ in
                    if filter.hasPrefix("album:"), let id = vault.albumPreferences[name]?.coverID, let item = values.first(where: { $0.id == id }) {
                        LibraryThumbnail(item: item, engine: engine)
                    } else if values.isEmpty {
                        Calc84Palette.color(.surface, theme: theme).overlay {
                            Image(systemName: filter == "Favorites" ? "heart" : "photo.on.rectangle")
                                .font(.title).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                        }
                    } else {
                        // Let a lone image fill its column in one-, two- and
                        // three-item albums. Keep the original four-tile order.
                        HStack(spacing: 2) {
                            ForEach(0..<min(2, values.count), id: \.self) { column in
                                VStack(spacing: 2) {
                                    LibraryThumbnail(item: values[column], engine: engine)
                                    if values.indices.contains(column + 2) {
                                        LibraryThumbnail(item: values[column + 2], engine: engine)
                                    }
                                }
                            }
                        }
                    }
                }.aspectRatio(1.18, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 13))
                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Calc84Palette.color(.text, theme: theme))
                    .lineLimit(textSize.isAccessibilitySize ? nil : 2)
                Text("\(values.count.formatted()) \(values.count == 1 ? "item" : "items")").font(.caption).foregroundStyle(Calc84Palette.color(.muted, theme: theme))
            }
            // A scaled-to-fill image can draw wider than its half of the
            // mosaic. Bind both hit testing and focus to the grid cell.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape([.interaction, .accessibility], Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(name), \(values.count.formatted()) \(values.count == 1 ? "item" : "items")")
    }
}

private struct NewAlbumView: View {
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
                        if await vault.setAlbumPreference(.init(), name: name, createOnly: true) { dismiss() }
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
    }
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    let item: VaultItem
    let engine: VaultEngine
    @State private var image: UIImage?
    @State private var loaded: ThumbnailRequest?
    @State private var request = UUID()
    private var concealed: Bool {
        item.isPreviewHidden || !vault.unlocked ||
            (engine === vault.engine && !vault.permitsOverview(item.id, generation: vault.generation))
    }
    var body: some View {
        let key = ThumbnailRequest(id: item.id, hidden: concealed, engine: ObjectIdentifier(engine), generation: vault.generation)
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
            guard !Task.isCancelled, request == ticket, vault.generation == generation, !concealed else { return }
            loaded = key; image = decoded
        }.onDisappear { request = UUID(); loaded = nil; image = nil }.accessibilityHidden(true)
    }
}
#endif
