#if os(iOS)
import SwiftUI
import CalcCore

extension CloudBackupModel {
    func backupHealth(for vault: VaultModel, preferences: UserDefaults = .standard,
                      items: [VaultItem]? = nil) -> BackupHealth {
        // The unlock check compares a saved revision to the active snapshot.
        // An older date-only receipt can predate a write even when its clock
        // reads later. Keep its history without claiming coverage for new items.
        let digest = preferences.string(forKey: "lastBackupDigest") ?? ""
        let currentFiles = libraryID != nil
            && preferences.string(forKey: "lastBackupLibraryID") == libraryID?.uuidString
            && preferences.double(forKey: "lastEncryptedExport") > 0
            && preferences.object(forKey: "libraryNeedsBackup") as? Bool == false
            && preferences.data(forKey: "lastBackupRevision")?.count == 32
            && digest.utf8.count == 64 && digest.allSatisfy(\.isHexDigit)
        return BackupHealth(items: items ?? vault.items, libraryID: libraryID, preferences: vault.cloudPreferences,
                            approved: connectionIDs.filter { backupConnections.contains($0.key) },
                            receipts: receipts, currentFilesCopy: currentFiles,
                            automaticFolderPending: preferences.bool(forKey: "automaticFolderBackup") && BackupFolder.configured)
    }

    func markBackupFailure(_ provider: CloudProvider, vault: VaultModel) {
        guard let libraryID, let connection = connectionIDs[provider], vault.unlocked else { return }
        var receipt = receipt(for: provider) ?? .init()
        receipt.connectionID = connection
        receipt.vaultID = libraryID
        // A later attempt can cover a different selection. Keep earlier
        // failures for this account until a successful replacement snapshot.
        let attempted = vault.cloudPreferences[provider].itemIDs(in: vault.items)
        let active = Set(vault.items.lazy.filter(\.visible).map(\.id))
        receipt.failedItemIDs = (receipt.failedItemIDs ?? []).intersection(active).union(attempted)
        receipt.needsBackup = true
        // Retry even when the local content hasn't changed since an earlier
        // successful upload. Never trust a failed readback on the next pass.
        receipt.revision = nil
        receipt.objects = []
        receipts[provider] = receipt
    }
}

private enum HealthGroup: String, CaseIterable, Identifiable {
    case protected = "Protected", pending = "Pending", uncovered = "Unprotected", failed = "Failed"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .protected: "checkmark.shield"
        case .pending: "clock"
        case .uncovered: "shield.slash"
        case .failed: "exclamationmark.triangle"
        }
    }
    func ids(_ report: BackupHealth) -> Set<UUID> {
        switch self {
        case .protected: report.protectedIDs
        case .pending: report.pendingIDs
        case .uncovered: report.uncoveredIDs
        case .failed: report.failedIDs
        }
    }
}

struct BackupHealthSection: View {
    let report: BackupHealth
    @EnvironmentObject private var vault: VaultModel
    @AppStorage(PhotoBackupProof.preference) private var requireBackup = false

    var body: some View {
        Section {
            ForEach(HealthGroup.allCases) { group in
                let count = group.ids(report).count
                NavigationLink {
                    BackupHealthItems(group: group)
                } label: {
                    LabeledContent {
                        Text(count.formatted()).monospacedDigit()
                    } label: {
                        Label(group.rawValue, systemImage: group.icon)
                    }
                }.disabled(count == 0)
            }
        } header: {
            Text("Backup Health")
        } footer: {
            Text("Each active original counts once. Protected means a checked copy in an approved account or a current Files backup. Later edits can still need a backup. Files cannot confirm cloud sync. Calc84 cannot detect copies removed elsewhere.")
        }
        Section {
            Toggle("Require Cloud Backup Before Deletion", isOn: $requireBackup)
                .monochromeSwitch()
                .disabled(vault.busy).accessibilityIdentifier("backup.requireBeforeDeletion")
        } header: {
            Text("After importing from Photos")
        } footer: {
            Text("Require a fresh check of all imported originals in one MEGA or Koofr backup before Calc84 offers to delete them from Photos. Files backups alone cannot confirm a remote copy.")
        }
    }
}

private struct BackupHealthItems: View {
    let group: HealthGroup
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @AppStorage("lastEncryptedExport") private var lastExport = 0.0
    @AppStorage("libraryNeedsBackup") private var needsBackup = true
    @State private var search = ""

    var body: some View {
        let report = cloud.backupHealth(for: vault)
        let ids = group.ids(report)
        let items = vault.items.filter { ids.contains($0.id) && (search.isEmpty || $0.overviewName.localizedCaseInsensitiveContains(search)) }
        ThemedList {
            if group != .protected {
                Section {
                    NavigationLink("Manage Cloud Backups") { CloudBackupView() }
                    if !cloud.backupConnections.isEmpty {
                        Button("Back Up Now") { cloud.backup(vault: vault) }.disabled(vault.busy)
                    }
                    if cloud.running {
                        Text(cloud.phase)
                        Button("Pause") { cloud.pause() }
                    }
                    if let error = cloud.error { Text(error).font(.footnote) }
                }
            }
            Section {
                if items.isEmpty { Text(search.isEmpty ? "No items remaining" : "No matching items") }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.overviewName)
                        Text(reason(item, report: report)).font(.footnote)
                            .foregroundStyle(Calc84Palette.color(.muted))
                        if !item.isPreviewHidden { Text(item.chronologicalDate, format: .dateTime.month().day().year().hour().minute())
                            .font(.caption).foregroundStyle(Calc84Palette.color(.muted))
                        }
                    }
                }
            } header: { Text("\(items.count) items") }
        }.navigationTitle(group.rawValue)
            .searchable(text: $search, prompt: "Search filenames")
    }

    private func reason(_ item: VaultItem, report: BackupHealth) -> String {
        func names(_ sets: [CloudProvider: Set<UUID>]) -> [String] {
            CloudProvider.allCases.filter { sets[$0]?.contains(item.id) == true }.map(\.title)
        }
        switch group {
        case .protected:
            return (names(report.copies) + (report.currentFilesCopy ? ["Files"] : [])).joined(separator: " · ")
        case .pending:
            let services = names(report.scheduled)
            return services.isEmpty ? "Waiting for automatic folder backup" : "Selected for " + services.joined(separator: " and ")
        case .failed:
            return "Backup failed for " + names(report.failed).joined(separator: " and ")
        case .uncovered:
            return CloudProvider.allCases.map { provider in
                if let reason = BackupSelectionSummary.Exclusion(item, policy: vault.cloudPreferences[provider]) {
                    return provider.title + " · " + reason.rawValue
                }
                if !cloud.connected.contains(provider) { return provider.title + " · not connected" }
                if !cloud.backupConnections.contains(provider) { return provider.title + " · approval needed" }
                return provider.title + " · not selected"
            }.joined(separator: "\n")
        }
    }
}
#endif
