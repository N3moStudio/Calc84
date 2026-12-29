#if os(iOS)
import SwiftUI
import CalcCore
import UniformTypeIdentifiers

// A provider can reuse a path. Bind the field to this selection even before
// SwiftUI delivers the change that clears the old secret.
struct BackupFileKey {
    private let selectionID: UUID?
    var text = ""

    init(_ selectionID: UUID? = nil) { self.selectionID = selectionID }

    func key(for backup: BackupSelection?) -> String? {
        guard let backup, backup.id == selectionID, !text.isEmpty else { return nil }
        return text
    }
}

struct ChangeCodeView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var old = ""
    @State private var new = ""
    @State private var confirmation = ""
    var body: some View {
        ThemedForm {
            Section { Label("Change Calculator Code", systemImage: "lock.rotation").font(.title3.bold()) }.listRowBackground(Color.clear)
            Section("Current Code") { SecureField("Current calculator code", text: $old).keyboardType(.numberPad) }
            Section("New Code") {
                SecureField("6–12 digits", text: $new).keyboardType(.numberPad)
                SecureField("Repeat new code", text: $confirmation).keyboardType(.numberPad)
            }
            Section {
                Button("Save New Code") { Task { if await vault.changeCode(old: old, new: new) { dismiss() } } }
                    .buttonStyle(ImportButtonStyle())
                    .disabled(vault.busy || !VaultCode.valid(new) || new != confirmation || !VaultCode.valid(old))
            } footer: { Text("Your photos and backups stay unchanged.") }
        }.navigationTitle("Change Code")
            .onDisappear { old = ""; new = ""; confirmation = "" }
    }
}
struct RecoveryTestView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    @StateObject private var backupInput = BackupInputModel()
    @State private var secret = BackupFileKey()
    @State private var passed = false
    var body: some View {
        ThemedForm {
            BackupInputSection(input: backupInput, enabled: !vault.busy)
            SharedBackupSection(input: backupInput)
            Section {
                Text("Check that this file opens with its recovery key or password. Nothing is added to your library.")
                SecureField("Recovery key or file password", text: $secret.text,
                            prompt: Text("Key or password").foregroundColor(Calc84Palette.color(.muted, theme: theme)))
                    .accessibilityLabel("Recovery key or file password")
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(vault.busy || backupInput.working || backupInput.backup == nil)
                Button("Check Backup") {
                    guard let backup = backupInput.backup, let key = secret.key(for: backup) else { return }
                    passed = false; secret.text = ""
                    Task {
                        let verified = await vault.verifyBackup(selection: backup, recovery: key)
                        guard backupInput.backup?.id == backup.id else { return }
                        passed = verified && secret.text.isEmpty
                    }
                }.buttonStyle(ImportButtonStyle())
                    .disabled(secret.key(for: backupInput.backup) == nil || vault.busy || backupInput.working)
                if vault.busy { OperationProgressView(title: "Authenticating backup…", detail: "") }
                if vault.canCancelBackup {
                    Button("Cancel Backup", role: .cancel) { vault.cancelBackup() }
                        .disabled(vault.backupActivity?.cancelling == true)
                }
                if passed {
                    Label("Recovery test passed", systemImage: "checkmark.shield.fill").font(.headline)
                        .foregroundStyle(Calc84Palette.color(.accent))
                    Text(vault.status).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
            Section { LabeledContent(AppBrand.name, value: AppBrand.version) }
        }.backupPicker(backupInput).navigationTitle("Check a Backup")
            .onChange(of: backupInput.backup?.id) { _, id in passed = false; secret = BackupFileKey(id) }
            .onChange(of: secret.text) { _, value in if !value.isEmpty { passed = false } }
            .alert("Couldn’t Test Backup", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
            .onReceive(vault.privacyInterruption) { _ in releaseSelection() }
            .onChange(of: vault.generation) { _, _ in releaseSelection() }
            .onDisappear {
                secret.text = ""
                if !backupInput.isChoosing { backupInput.invalidate() }
            }
    }

    private func releaseSelection() {
        secret = BackupFileKey(); passed = false; backupInput.invalidate()
    }
}
#endif




