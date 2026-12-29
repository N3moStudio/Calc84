#if os(iOS)
import SwiftUI
import CalcCore

/// Shared by Welcome, From a Backup, and Import from Files. Only selections
/// with several logical archives need this sheet. A set has one password.
struct OpenBackupsView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var session: BackupOpening
    @State private var assigning: Assignment?
    @FocusState private var focus: Int?
    let onReady: ([BackupOpening.Ready]) -> Void

    init(files: [BackupSelection], destination: BackupOpening.Destination,
         onReady: @escaping ([BackupOpening.Ready]) -> Void) {
        _session = StateObject(wrappedValue: BackupOpening(files, destination: destination))
        self.onReady = onReady
    }

    private struct Assignment {
        let row: Int?
        var selection: Set<UUID>
    }

    private var muted: Color { Calc84Palette.color(.muted) }
    private var openTitle: String {
        if session.complete { return session.destination == .setup ? "Add Backups to Setup" : "Review Import" }
        if session.attempted { return "Try Again" }
        return "Open \(session.files.count) Backups"
    }

    var body: some View {
        NavigationStack {
            Group {
                if let assigning {
                    BackupAssignmentView(session: session, row: assigning.row, initial: assigning.selection) {
                        self.assigning = nil
                    }
                } else {
                    ThemedForm {
                        if session.attempted { results } else { selectedFiles; credentials }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom) { primary }
                    .navigationTitle("Open Backups")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", action: close)
                        }
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .onReceive(vault.privacyInterruption) { _ in
            focus = nil; assigning = nil; session.close()
        }
        .onChange(of: vault.generation) { _, _ in close() }
        .onChange(of: phase) { _, value in
            if value != .active { close() }
        }
        .onDisappear { session.close() }
    }

    private func close() {
        focus = nil
        session.close()
        dismiss()
    }

    private func display(_ files: [BackupOpening.File]) -> String {
        files.map(\.name).formatted(.list(type: .and))
    }

    private var selectedFiles: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("\(session.files.count) backups", systemImage: "doc.on.doc")
                        .font(.headline)
                    Spacer()
                    Button("Edit") { focus = nil; assigning = .init(row: nil, selection: []) }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("backup.editAssignments")
                }
                Text(display(session.files)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                ForEach(session.files.filter { $0.parts > 1 }) { file in
                    Text("\(file.name) includes all \(file.parts) parts.").font(.footnote).foregroundStyle(muted)
                }
            }
        }
    }

    private var credentials: some View {
        Section {
            ForEach(Array(session.passwords.enumerated()), id: \.element.id) { index, entry in
                let prior = session.files.filter { entry.first.contains($0.id) }
                let priority = prior.isEmpty ? "Automatic" : display(prior)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    HStack(spacing: 12) {
                        Text("\(index + 1)").monospacedDigit().accessibilityHidden(true)
                        SecureField("Password or recovery key", text: binding(for: entry.id),
                                    prompt: Text("Password"))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityLabel("Password or recovery key \(index + 1)")
                            .accessibilityIdentifier("backup.password.\(index + 1)")
                            .focused($focus, equals: index)
                            .submitLabel(.done).onSubmit { focus = nil }
                    }.frame(minHeight: 36)
                    Button {
                        focus = nil
                        assigning = .init(row: index, selection: entry.first)
                    } label: {
                        HStack(spacing: 6) {
                            Text(prior.count > 1 ? "\(prior.count) backups" : priority).lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .font(.subheadline).foregroundStyle(muted)
                        .frame(minHeight: 40)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("backup.priority.\(index + 1)")
                    .accessibilityLabel("Try password \(index + 1) on")
                    .accessibilityValue(priority)
                }
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Button("Add Password", systemImage: "plus") { session.add() }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("backup.addPassword")
                    .disabled(!session.canAdd)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                PasteButton(payloadType: String.self) { values in
                    focus = nil
                    session.paste(values)
                }
                .labelStyle(PasteListTitle())
                .buttonStyle(.borderless)
                .accessibilityLabel("Paste List")
                .accessibilityIdentifier("backup.pasteList")
                .accessibilityHint("Paste one password or recovery key per line.")
            }.font(.subheadline).frame(minHeight: 40)
        } header: {
            Text("Passwords or recovery keys").textCase(nil)
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Automatic checks the passwords you enter on this iPhone.")
                if let notice = session.notice { Text(notice) }
            }
        }
    }

    /// Look up the stable row ID again for a late keyboard callback. Its row
    /// may have been removed by Open, Close, or a privacy interruption.
    private func binding(for id: UUID) -> Binding<String> {
        Binding(get: { session.passwords.first { $0.id == id }?.text ?? "" }, set: { text in
            if let index = session.passwords.firstIndex(where: { $0.id == id }) {
                session.passwords[index].text = text
            }
        })
    }

    @ViewBuilder private var results: some View {
        Section {
            ForEach(session.files) { file in
                let ready = session.ready[file.id] != nil
                let issue = session.errors[file.id]
                let status = ready ? "Ready" : issue != nil ? "Couldn’t open" : session.working ? "Waiting" : "Try another password"
                LabeledContent {
                    if session.checking == file.id { ProgressView().accessibilityLabel("Opening") }
                    else { Text(status).font(.subheadline).foregroundStyle(muted) }
                } label: {
                    Label(file.name, systemImage: ready ? "checkmark.circle.fill" : "circle")
                }
            }
        } header: {
            Text("\(session.ready.count) of \(session.files.count) ready")
                .textCase(nil).font(.title2.bold()).foregroundStyle(Calc84Palette.color(.text))
        } footer: {
            if !session.working {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(session.files.filter { $0.parts > 1 }) { file in
                        Text("All \(file.parts) \(file.name) parts are here.")
                    }
                    if session.complete {
                        Text(session.destination == .setup
                             ? "You’ll confirm the backups and set your calculator code next."
                             : "You’ll review duplicates and albums next.")
                    } else {
                        let failed = session.files.filter { session.ready[$0.id] == nil && session.errors[$0.id] == nil }
                        if !failed.isEmpty {
                            Text("\(display(failed)) didn’t open. Check the password or recovery key.")
                        }
                        ForEach(session.files) { file in
                            if let issue = session.errors[file.id] {
                                Text("\(file.name) · \(issue)")
                            }
                        }
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }
        }
        if let retryID = session.retryID {
            Section {
                SecureField("Enter another password", text: Binding(
                    get: { session.retryID == retryID ? session.retryPassword : "" },
                    set: { session.updateRetry($0, id: retryID) }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("backup.retryPassword")
                    .focused($focus, equals: -1)
                    .submitLabel(.done).onSubmit { focus = nil }
            }
        }
    }

    @ViewBuilder private var primary: some View {
        if !session.working {
            Button(openTitle) {
                focus = nil
                if session.complete {
                    let opened = session.finish()
                    guard !opened.isEmpty else { return }
                    onReady(opened)
                    dismiss()
                } else { session.open() }
            }
            .accessibilityIdentifier(session.complete ? "backup.reviewAll" : session.attempted ? "backup.retry" : "backup.openAll")
            .buttonStyle(ImportButtonStyle())
            .disabled(vault.busy || phase != .active || (!session.canOpen && !session.complete))
            .padding(.horizontal, 20).padding(.vertical, 8)
            .background(Calc84Palette.color(.canvas))
        }
    }
}

private struct PasteListTitle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { Text("Paste List") }
}
#endif
