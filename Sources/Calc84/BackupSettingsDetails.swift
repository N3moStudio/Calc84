#if os(iOS)
import SwiftUI
import CalcCore

enum BackupUpdateStep: Equatable {
    case create, check, checked

    init(currentFilesCopy: Bool, digest: String, evidence: Data) {
        // A successful export verifies the copied bytes. Only a recovery check
        // of that exact archive also proves the key opened it.
        guard currentFilesCopy, digest.utf8.count == 64, digest.allSatisfy(\.isHexDigit) else {
            self = .create
            return
        }
        let records = try? JSONDecoder().decode([RecoveryCheck].self, from: evidence)
        self = records?.contains(where: { $0.matchesFiles(digest: digest) }) == true ? .checked : .check
    }

    var title: String {
        switch self {
        case .create: "Files backup needed"
        case .check: "File saved"
        case .checked: "Recovery checked"
        }
    }

    var guidance: String {
        switch self {
        case .create: "Before updating, save a full copy outside Calc84 and check that it opens."
        case .check: "Before updating, check that this file opens with its key or password."
        case .checked: "This backup opened successfully. Keep the file and its key or password separate."
        }
    }
}

struct BackupUpdateGuidance: View {
    @EnvironmentObject private var vault: VaultModel
    @AppStorage("libraryNeedsBackup") private var changed = true
    @AppStorage("lastBackupDigest") private var digest = ""
    @AppStorage(RecoveryEvidenceStore.key) private var evidence = Data()

    var body: some View {
        if vault.unlocked {
            // Files evidence belongs to the library. No per-item coverage scan is needed here.
            let current = !changed && vault.cloud.backupHealth(for: vault, items: []).currentFilesCopy
            let step = BackupUpdateStep(currentFilesCopy: current, digest: digest, evidence: evidence)
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title).font(.headline)
                Text(step.guidance).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(step.title)
            .accessibilityValue(step.guidance)
            .accessibilityIdentifier("backup.guidance")
        }
    }
}

struct BackupActivity {
    let id: UUID
    var title: String
    var isFolderConnection = false
    var progress: BackupProgress?
    var running = true
    var cancelling = false
    var cancellable = false
    var acceptsProgress = true
    var error: String?
    var continuationHint: String?

    var detail: String? {
        guard let progress, progress.total > 0 else { return nil }
        switch progress.stage {
        case .checkingItems, .preparingArchive:
            return "\(progress.completed) of \(progress.total) items"
        default:
            return ByteCountFormatter.string(fromByteCount: progress.completed, countStyle: .file)
                + " of " + ByteCountFormatter.string(fromByteCount: progress.total, countStyle: .file)
        }
    }
}

