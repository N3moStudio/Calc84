#if os(iOS)
import SwiftUI
import CalcCore
import PhotosUI
#if canImport(_PhotosUI_SwiftUI)
import _PhotosUI_SwiftUI
#endif
import UniformTypeIdentifiers
import ImageIO

struct PrivateSpaceView: View {
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    let close: () -> Void
    var body: some View {
        Group {
            if vault.unlocked { LibraryView(close: close) }
            else { NavigationStack { AccessView(close: close) } }
        }.tint(Calc84Palette.color(.accent, theme: theme))
            // The library is a separate full-screen presentation. Updating only
            // the calculator's window preference can leave its status bar stale.
            .preferredColorScheme(theme.preferredScheme)
            .onChange(of: vault.unlocked) { old, new in if old && !new { close() } }
    }
}

private struct AccessView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.scenePhase) private var phase
    let close: () -> Void
    @State private var setup = SetupSession()
    @State private var password = ""
    @State private var sourceKey = BackupFileKey()
    @State private var code = ""
    @State private var confirmation = ""
    @FocusState private var focusedField: SetupInputField?
    @State private var restoring = false
    @State private var backups: [SetupEntry] = []
    @State private var openingGroup = false
    @StateObject private var backupInput = BackupInputModel()
    private var creating: Bool { !vault.exists }
    private var canContinue: Bool {
        !vault.busy && !backupInput.working && !backupInput.isChoosing && VaultCode.valid(code) && code == confirmation
        && (creating ? setup.canCreate : !password.isEmpty)
        && (!creating || !restoring || (!backups.isEmpty && backupInput.backup == nil && !backupInput.hasMissingParts && !openingGroup))
    }
    private var remainingRequirement: String? {
        if vault.busy { return nil }
        if backupInput.working { return "Wait for the selected backup to finish preparing." }
        if creating, let issue = setup.recoveryConfirmationIssue { return issue }
        if !creating && password.isEmpty { return "Enter your current recovery key or original password." }
        if let issue = SetupSession.calculatorCodeIssue(code, confirmation: confirmation) { return issue }
        if creating && restoring {
            if backupInput.hasMissingParts { return "Add the missing parts or start over." }
            if backupInput.selections.count + backups.count > 32 { return BackupPartError.tooManyBackups.localizedDescription }
            if backupInput.selections.count > 1 { return "Open the selected backups before continuing." }
            if backupInput.backup != nil { return "Tap Add Backup to Setup or Clear Selection." }
            if backups.isEmpty { return "Add an existing backup, or turn off Start from Existing Backups to create an empty library." }
        }
        return nil
    }
    private func clearSecrets() {
        focusedField = nil
        openingGroup = false
        backupInput.invalidate()
        sourceKey = BackupFileKey()
        setup.clear(); password = ""; code = ""; confirmation = ""; backups = []
    }
    private func clearSelectedBackup() {
        focusedField = nil
        sourceKey = BackupFileKey()
        backupInput.clearSelection()
    }
    // An old keyboard callback must never edit the next file's password.
    private func sourcePassword(for id: UUID) -> Binding<String> {
        Binding(get: {
            guard backupInput.backup?.id == id else { return "" }
            return sourceKey.key(for: backupInput.backup) ?? ""
        }, set: { value in
            guard phase == .active, backupInput.readySingleID == id else { return }
            sourceKey.text = value
        })
    }
    private func addBackupToSetup(_ id: UUID) {
        guard phase == .active, creating, restoring, !vault.busy, backups.count < 32 else { return }
        let ticket = vault.generation
        let started = backupInput.openForSetup(sourceKey, matching: id) { opened in
            guard phase == .active, ticket == vault.generation, creating, restoring,
                  !vault.busy, backups.count < 32 else { return false }
            backups.append(.ready(opened))
            return true
        }
        if started {
            focusedField = nil
            sourceKey = BackupFileKey(id)
        }
    }
    var body: some View {
        ThemedForm {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "lock.square.stack").font(.system(size: 40, weight: .medium))
                        .foregroundStyle(CalcTheme.accent).accessibilityHidden(true)
                    Text(creating ? "A space of your own." : "Recover access.").font(.largeTitle.bold())
                    Text(creating ? "Your calculator code opens this library. To restore it on another phone, you need a backup and its key or password."
                         : "Enter your recovery key or original password to set a new calculator code and keep your photos.")
                        .foregroundStyle(Calc84Palette.color(.muted))
                }.padding(.vertical, 12)
            }
            if !vault.exists {
                Section {
                    Toggle("Start from Existing Backups", isOn: $restoring)
                        .monochromeSwitch()
                        .disabled(vault.busy || backupInput.working || backupInput.isChoosing)
                    NavigationLink {
                        CloudBackupView(restoring: true, setup: $setup)
                    } label: { Label("Restore from Cloud", systemImage: "icloud.and.arrow.down") }
                        .disabled(vault.busy || !backups.isEmpty || backupInput.backup != nil || backupInput.hasMissingParts || backupInput.working)
                    if !backups.isEmpty {
                        Text("Remove the queued backups to switch to cloud setup.").font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    }
                }
            }
            if !vault.exists {
                SharedBackupSection(input: backupInput) { restoring = true }
            }
            if creating && restoring {
                BackupInputSection(input: backupInput, enabled: !vault.busy, multiple: true, queued: backups)
                if backupInput.selections.count > 1 {
                    Section {
                        Button("Open Backups") {
                            guard backupInput.beginOpeningGroup() else { return }
                            focusedField = nil
                            openingGroup = true
                        }.buttonStyle(ImportButtonStyle())
                        .accessibilityIdentifier("backup.openMultiple")
                        .disabled(backupInput.selections.count + backups.count > 32)
                        Button("Clear Selection", action: clearSelectedBackup)
                    } footer: {
                        Text("Use the passwords for your old backups. Your new recovery key protects the new library.")
                    }.disabled(vault.busy || backupInput.working || backupInput.isChoosing)
                } else if let id = backupInput.backup?.id {
                    Section {
                        SecureField("Source recovery key or file password", text: sourcePassword(for: id))
                            .focused($focusedField, equals: .sourceRecovery)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .id(id)
                        Button("Add Backup to Setup") { addBackupToSetup(id) }
                            .disabled(sourceKey.key(for: backupInput.backup) == nil || backups.count >= 32)
                        Button("Clear Selection", action: clearSelectedBackup)
                    } header: { Text("Open this backup") } footer: {
                        Text("Use the recovery key or password for this file. Your new recovery key protects the new library.")
                    }.disabled(vault.busy || backupInput.readySingleID != id)
                }
                if !backups.isEmpty {
                    Section("Backups to Add") {
                        ForEach(backups) { entry in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name).lineLimit(2)
                                    if let date = entry.backupCreationLabel {
                                        Text(date).font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer()
                                Button("Remove", role: .destructive) { backups.removeAll { $0.id == entry.id } }
                                    .buttonStyle(.borderless).disabled(vault.busy)
                            }
                        }
                        StorageEstimateView(bytes: (try? SetupEntry.additionalBytes(for: backups)) ?? 0, copies: 1)
                        Text("Add another file with its own key or password, or finish setup now.")
                            .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    }
                }
            }
            if creating {
                NewRecoveryKeySection(setup: $setup, focus: $focusedField).disabled(vault.busy)
            } else {
                Section("Current Recovery Key") {
                    SecureField("Recovery key or original password", text: $password)
                        .focused($focusedField, equals: .sourceRecovery)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            Section {
                SecureField("New calculator code", text: $code).keyboardType(.numberPad)
                    .focused($focusedField, equals: .calculatorCode)
                SecureField("Confirm calculator code", text: $confirmation).keyboardType(.numberPad)
                    .focused($focusedField, equals: .codeConfirmation)
            } header: { Text("Calculator Code") } footer: {
                if let issue = SetupSession.calculatorCodeIssue(code, confirmation: confirmation) { Text(issue) }
                Text("Choose 6–12 digits. Type them in the calculator and hold =.")
            }
            Section {
                Button {
                    guard canContinue else { return }
                    focusedField = nil
                    vault.open(password: creating ? setup.recovery : password, code: code, creating: creating,
                               backups: creating && restoring ? backups : [])
                } label: {
                    HStack {
                        Text(creating ? (restoring ? "Create Library from Backups" : "Create Library") : "Recover Access")
                        Spacer()
                        if vault.busy { ProgressView() } else { Image(systemName: "arrow.right") }
                    }.frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }.disabled(!canContinue)
                if let issue = remainingRequirement {
                    Text(issue).font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                        .accessibilityIdentifier("setup.remainingRequirement")
                }
                if vault.busy && !vault.status.isEmpty { Text(vault.status).font(.footnote).foregroundStyle(Calc84Palette.color(.muted)) }
            }
            if creating { EmergencyAccessSection() }
            if !creating {
                Section {
                    Button("Use My Calculator Code") { vault.lock(); clearSecrets(); close() }
                    NavigationLink("Erase and Start Over") { EraseLibraryView() }
                        .foregroundStyle(.red).disabled(vault.busy)
                }
            }
            // Keep the version in the scrollable form. A fixed bottom bar can
            // cover the saved-key switch while part of its row is still visible.
            Text(AppBrand.name + " " + AppBrand.version)
                .font(.caption).foregroundStyle(Calc84Palette.color(.muted))
                .frame(maxWidth: .infinity).listRowBackground(Color.clear)
        }
        .backupPicker(backupInput, multiple: true)
        .sheet(isPresented: $openingGroup) {
            OpenBackupsView(files: backupInput.selections, destination: .setup) { session in
                guard openingGroup, !vault.busy, creating, restoring, backupInput.readyGroupID != nil else { return }
                let opened = session.finish(matching: backupInput.selections)
                guard !opened.isEmpty, opened.count + backups.count <= 32 else { return }
                let ready: [SetupEntry] = opened.compactMap {
                    if case .setup(let file) = $0 { return .ready(file) }
                    return nil
                }
                guard ready.count == opened.count else { return }
                backups.append(contentsOf: ready)
                clearSelectedBackup()
            }
        }
        .modifier(SetupKeyboard(focus: $focusedField))
        .navigationTitle(creating ? "Welcome" : "Recovery").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(vault.busy)
        .toolbar { ToolbarItem(placement: .cancellationAction) {
            Button(vault.busy ? "Cancel Setup" : "Calculator") { vault.lock(); clearSecrets(); close() }
        } }
        .onChange(of: vault.unlocked) { _, unlocked in if unlocked { clearSecrets() } }
        .onReceive(vault.privacyInterruption) { _ in clearSecrets() }
        .onChange(of: vault.generation) { _, _ in
            clearSecrets()
            if !vault.exists { setup = SetupSession() }
        }
        .onChange(of: vault.exists) { _, exists in
            if !exists {
                // Reset invalidates the old setup session. Generate a fresh key,
                // never reuse an emptied or previously displayed recovery key.
                clearSecrets(); setup = SetupSession(); restoring = false
                backupInput.clearSelection()
            }
        }
        .onChange(of: backupInput.backup?.id) { _, id in sourceKey = BackupFileKey(id) }
        .onChange(of: restoring) { _, value in
            if !value { backups = []; clearSelectedBackup() }
        }
        .alert("Couldn’t Complete", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
            Button("Close", role: .cancel) { vault.message = nil }
        } message: { Text(vault.message ?? "") }
    }
}
#endif

