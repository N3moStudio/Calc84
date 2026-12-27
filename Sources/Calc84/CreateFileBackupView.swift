#if os(iOS)
import SwiftUI
import CalcCore

/// One export at a time. Only this view owns the two drafts. A password
/// never becomes a preference for future, connected-folder or cloud backups.
struct CreateFileBackupView: View {
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var custom = false
    @State private var password = ""
    @State private var repeated = ""
    @State private var submitted = false
    @FocusState private var focus: Field?
    private enum Field { case first, confirmation }

    private var valid: Bool { VaultCode.validBackupPassword(password) }
    // Swift String equality can equate different UTF-8 encodings. This file
    // uses the password exactly as entered, including its character case.
    private var matches: Bool { password.utf8.elementsEqual(repeated.utf8) }
    private var ready: Bool {
        !submitted && vault.unlocked && !vault.busy && phase == .active && (!custom || (valid && matches))
    }

    var body: some View {
        ThemedForm {
            Section {
                Picker("Open this file with", selection: $custom) {
                    Text("Recovery Key").tag(false)
                    Text("File Password").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("backup.protection")
            } header: {
                Text("Open this file with")
            } footer: {
                if !custom {
                    Text("Use your current library recovery key. Keep it separate from the file.")
                } else {
                    Text("Only this password opens the file. It can’t be reset. Your library recovery key stays the same.")
                }
            }
            if custom {
                Section {
                    SecureField("File password", text: $password)
                        .focused($focus, equals: .first)
                        .accessibilityIdentifier("backup.password")
                        .submitLabel(.next).onSubmit { focus = .confirmation }
                    SecureField("Repeat password", text: $repeated)
                        .focused($focus, equals: .confirmation)
                        .accessibilityIdentifier("backup.repeatPassword")
                        .submitLabel(.done).onSubmit { focus = nil }
                } footer: {
                    if password.utf8.count > 1024 {
                        Text("This password is too long. Try a shorter phrase.")
                    } else if !password.isEmpty && !valid {
                        Text("Use at least 14 characters. Avoid leading or trailing spaces, line breaks and recovery keys.")
                    } else if !repeated.isEmpty && !matches {
                        Text("The passwords don’t match.")
                    } else {
                        Text("Use at least 14 characters. A few unrelated words work well.")
                    }
                }
                .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
            }
            Section {
                Button("Save to Files", systemImage: "square.and.arrow.down") {
                    guard ready else { return }
                    submitted = true
                    vault.startBackupForFiles(password: custom ? password : nil)
                    clearDrafts()
                    dismiss()
                }
                .buttonStyle(ImportButtonStyle())
                .accessibilityIdentifier("backup.saveToFiles")
                .disabled(!ready)
            } footer: {
                Text("Includes the whole library, even locked and hidden items.")
            }
        }
        .navigationTitle("Create Backup").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: custom) { _, _ in clearDrafts() }
        .onChange(of: phase) { _, next in if next != .active { clearDrafts() } }
        .onChange(of: vault.unlocked) { _, open in if !open { clearDrafts() } }
        .onDisappear { clearDrafts() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if focus != nil { Button("Done") { focus = nil } }
            }
        }
    }

    private func clearDrafts() {
        focus = nil
        password = ""
        repeated = ""
    }
}
#endif