struct BackupActivitySection: View {
    @EnvironmentObject private var vault: VaultModel
    var body: some View {
        if let activity = vault.backupActivity {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if activity.running {
                        OperationProgressView(title: activity.title, detail: activity.detail ?? "",
                                              progress: activity.progress?.fraction)
                    } else {
                        Text(activity.title).font(.subheadline.weight(.semibold))
                    }
                    if activity.running, let hint = activity.continuationHint {
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let message = activity.error {
                    OperationFailureLabel(message: message)
                }
                if vault.canCancelBackup {
                    Button(activity.cancelling ? "Cancelling…" : "Cancel Backup", role: .cancel) { vault.cancelBackup() }
                        .disabled(activity.cancelling)
                }
            }
        }
    }
}
struct ConnectedBackupFolderSettings: View {
    @Environment(\.calc84Theme) private var theme
    @EnvironmentObject private var vault: VaultModel
    @AppStorage("backupFolderName") private var folderName = "Not connected"
    @AppStorage("automaticFolderBackup") private var automatic = false
    private struct Request: Identifiable { let id = UUID() }
    @State private var request: Request?
    @State private var picked: BackupSelection?
    @State private var notice: String?
    var body: some View {
        ThemedList {
            Section {
                LabeledContent("Connected folder", value: folderName)
                Button { picked = nil; notice = nil; request = Request() } label: {
                    SettingsRow(BackupFolder.configured ? "Reconnect or Change Folder" : "Connect Backup Folder", symbol: "folder.badge.plus")
                }.disabled(vault.busy)
            } footer: {
                Text("Choose a private folder in Files, such as one in iCloud Drive. Then tap Back Up to Connected Folder. The encrypted copy includes Recently Deleted and items excluded from direct cloud backups.")
            }
            if let notice { Section { Text(notice).font(.subheadline) } }
            if BackupFolder.configured {
                Section {
                    Button("Back Up to Connected Folder", systemImage: "externaldrive.badge.plus") { vault.startFolderBackup() }
                        .buttonStyle(StudioAction(accent: Calc84Palette.color(.accent, theme: theme),
                                                  ink: Calc84Palette.color(.onAccent, theme: theme),
                                                  radius: CGFloat(theme.cornerRadius)))
                        .disabled(vault.busy)
                    Toggle("Automatic Daily Backup", isOn: $automatic)
                        .monochromeSwitch().disabled(vault.busy)
                        .onChange(of: automatic) { _, _ in vault.scheduleAutomaticBackup() }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Save changes once a day while the library is open.")
                        Text("Keep 7 verified automatic copies. Manual saves and protected older backups stay.")
                    }
                }
            }
            BackupActivitySection()
            if BackupFolder.configured {
                Section {
                    Button("Disconnect Folder") {
                        if vault.disconnectBackupFolder() { notice = nil }
                    }.disabled(vault.busy || !vault.unlocked)
                }
            }
            Section {
                DisclosureGroup("Google Drive, OneDrive or iCloud Drive") {
                    Text("For Google Drive or OneDrive, sign in with the provider’s app. In Files, open Browse, tap More, then Edit and turn on the provider.")
                    Text("If a provider only allows individual files, use Create Backup in Backups. Wait for the file to appear on another device, then use Check a Backup to confirm recovery.")
                    Text("Reading a saved file back on this phone checks the local copy. The provider handles cloud sync and its own cellular data settings.")
                }
                DisclosureGroup("If Open does nothing") {
                    Text("In Files, go to the parent folder, tap Select if shown, select one folder, then Open.")
                    Text("In LiveContainer, use Fix File Picker and turn off Fix File Picker (legacy), then relaunch Calc84. The legacy option may copy a folder into the app instead of granting access to the original.")
                    Text("Some host/provider combinations cannot grant folder access. Create Backup can still save individual copies. A shared or copied folder cannot create a permanent connection.")
                }
            }
        }.navigationTitle("Connected Folder").navigationBarTitleDisplayMode(.inline)
            .sheet(item: $request, onDismiss: {
                if let selection = picked {
                    picked = nil
                    vault.connectBackupFolder(selection.url)
                    withExtendedLifetime(selection) {}
                } else if notice == nil {
                    notice = "Files closed without returning a folder. Your existing connection is unchanged."
                }
            }) { presented in
                BackupDocumentPicker(purpose: .connectFolder, failure: { message in
                    guard request?.id == presented.id else { return }
                    notice = message; request = nil
                }, finished: { url in
                    guard request?.id == presented.id else { return }
                    picked = url.map { BackupSelection($0) }
                    if url == nil { notice = "No folder selected. Your existing connection is unchanged." }
                    request = nil
                })
            }
    }
}

struct BackupStatusSettingsView: View {
    var body: some View {
        ThemedList {
            BackupActivitySection()
            BackupCoverageView()
        }.navigationTitle("Backup Status").navigationBarTitleDisplayMode(.inline)
    }
}

// Both directories use the same destinations and fixed search terms. Opening
// help must never start an export, contact a provider or open a file picker.
enum BackupGuide: String, CaseIterable {
    case save = "How to Save a Backup"
    case files = "How to Import from Files"
    case cloud = "How Cloud Backups Work"
    case key = "Recovery Key"
    case restore = "Restore after reinstalling"

