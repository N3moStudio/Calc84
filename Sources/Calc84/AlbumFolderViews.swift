#if os(iOS)
import SwiftUI
import CalcCore

struct AlbumFolderNameView: View {
    let folder: AlbumFolder?
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: String

    let saved: () -> Void
    init(folder: AlbumFolder?, saved: @escaping () -> Void = {}) {
        self.folder = folder
        self.saved = saved
        _draft = State(initialValue: folder?.name ?? "")
    }

    var body: some View {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = vault.albumDirectory.folders.contains {
            $0.id != folder?.id && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
        ThemedForm {
            Section {
                TextField("Folder name", text: $draft)
                    .autocorrectionDisabled().accessibilityIdentifier("album.folderName")
            } footer: {
                if duplicate { Text("This folder already exists.") }
                else if name.count > 100 { Text("Use up to 100 characters.") }
            }
        }
        .navigationTitle(folder == nil ? "New Folder" : "Rename Folder")
        .modifier(FolderSheet())
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(folder == nil ? "Create" : "Save") {
                    let change: AlbumFolderChange = folder.map { .rename($0.id, name) } ?? .create(name)
                    let session = vault.generation
                    Task {
                        if session == vault.generation, await vault.changeFolder(change) { saved(); dismiss() }
                    }
                }
                .disabled(!(1...100).contains(name.count) || duplicate || name == folder?.name || vault.busy)
            }
        }
    }
}

struct FolderAlbumsView: View {
    let folder: AlbumFolder
    let names: [String]
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []

    var body: some View {
        let directory = vault.albumDirectory
        let available = names.filter { directory.folderID(for: $0) != folder.id }
        ThemedList {
            if available.isEmpty {
                ContentUnavailableView("No Albums to Add", systemImage: "rectangle.stack",
                    description: Text("Create a new album on the Albums screen."))
            } else {
                Section {
                    ForEach(available, id: \.self) { name in
                        let origin = directory.folders.first { $0.id == directory.folderID(for: name) }
                        Button {
                            if !selected.insert(name).inserted { selected.remove(name) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected.contains(name) ? "checkmark.circle.fill" : "circle")
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(name).foregroundStyle(Calc84Palette.color(.text))
                                    if let origin {
                                        Text("From \(origin.name)").font(.footnote)
                                            .foregroundStyle(Calc84Palette.color(.muted))
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(selected.contains(name) ? .isSelected : [])
                    }
                } footer: {
                    Text("Selected albums move to \(folder.name). Their snaps stay in the same albums.")
                }
            }
        }
        .navigationTitle("Add Albums")
        .modifier(FolderSheet())
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    let change = AlbumFolderChange.move(selected, to: folder.id)
                    let session = vault.generation
                    Task {
                        if session == vault.generation, await vault.changeFolder(change) { dismiss() }
                    }
                }
                .disabled(selected.isEmpty || vault.busy)
            }
        }
    }
}

struct MoveAlbumView: View {
    let album: String
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ThemedList {
            destination("No Folder", id: nil)
            ForEach(vault.albumDirectory.folders(sortedBy: .name)) { folder in
                destination(folder.name, id: folder.id)
            }
        }
        .navigationTitle("Move to Folder")
        .modifier(FolderSheet())
    }

    private func destination(_ title: String, id: UUID?) -> some View {
        let current = vault.albumDirectory.folderID(for: album) == id
        return Button {
            guard !current else { dismiss(); return }
            let session = vault.generation
            Task {
                if session == vault.generation, await vault.changeFolder(.move([album], to: id)) { dismiss() }
            }
        } label: {
            HStack {
                Label(title, systemImage: id == nil ? "rectangle.stack" : "folder")
                    .foregroundStyle(Calc84Palette.color(.text))
                Spacer()
                if current { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.frame(minHeight: 44)
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(current ? .isSelected : [])
        .disabled(vault.busy)
    }
}

private struct FolderSheet: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: VaultModel
    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(vault.busy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(vault.busy)
                }
            }
            .alert("Couldn’t Update Folder", isPresented: Binding(
                get: { vault.message != nil }, set: { if !$0 { vault.message = nil } }
            )) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
    }
}
#endif
