#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

/// Freeze both the affected IDs and the kind of operation before presenting
/// the alert. A filter change can never turn a move into a permanent deletion.
struct LibraryDeletion: Identifiable {
    let id = UUID()
    let generation: UUID
    let eligible: [VaultItem]
    let locked: [VaultItem]
    var protectedCount: Int { locked.count }
    var total: Int { eligible.count + locked.count }
    let permanently: Bool

    init(items: [VaultItem], generation: UUID, permanently: Bool) {
        self.generation = generation
        self.permanently = permanently
        eligible = items.filter { !$0.isDeletionProtected }
        locked = items.filter(\.isDeletionProtected)
    }

    func matches(_ current: [VaultItem], session: UUID) -> Bool {
        guard session == generation, !eligible.isEmpty else { return false }
        guard stillLocked(in: current, session: session) else { return false }
        let ids = Set(eligible.map(\.id))
        guard ids.count == eligible.count else { return false }
        let found = current.filter { ids.contains($0.id) }
        return found.count == eligible.count && found.allSatisfy {
            $0.visible && !$0.isDeletionProtected && ($0.deletedAt != nil) == permanently
        } && Set(found.map(\.id)) == ids
    }

    func stillLocked(in current: [VaultItem], session: UUID) -> Bool {
        guard session == generation else { return false }
        guard !locked.isEmpty else { return true }
        let ids = Set(locked.map(\.id))
        let found = current.filter { ids.contains($0.id) && $0.visible && $0.isDeletionProtected }
        // Invalidate the review if a lock, name, or a privacy flag changed.
        guard ids.count == locked.count, found.count == ids.count, Set(found.map(\.id)) == ids else { return false }
        let byID = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        return locked.allSatisfy { byID[$0.id] == $0 }
    }

    private var subject: String {
        guard let first = eligible.first, eligible.count == 1 else { return "\(eligible.count.formatted()) Items" }
        let type = UTType(first.contentType)
        if type?.conforms(to: .movie) == true { return "Video" }
        if !first.isPreviewHidden, first.companionID != nil { return "Live Photo" }
        return type?.conforms(to: .image) == true ? "Photo" : "File"
    }
    var title: String {
        if eligible.isEmpty { return "Photo Lock Is On" }
        if protectedCount > 0 {
            let count = "\(eligible.count.formatted()) of \(total.formatted())"
            return permanently ? "Permanently Delete \(count)?" : "Delete \(count)?"
        }
        return permanently ? "Permanently Delete \(subject)?" : "Delete \(subject)?"
    }
    var reviewAction: String {
        "Review \(protectedCount.formatted()) Locked"
    }
    var confirmAction: String? {
        guard !eligible.isEmpty else { return nil }
        if permanently { return "Permanently Delete \(eligible.count.formatted())" }
        return "Move \(eligible.count.formatted()) to Recently Deleted"
    }
    var detail: String {
        if eligible.isEmpty {
            return "All selected items have Photo Lock. Nothing can be deleted."
        }
        if protectedCount > 0 {
            let kept = protectedCount == 1 ? "1 item has Photo Lock and will stay." :
                "\(protectedCount.formatted()) items have Photo Lock and will stay."
            let moving = eligible.count == 1 ? "1 item will move" : "\(eligible.count.formatted()) items will move"
            let action = permanently ? "Deleting the others can’t be undone. Copies in Photos and past backups will stay." :
                "\(moving) to Recently Deleted. You can restore them there."
            return kept + " " + action
        }
        if permanently {
            return "This can’t be undone. Copies in previous backups and Photos will stay."
        }
        return (eligible.count == 1
            ? "This \(subject.lowercased()) will move to Recently Deleted. You can restore it there at any time."
            : "These items will move to Recently Deleted. You can restore them there at any time.")
    }
}

private struct LibraryDeletionAlert: ViewModifier {
    @EnvironmentObject private var vault: VaultModel
    @Binding var pending: LibraryDeletion?
    let completed: () -> Void

    func body(content: Content) -> some View {
        content.photoSafetyAlert(pending?.title ?? "", isPresented: Binding(
            get: { pending?.locked.isEmpty == true && vault.unlocked },
            set: { if !$0 { pending = nil } }
        ), presenting: pending, action: { request in
            request.eligible.isEmpty ? nil : (request.permanently ? "Delete" : "Move")
        }, message: { $0.detail }, perform: delete)
        .sheet(item: Binding(get: {
            guard let request = pending, !request.locked.isEmpty, vault.unlocked else { return nil as LibraryDeletion? }
            return request
        }, set: { pending = $0 })) { request in
            LockedSelectionReview(request: request, cancel: { pending = nil }) {
                guard pending?.id == request.id else { return }
                pending = nil
                delete(request)
            }
        }
        .onChange(of: vault.generation) { _, _ in pending = nil }
    }