    var symbol: String {
        switch self {
        case .save: "externaldrive"
        case .files: "square.and.arrow.down"
        case .cloud: "icloud"
        case .key: "key"
        case .restore: "arrow.counterclockwise"
        }
    }

    func matches(_ query: StudioQuery) -> Bool {
        let terms = switch self {
        case .save: "Files export update updating Space Details file password"
        case .files: "backup picker"
        case .cloud: "backups MEGA Koofr Cloud Lock Never Upload"
        case .key: "forgot calculator code"
        case .restore: "library backup"
        }
        return query.matches("Help guide \(rawValue) \(terms)")
    }

    @MainActor @ViewBuilder var destination: some View {
        switch self {
        case .save: SaveBackupGuide()
        case .files: SharedBackupGuide()
        case .cloud: CloudCopyHelpView()
        case .key: RecoveryKeyHelpView()
        case .restore: RestoreLibraryHelpView()
        }
    }
}

struct BackupGuideLinks: View {
    let guides: [BackupGuide]
    var body: some View {
        ForEach(guides, id: \.self) { guide in
            NavigationLink { guide.destination } label: {
                SettingsRow(guide.rawValue, symbol: guide.symbol)
            }
        }
    }
}

struct BackupHelpSettingsView: View {
    var body: some View {
        ThemedList {
            Section {
                BackupGuideLinks(guides: BackupGuide.allCases)
            } header: { StudioHeading("Help") }
        }.navigationTitle("Backup Help").navigationBarTitleDisplayMode(.inline)
    }
}

private struct SaveBackupGuide: View {
    var body: some View {
        ThemedList {
            Section("Save a copy") {
                Text("Tap Create Backup. Choose Recovery Key or set a File Password, then tap Save to Files. Pick a folder outside Calc84.")
                Text("A file password only opens that file. If you forget it and can still open your library, make a new backup. Replacing the recovery key won’t change an old file.")
                Text("In LiveContainer, choose a folder outside Calc84 and LiveContainer so the backup survives removal of the app or its container.")
            }
            Section("Before updating") {
                Text("Save a fresh copy. Use Check a Backup with that file and its recovery key or file password. Keep the key and the backup in separate safe places.")
                Text("If you use a cloud folder, wait for your provider to finish uploading the file.")
            }
            Section("While the file is being prepared") {
                Text("You can read Help or check Backup Status. Return to Backups to save the file. Cancel Backup stops preparation. After a lock, sign in again to resume a ready file.")
                Text("Calc84 needs temporary space on this phone. The folder you choose also needs room for the finished backup.")
            }
        }.navigationTitle("How to Save a Backup").navigationBarTitleDisplayMode(.inline)
    }
}

private struct RestoreLibraryHelpView: View {
    var body: some View {
        ThemedList {
            Section("Restore your library") {
                Text("1. Keep the original library. Save and check your backup outside the app. Wait for every file to finish syncing.")
                Text("2. On a fresh install, tap AC and hold Equals. Turn on Start from Existing Backups and tap Choose Backup Files.")
                Text("3. Select the backups you want. Include every numbered part of each backup.")
                Text("4. For one backup, enter its recovery key or file password and tap Add Backup to Setup. For several, tap Open Backups, enter their keys or passwords, then open them and tap Add Backups to Setup.")
                Text("5. Save and confirm your new recovery key. Choose a calculator code and tap Create Library from Backups.")
                Text("6. Check your photos, videos and dates. Reconnect your backup folder if you used one.")
            }
            Section("Updates and keys") {
                Text("A normal update using the same app identity or LiveContainer data container should retain your library. Verify a backup first. Keep the app installed when updating.")
                Text("Every new library gets a new key, even when it starts from the same photos in an old backup. Older backup files still use their original recovery key or file password. Adding more backups later keeps the current library’s key.")
            }
        }.navigationTitle("Restore Your Library").navigationBarTitleDisplayMode(.inline)
    }
}
#endif
