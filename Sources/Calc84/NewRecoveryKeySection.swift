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
    var source: SetupBackupSource { .init(archive: backup.source, recovery: recovery) }
}

/// A ready backup owns its encrypted review directory. Cancellation, removal
/// or finishing enrollment releases it without deleting the provider's input.
final class OpenedSetupBackup: Identifiable, Sendable {
    let id: UUID
    let name: String
    let stage: StagedSetupBackup
    private let root: URL

    init(file: BackupSelection, root: URL, stage: StagedSetupBackup) {
        id = file.id
        name = file.displayName
        self.root = root
        self.stage = stage
    }

    deinit {
        let directory = root
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: directory) }
    }
}

enum SetupEntry: Identifiable, Sendable {
    case queued(QueuedSetupBackup)
    case ready(OpenedSetupBackup)

    var id: UUID {
        switch self {
        case .queued(let entry): entry.id
        case .ready(let entry): entry.id
        }
    }
    var name: String {
        switch self {
        case .queued(let entry): entry.backup.displayName
        case .ready(let entry): entry.name
        }
    }
    // A waiting file has no authenticated details. Only an opened backup can
    // show a creation date or explain that its older format has none.
    var backupCreationLabel: String? {
        guard case .ready(let opened) = self else { return nil }
        return BackupCreationDate.label(opened.stage.backupCreatedAt)
    }
    var source: SetupInput {
        switch self {
        case .queued(let entry): .file(entry.source)
        case .ready(let entry): .staged(entry.stage)
        }
    }

    // The Files picker and any verified stages are already on disk. Setup
    // creates a destination and opens at most one unverified file at a time.
    static func additionalBytes(for entries: [SetupEntry]) throws -> Int64 {
        guard entries.count <= 32 else { throw BackupPartError.tooManyBackups }
        var total: Int64 = 0, largest: Int64 = 0
        for entry in entries {
            switch entry {
            case .queued(let input):
                let size = try input.backup.source.size()
                guard size <= VaultLimits.backupBytes else { throw VaultError.limit }
                largest = max(largest, size)
                total += size
            case .ready(let opened):
                total += opened.stage.byteCount
            }
        }
        return total + largest
    }
}
#endif
