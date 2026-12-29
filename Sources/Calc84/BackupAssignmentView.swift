#if os(iOS)
import SwiftUI

struct BackupAssignmentView: View {
    @ObservedObject var session: BackupOpening
    let row: Int?
    let close: () -> Void
    @State private var selection: Set<UUID>
    @State private var choosingPassword = false

    init(session: BackupOpening, row: Int?, initial: Set<UUID>, close: @escaping () -> Void) {
        self.session = session
        self.row = row
        self.close = close
        _selection = State(initialValue: initial)
    }

    var body: some View {
        ThemedForm {
            if row != nil {
                Section {
                    choice("Automatic", selected: selection.isEmpty) { selection = [] }
                } header: {
                    Text("Try this password on").textCase(nil)
                }
            }
            Section {
                ForEach(Array(session.files.enumerated()), id: \.element.id) { index, file in
                    choice(file.name, detail: file.quantity, selected: selection.contains(file.id)) {
                        if !selection.insert(file.id).inserted { selection.remove(file.id) }
                    }
                    .accessibilityIdentifier("backup.priorityChoice.\(index + 1)")
                }
            } footer: {
                if let row, !selection.isEmpty {
                    let names = session.files.filter { selection.contains($0.id) }.map(\.name).formatted(.list(type: .and))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Try password \(row + 1) on \(names) first.")
                        Text("If it doesn’t work, use the other passwords you entered.")
                    }.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle(row.map { "Password \($0 + 1)" } ?? "Backups")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) } }
        .safeAreaInset(edge: .bottom) {
            Button(row == nil ? "Assign Password" : "Done") {
                if let row, session.passwords.indices.contains(row) {
                    session.setPriority(selection, for: session.passwords[row].id)
                    close()
                } else { choosingPassword = true }
            }
            .disabled(row == nil && selection.isEmpty)
            .buttonStyle(ImportButtonStyle()).padding(.horizontal, 20).padding(.vertical, 8)
            .background(Calc84Palette.color(.canvas))
            .confirmationDialog("Assign Password", isPresented: $choosingPassword, titleVisibility: .visible) {
                ForEach(Array(session.passwords.enumerated()), id: \.element.id) { index, password in
                    Button("Password \(index + 1)") {
                        session.assign(selection, to: password.id)
                        close()
                    }
                }
                Button("Automatic") { session.assign(selection, to: nil); close() }
            }
        }
    }

    private func choice(_ name: String, detail: String? = nil, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(Calc84Palette.color(selected ? .text : .muted))
                Text(name).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Calc84Palette.color(.muted)) }
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(detail ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
#endif
