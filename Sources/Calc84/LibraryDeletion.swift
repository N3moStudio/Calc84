#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

/// Freeze both the affected IDs and the kind of operation before presenting
/// the alert. A filter change can never turn a move into a permanent deletion.
struct LibraryDeletion {
    let generation: UUID
    let eligible: [VaultItem]
    let protectedCount: Int
    let permanently: Bool

    init(items: [VaultItem], generation: UUID, permanently: Bool) {
        self.generation = generation
        self.permanently = permanently
        eligible = items.filter { !$0.isDeletionProtected }
        protectedCount = items.count - eligible.count
    }

    func matches(_ current: [VaultItem], session: UUID) -> Bool {
        guard session == generation, !eligible.isEmpty else { return false }
        let ids = Set(eligible.map(\.id))
        guard ids.count == eligible.count else { return false }
        let found = current.filter { ids.contains($0.id) }
        return found.count == eligible.count && found.allSatisfy {
            $0.visible && !$0.isDeletionProtected && ($0.deletedAt != nil) == permanently
        } && Set(found.map(\.id)) == ids
    }

    private var subject: String {
        guard let first = eligible.first, eligible.count == 1 else { return "\(eligible.count.formatted()) Items" }
        let type = UTType(first.contentType)
        if type?.conforms(to: .movie) == true { return "Video" }
        if !first.isPreviewHidden, first.companionID != nil { return "Live Photo" }
        return type?.conforms(to: .image) == true ? "Photo" : "File"
    }
    var title: String {
        if eligible.isEmpty { return "Protected from Deletion" }
        return permanently ? "Permanently Delete \(subject)?" : "Delete \(subject)?"
    }
    var detail: String {
        if eligible.isEmpty {
            return "Turn off Photo Lock in Details or Settings first."
        }
        let excluded = protectedCount == 0 ? "" : (protectedCount == 1
            ? "\n\n1 protected item will stay." : "\n\n\(protectedCount.formatted()) protected items will stay.")
        if permanently {
            return "This can’t be undone. Copies in previous backups and Photos will stay." + excluded
        }
        return (eligible.count == 1
            ? "This \(subject.lowercased()) will move to Recently Deleted. You can restore it there at any time."
            : "These items will move to Recently Deleted. You can restore them there at any time.") + excluded
    }
}

private struct LibraryDeletionAlert: ViewModifier {
    @EnvironmentObject private var vault: VaultModel
    @Binding var pending: LibraryDeletion?
    let completed: () -> Void

    func body(content: Content) -> some View {
        content.photoSafetyAlert(pending?.title ?? "", isPresented: Binding(
            get: { pending != nil && vault.unlocked },
            set: { if !$0 { pending = nil } }
        ), presenting: pending, action: { request in
            request.eligible.isEmpty ? nil : (request.permanently ? "Delete" : "Move")
        }, message: { $0.detail }) { request in
            Task { @MainActor in
                guard vault.unlocked, !vault.busy,
                      request.matches(vault.items, session: vault.generation) else { return }
                if await vault.updateMany(request.eligible, deleted: true, permanently: request.permanently) {
                    completed()
                }
            }
        }
        .onChange(of: vault.generation) { _, _ in pending = nil }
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
