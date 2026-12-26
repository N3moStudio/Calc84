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
            .preferredColorScheme(theme.colorMode == "system" ? nil : theme.colorMode == "dark" ? .dark : .light)
            .onChange(of: vault.unlocked) { old, new in if old && !new { close() } }
    }
}

private struct AccessView: View {
    @EnvironmentObject private var vault: VaultModel
    let close: () -> Void
    @State private var setup = SetupSession()
    @State private var password = ""
    @State private var sourceKey = BackupFileKey()
    @State private var code = ""
    @State private var confirmation = ""
    @FocusState private var focusedField: SetupInputField?
    @State private var restoring = false
    @State private var backups: [QueuedSetupBackup] = []
    @StateObject private var backupInput = BackupInputModel()
    private var creating: Bool { !vault.exists }
    private var canContinue: Bool {
        !vault.busy && !backupInput.working && !backupInput.isChoosing && VaultCode.valid(code) && code == confirmation
        && (creating ? setup.canCreate : !password.isEmpty)
        && (!creating || !restoring || (!backups.isEmpty && backupInput.backup == nil))
    }
    private var remainingRequirement: String? {
        if vault.busy { return nil }
        if backupInput.working { return "Wait for the selected backup to finish copying." }
        if creating, let issue = setup.recoveryConfirmationIssue { return issue }
        if !creating && password.isEmpty { return "Enter your current recovery key or original password." }
        if let issue = SetupSession.calculatorCodeIssue(code, confirmation: confirmation) { return issue }
        if creating && restoring {
            if backupInput.backup != nil { return "Tap Add Backup to Setup or Clear Selection." }
            if backups.isEmpty { return "Add an existing backup, or turn off Start from Existing Backups to create an empty library." }
        }
        return nil
    }
    private func clearSecrets() {
        focusedField = nil
        sourceKey.text = ""
        setup.clear(); password = ""; code = ""; confirmation = ""; backups = []
    }
    private func clearSelectedBackup() {
        focusedField = nil
        sourceKey = BackupFileKey()
        backupInput.clearSelection()
    }
    var body: some View {
        ThemedForm {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    Image(systemName: "lock.square.stack").font(.system(size: 40, weight: .medium))
                        .foregroundStyle(CalcTheme.accent).accessibilityHidden(true)
                    Text(creating ? "A space of your own." : "Recover access.").font(.largeTitle.bold())
                    Text(creating ? "Your calculator code opens this library. To restore it on another phone, you need a backup and its recovery key."
                         : "Enter your recovery key or original password to set a new calculator code and keep your photos.")
                        .foregroundStyle(Calc84Palette.color(.muted))
                }.padding(.vertical, 12)
            }
            if !vault.exists {
                Section {
                    Toggle("Start from Existing Backups", isOn: $restoring)
                        .disabled(vault.busy || backupInput.working || backupInput.isChoosing)
                    NavigationLink {
                        CloudBackupView(restoring: true, setup: $setup)
                    } label: { Label("Restore from Cloud", systemImage: "icloud.and.arrow.down") }
                        .disabled(vault.busy || !backups.isEmpty || backupInput.backup != nil || backupInput.working)
                    if !backups.isEmpty {
                        Text("Remove the queued backups to switch to cloud setup.").font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    }
                }
            }
            if !vault.exists {
                SharedBackupSection(input: backupInput) { restoring = true }
            }
            if creating && restoring {
                BackupInputSection(input: backupInput, enabled: !vault.busy)
                if let backup = backupInput.backup {
                    Section {
                        SecureField("Source recovery key or original password", text: $sourceKey.text)
                            .focused($focusedField, equals: .sourceRecovery)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Add Backup to Setup") {
                            guard let selected = backupInput.backup, let key = sourceKey.key(for: selected) else { return }
                            backups.append(.init(backup: selected, recovery: key))
                            clearSelectedBackup()
                        }.disabled(sourceKey.key(for: backup) == nil || vault.busy || backups.count >= 32)
                        Button("Clear Selection", action: clearSelectedBackup)
                    } header: { Text("This backup’s old key") } footer: {
                        Text("This key only reads this source. Your new key below protects the new library. Every source is checked before setup completes.")
                    }.disabled(vault.busy || backupInput.working || backupInput.isChoosing)
                }
                if !backups.isEmpty {
                    Section("Backups to Add") {
                        ForEach(backups) { entry in
                            HStack {
                                Text(entry.backup.displayName).lineLimit(2)
                                Spacer()
                                Button("Remove", role: .destructive) { backups.removeAll { $0.id == entry.id } }
                                    .buttonStyle(.borderless).disabled(vault.busy)
                            }
                        }
                        StorageEstimateView(bytes: backups.reduce(Int64(0)) { $0 + Int64((try? $1.backup.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }, copies: 2)
                                Text("You can choose another backup above, with its own old key, or finish setup now. To add more later, use Import Backup. All additions use the new library's key.")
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
                    focusedField = nil
                    vault.open(password: creating ? setup.recovery : password, code: code, creating: creating,
                               backups: creating && restoring ? backups : [])
                } label: {
                    HStack {
                        Text(creating ? (restoring ? "Create Library from Backups" : "Create Library") : "Recover Access")
                        Spacer()
                        if vault.busy { ProgressView() } else { Image(systemName: "arrow.right") }
                    }.frame(minHeight: 44)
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
        .backupPicker(backupInput)
        .modifier(SetupKeyboard(focus: $focusedField))
        .navigationTitle(creating ? "Welcome" : "Recovery").navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(vault.busy)
        .toolbar { ToolbarItem(placement: .cancellationAction) {
            Button(vault.busy ? "Cancel Setup" : "Calculator") { vault.lock(); clearSecrets(); close() }
        } }
        .onChange(of: vault.unlocked) { _, unlocked in if unlocked { clearSecrets() } }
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
        .onChange(of: backupInput.backup?.url) { _, url in sourceKey = BackupFileKey(url) }
        .onChange(of: restoring) { _, value in
            if !value { backups = []; clearSelectedBackup() }
        }
        .alert("Couldn’t Complete", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
            Button("Close", role: .cancel) { vault.message = nil }
        } message: { Text(vault.message ?? "") }
    }
}
#endif

