#if os(iOS)
import SwiftUI
import CalcCore
import UniformTypeIdentifiers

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
    @State private var secret = ""
    @State private var passed = false
    var body: some View {
        ThemedForm {
            BackupInputSection(input: backupInput, enabled: !vault.busy)
            SharedBackupSection(input: backupInput)
            Section {
                Text("Use this backup’s recovery key or original password to check that your photos can be restored. This check needs temporary space and leaves your library unchanged.")
                SecureField("Recovery key or original password", text: $secret,
                            prompt: Text("Key or password").foregroundColor(Calc84Palette.color(.muted, theme: theme)))
                    .accessibilityLabel("Recovery key or original password")
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .disabled(vault.busy)
                Button("Check Backup") {
                    guard let backup = backupInput.backup else { return }
                    passed = false
                    Task {
                        let verified = await vault.verifyBackup(url: backup.url, recovery: secret)
                        passed = verified && backupInput.backup?.url == backup.url
                        secret = ""
                    }
                }.buttonStyle(ImportButtonStyle())
                    .disabled(backupInput.backup == nil || secret.isEmpty || vault.busy || backupInput.working)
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
            .onChange(of: backupInput.backup?.url) { _, _ in passed = false }
            .onChange(of: secret) { _, value in if !value.isEmpty { passed = false } }
            .alert("Couldn’t Test Backup", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
            .onDisappear { secret = "" }
    }
}
#endif




