#if os(iOS)
import SwiftUI
import CalcCore

/// Preserve access to backups received before external sharing was removed.
private actor SharedBackupStorage {
    private let inbox = BackupInbox(root: FileManager.default.urls(for: .applicationSupportDirectory,
        in: .userDomainMask)[0].appendingPathComponent("ArithvaleIncomingBackup", isDirectory: true))
    func load() throws -> BackupInbox.Entry? { try inbox.load() }
    func discard() throws { try inbox.discard() }
}

/// Existing staged copies survive upgrades until explicitly used or removed.
@MainActor
final class SharedBackupModel: ObservableObject {
    @Published private(set) var entry: BackupInbox.Entry?
    @Published private(set) var working = false
    @Published private(set) var error: String?
    private let storage = SharedBackupStorage()
    private var startup: Task<Void, Never>?
    init() {
        startup = Task {
            do { entry = try await storage.load() }
            catch { self.error = "Couldn’t read the received copy. Choose the original with the Files picker. " + error.localizedDescription }
        }
    }
    func discard() {
        guard !working else { return }
        working = true
        Task {
            await startup?.value
            defer { working = false }
            do { try await storage.discard(); entry = nil; error = nil }
            catch { self.error = "Couldn’t remove the received copy. " + error.localizedDescription }
        }
    }
}

struct SharedBackupSection: View {
    @EnvironmentObject private var shared: SharedBackupModel
    @EnvironmentObject private var vault: VaultModel
    @ObservedObject var input: BackupInputModel
    var use: () -> Void = {}
    var body: some View {
        if shared.entry != nil || shared.error != nil || shared.working {
            Section {
                if shared.working { ProgressView("Updating received copy…") }
                if let entry = shared.entry {
                    Label(entry.displayName, systemImage: "doc.badge.arrow.up")
                        .font(.subheadline).lineLimit(3).textSelection(.enabled)
                    Button("Use Received Backup") { use(); input.prepare(entry.url, displayName: entry.displayName) }
                        .disabled(vault.busy || input.working || shared.working)
                        .accessibilityIdentifier("backup.useReceived")
                    Text("Received, not yet authenticated. Enter its original recovery key to restore or test it.")
                        .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                }
                if let error = shared.error { Text(error).font(.footnote).foregroundStyle(Calc84Palette.color(.muted)) }
                if shared.entry != nil || shared.error != nil {
                    Button("Remove Received Copy", role: .destructive) { shared.discard() }
                        .disabled(vault.busy || input.working || shared.working)
                }
            } header: { Text("Previously Received Backup") } footer: {
                Text("This encrypted copy was received earlier. Removing it here leaves the original in Files.")
            }
        }
    }
}

struct SharedBackupGuide: View {
    var body: some View {
        ThemedList {
            Section("Choose a backup") {
                Text("In Import Backup, tap Choose Backup Files to review one or more backups. To check a single backup without importing, open Check a Backup and tap Choose Backup File.")
                Text("Use the recovery key or file password for each backup. Use the backup count menu to add another file. Turning off Skip exact duplicates lets you choose extra copies. Your originals stay in Files.")
            }
            Section("If the picker cannot open the file") {
                Text("Download the backup in Files first, then return and choose it again. Cancelling the picker leaves the original unchanged.")
            }
        }.navigationTitle("Import from Files").navigationBarTitleDisplayMode(.inline)
    }
}
#endif
