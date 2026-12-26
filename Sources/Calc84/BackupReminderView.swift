#if os(iOS)
import SwiftUI
import CalcCore

struct BackupReminderView: View {
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("privateBackupReminders") private var enabled = true
    @AppStorage("libraryNeedsBackup") private var changed = true
    @AppStorage("lastEncryptedExport") private var saved = 0.0
    @AppStorage("backupReminderSnoozedUntil") private var snoozed = 0.0
    @State private var now = Date()
    let open: () -> Void
    private var due: Bool {
        LibraryEfficiency.needsReminder(enabled: enabled, unlocked: vault.unlocked,
            hasItems: vault.items.contains { $0.visible && $0.deletedAt == nil }, changed: changed,
            now: now, lastBackup: saved > 0 ? Date(timeIntervalSince1970: saved) : nil,
            snoozedUntil: snoozed > 0 ? Date(timeIntervalSince1970: snoozed) : nil)
    }
    var body: some View {
        Group {
            if due && !vault.busy && vault.photoImportReview == nil && vault.fileImportReview == nil {
                let layout = textSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
                layout {
                    Button(action: open) {
                        HStack(alignment: .center, spacing: 8) {
                            if !textSize.isAccessibilitySize {
                                Image(systemName: "externaldrive.badge.exclamationmark")
                                    .font(.system(size: 18))
                                    .foregroundStyle(Calc84Palette.color(.accent, theme: theme))
                                    .accessibilityHidden(true)
                            }
                            // Accessibility text gets the available width instead
                            // of competing with the icon and reminder action.
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Time for a backup").font(.subheadline.weight(.semibold))
                                Text("Back up before updating Calc84.").font(.caption)
                                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                            }.multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("backup.reminder.open")
                        .accessibilityHint("Opens Backups.")
                    Button {
                        snoozed = Date().addingTimeInterval(24 * 60 * 60).timeIntervalSince1970
                    } label: {
                        Label("Tomorrow", systemImage: "clock")
                            .labelStyle(.titleAndIcon)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Calc84Palette.color(.text, theme: theme))
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Calc84Palette.color(.text, theme: theme).opacity(0.08), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true)
                    .accessibilityLabel("Remind Me Tomorrow")
                    .accessibilityIdentifier("backup.reminder.snooze")
                }.padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 14).padding(.bottom, 8)
            }
        }.onAppear { now = Date() }
            .onChange(of: scene) { _, phase in if phase == .active { now = Date() } }
            .onChange(of: changed) { _, _ in now = Date() }
    }
}
#endif