    private func delete(_ request: LibraryDeletion) {
        Task { @MainActor in
            guard vault.unlocked, !vault.busy,
                  request.matches(vault.items, session: vault.generation) else { return }
            if await vault.updateMany(request.eligible, deleted: true, permanently: request.permanently) {
                completed()
            }
        }
    }
}

/// Keep review read-only. Hidden media stay opaque even if the user previously
/// approved viewing them, and no action here changes any protection setting.
private struct LockedSelectionReview: View {
    let request: LibraryDeletion
    let cancel: () -> Void
    let confirm: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.calc84Theme) private var theme
    @State private var detent = PresentationDetent.medium

    private var valid: Bool {
        guard vault.unlocked else { return false }
        if request.eligible.isEmpty { return request.stillLocked(in: vault.items, session: vault.generation) }
        return request.matches(vault.items, session: vault.generation)
    }

    var body: some View {
        NavigationStack {
            Group {
                if !valid {
                    ContentUnavailableView("Selection Changed", systemImage: "lock", description:
                        Text("Nothing was deleted. Select your items again."))
                } else if request.eligible.isEmpty {
                    lockedList
                } else {
                    summary
                }
            }
            .navigationTitle(request.eligible.isEmpty ? "Photo Locked" : "Review Selection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if request.eligible.isEmpty || !valid {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: cancel)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .onAppear { if textSize.isAccessibilitySize || request.eligible.isEmpty { detent = .large } }
        .onChange(of: valid) { _, allowed in if !allowed { cancel() } }
    }

    private var summary: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(request.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(request.detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                NavigationLink {
                    lockedList.navigationTitle("Photo Locked")
                        .navigationBarTitleDisplayMode(.inline)
                        .onAppear { detent = .large }
                } label: {
                    HStack(spacing: 12) {
                        Label(request.reviewAction, systemImage: "lock.fill")
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                    }
                    .padding()
                    .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 18))
                }
                .buttonStyle(.plain).accessibilityIdentifier("library.delete.reviewLocked")
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .safeAreaInset(edge: .bottom) {
            if let action = request.confirmAction {
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) :
                    AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Button(action: confirm) {
                        Text("\(request.permanently ? "Delete" : "Move") \(request.eligible.count.formatted())")
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color.primary.opacity(0.09), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .foregroundStyle(.primary)
                    .accessibilityLabel(action)
                    .accessibilityIdentifier("library.delete.eligible")
                    .disabled(vault.busy || !valid)
                    Button(action: cancel) {
                        Text("Cancel").fontWeight(.semibold)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(.blue, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .foregroundStyle(.white)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("library.delete.cancel")
                }
                .buttonStyle(.plain)
                .font(.body)
                .padding(.horizontal, 20).padding(.bottom, 12)
            }
        }
    }

    private var lockedList: some View {
        List {
            Section {
                ForEach(request.locked) { item in
                    HStack(spacing: 12) {
                        Group {
                            if item.isPreviewHidden { HiddenCover() }
                            else { LibraryThumbnail(item: item, engine: vault.engine) }
                        }
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                        Text(item.isPreviewHidden ? (item.isVideoPreview ? "Hidden video" : "Hidden photo") : item.name)
                            .lineLimit(2).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "lock.fill").foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("library.delete.lockedItem")
                }
            } header: { Text("These items will stay") } footer: {
                Text("Photo Lock prevents deletion. You can turn it off separately in Details or Settings.")
            }
        }
    }
}

extension View {
    /// Isolate the system alert from the theme. An inherited SwiftUI tint colors
    /// both action titles, even the text on the system's filled default button.
    func photoSafetyAlert<Value>(_ title: String, isPresented: Binding<Bool>, presenting value: Value?,
                                 action: @escaping (Value) -> String?, message: @escaping (Value) -> String,
                                 perform: @escaping (Value) -> Void) -> some View {
        background {
            Color.clear.frame(width: 0, height: 0)
                .alert(title, isPresented: isPresented, presenting: value) { request in
                    if let label = action(request) {
                        Button(label) { perform(request) }
                        // A cancel-role action would be reordered to the leading edge.
                        Button("Cancel") {}.keyboardShortcut(.defaultAction)
                    } else {
                        Button("OK", role: .cancel) {}
                    }
                } message: { request in Text(message(request)) }
                .foregroundStyle(.primary)
                .tint(nil as Color?)
        }
    }

    func libraryDeletionAlert(_ pending: Binding<LibraryDeletion?>, completed: @escaping () -> Void) -> some View {
        modifier(LibraryDeletionAlert(pending: pending, completed: completed))
    }
}
#endif
