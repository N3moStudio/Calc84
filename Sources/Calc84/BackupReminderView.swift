#if os(iOS)
import SwiftUI
import CalcCore

struct BackupReminderView: View {
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @Environment(\.scenePhase) private var scene
    @AppStorage("privateBackupReminders") private var enabled = true
    @AppStorage("libraryNeedsBackup") private var changed = true
    @AppStorage("lastEncryptedExport") private var saved = 0.0
    @AppStorage("lastBackupLibraryID") private var savedLibrary = ""
    @AppStorage("lastBackupDigest") private var digest = ""
    @AppStorage("backupReminderSnoozedUntil") private var snoozed = 0.0
    let open: () -> Void

    private var due: Bool {
        guard scene == .active, let library = cloud.libraryID, !vault.busy,
              vault.pendingBackup == nil, vault.photoImportReview == nil, vault.fileImportReview == nil else { return false }
        let matchingCopy = savedLibrary == library.uuidString && saved > 0 && digest.utf8.count == 64
        return LibraryEfficiency.needsReminder(enabled: enabled, unlocked: vault.unlocked, items: vault.items,
            changed: changed, now: Date(), lastBackup: matchingCopy ? Date(timeIntervalSince1970: saved) : nil,
            snoozedUntil: snoozed > 0 ? Date(timeIntervalSince1970: snoozed) : nil,
            savedIDs: matchingCopy ? vault.lastFilesMembers : nil,
            protectedIDs: cloud.backupConnections.isEmpty ? [] : cloud.backupHealth(for: vault).protectedIDs)
    }

    var body: some View {
        if due {
            HStack(spacing: 8) {
                Button(action: open) {
                    Label("Back up new items", systemImage: "externaldrive")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("backup.reminder.open")
                .accessibilityHint("Opens Backups.")
                Button {
                    snoozed = Date().addingTimeInterval(24 * 60 * 60).timeIntervalSince1970
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss backup reminder")
                .accessibilityHint("Hides the reminder for one day.")
                .accessibilityIdentifier("backup.reminder.snooze")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            .padding(.horizontal, 14)
        }
    }
}
#endif
