#if os(iOS)
import SwiftUI
import CalcCore

struct ReplaceRecoveryKeyView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @State private var code = ""
    @State private var recovery = ""
    @State private var suffix = ""
    @State private var saved = false
    @State private var picking = false
    @State private var error: String?
    @State private var success: String?
    @State private var work: Task<Void, Never>?

    private var confirmed: Bool {
        let entered = suffix.filter { !$0.isWhitespace && $0 != "-" }.uppercased()
        return saved && entered.count == 8 && VaultCode.normalizeRecovery(recovery).hasSuffix(entered)
    }
    var body: some View {
        ThemedForm {
            if let success {
                Section("Recovery key replaced") {
                    Label("New backup verified", systemImage: "checkmark.seal.fill")
                    Text(success).font(.subheadline)
                    Text("Your calculator code stays the same. Keep the new key separate from this file. Older backups still use their original recovery key or file password.")
                    Button("Done") { dismiss() }.buttonStyle(ImportButtonStyle())
                }
            } else if work != nil {
                Section {
                    ProgressView(vault.status.isEmpty ? "Checking your code…" : vault.status)
                    Button("Cancel") { work?.cancel() }.frame(minHeight: 44)
                }
            } else {
                Section {
                    Text("Keep your photos and calculator code. Older backups still use their original recovery key or file password. A replacement cannot recover missing photos from an old backup.")
                    Text("Save a new full backup outside Calc84. The key changes only after the backup passes a restore test and the saved file is verified.")
                }
                if recovery.isEmpty {
                    Section {
                        Button("Generate New Recovery Key") { recovery = VaultCode.generateRecovery() }
                            .accessibilityIdentifier("replacement.generate")
                            .buttonStyle(ImportButtonStyle())
                    }
                } else {
                    Section("Save this new key separately") {
                        Text(recovery).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
                            .privacySensitive()
                        Toggle("I saved this key somewhere safe", isOn: $saved)
                            .monochromeSwitch()
                        SecureField("Last 8 characters of the new key", text: $suffix)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        if !confirmed && !suffix.isEmpty {
                            Text("Check the last eight characters and confirm you saved the key.").font(.footnote)
                        }
                    }
                    Section("Confirm your identity") {
                        SecureField("Personal calculator code", text: $code).keyboardType(.numberPad)
                        Text("Enter the same code you use to open your library.").font(.footnote)
                            .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    }
                    Section {
                        Button("Choose Folder & Replace Key") { error = nil; picking = true }
                            .buttonStyle(ImportButtonStyle())
                            .accessibilityIdentifier("replacement.save")
                            .disabled(!confirmed || !VaultCode.valid(code) || vault.busy)
                        Text("Choose a folder in Files. For an offline copy, use On My iPhone outside Calc84. Keep the app open until verification finishes.").font(.footnote)
                    }
                }
                if let error { Section { OperationFailureLabel(message: error) } }
            }
        }
        .navigationTitle("Replace Recovery Key").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(work != nil)
        .interactiveDismissDisabled(work != nil)
        .sheet(isPresented: $picking) {
            BackupDocumentPicker(purpose: .folder, failure: { error = $0; picking = false }) { folder in
                picking = false
                guard let folder, confirmed, work == nil, vault.unlocked else { return }
                let access = BackupSelection(folder)
                let personal = code, key = recovery
                code = ""
                work = Task {
                    defer { work = nil }
                    do {
                        let file = try await vault.replaceRecoveryKey(code: personal, recovery: key, in: access)
                        success = file.lastPathComponent
                        clear()
                    } catch is CancellationError {
                        error = "Cancelled. No key change was confirmed. Keep any new backup with the matching key."
                    } catch {
                        self.error = error.localizedDescription + " Keep your current installation and any saved keys."
                    }
                }
            }
        }
        .onChange(of: vault.unlocked) { _, open in
            if !open { work?.cancel(); clear(); dismiss() }
        }
        .onDisappear { if !picking { work?.cancel(); clear() } }
    }

    private func clear() { recovery = ""; code = ""; suffix = ""; saved = false }
}
#endif
