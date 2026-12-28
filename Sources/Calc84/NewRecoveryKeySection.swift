#if os(iOS)
import SwiftUI
import CalcCore

struct NewRecoveryKeySection: View {
    @Binding var setup: SetupSession
    var focus: FocusState<SetupInputField?>.Binding
    var body: some View {
        Section("Save Your New Recovery Key") {
            Text(setup.recovery).font(.body.monospaced()).textSelection(.enabled)
                .accessibilityIdentifier("setup.newRecoveryKey")
            Text("Save this key separately. You can’t view it again after setup. Use it for new backups unless you set a file password. Keep the original key or password for each older file.")
                .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
            Toggle("I Saved My New Key Somewhere Safe", isOn: $setup.saved)
                .monochromeSwitch()
                .accessibilityIdentifier("setup.savedRecoveryKey")
            TextField("Confirm the last 8 characters", text: $setup.confirmation)
                .focused(focus, equals: .recoveryConfirmation)
                .submitLabel(.done)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .accessibilityLabel("Last eight characters of the new recovery key")
                .accessibilityIdentifier("setup.confirmRecoveryKey")
            if let issue = setup.recoveryConfirmationIssue {
                Text(issue).font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    .accessibilityIdentifier("setup.recoveryRequirement")
            } else {
                Label("Recovery key confirmed", systemImage: "checkmark.circle")
                    .font(.footnote)
            }
        }
    }
}

/// Own the encrypted temporary copy until setup finishes. Keys stay in memory.
struct QueuedSetupBackup: Identifiable {
    let id = UUID()
    let backup: BackupSelection
    let recovery: String
    var source: SetupBackupSource { .init(url: backup.url, recovery: recovery) }
}
#endif
