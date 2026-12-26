#if os(iOS)
import SwiftUI
import Combine
import CalcCore

/// Only the portable ciphertext goes to the system share sheet. A successful
/// share callback does not establish recovery or update any backup receipt.
@MainActor
final class OfflineTransferModel: ObservableObject {
    struct Request: Identifiable {
        let id: UUID
        let archive: OwnedBackupArchive
    }

    @Published private(set) var activity: BackupActivity?
    @Published private(set) var request: Request?
    @Published private(set) var notice: String?
    private var preparation: Task<Void, Never>?
    private var lockObserver: AnyCancellable?

    func prepare(vault: VaultModel) {
        guard vault.unlocked, !vault.busy, preparation == nil, request == nil else { return }
        let token = vault.beginOperation(), generation = vault.generation
        notice = nil
        activity = BackupActivity(id: token, title: "Preparing encrypted backup")
        lockObserver = vault.$unlocked.filter { !$0 }.sink { [weak self] _ in
            self?.cancel()
            self?.notice = nil
        }
        preparation = Task {
            defer {
                activity = nil
                preparation = nil
                if request == nil { lockObserver = nil }
                // The finalized snapshot is now independent of future changes.
                vault.endOperation(token)
            }
            do {
                try Task.checkCancellation()
                let bytes = vault.items.reduce(Int64(0)) { $0 + Int64($1.byteCount) }
                try StoragePreflight.require(bytes: bytes * 3)
                let archive = try await OwnedBackupArchive.create(engine: vault.engine, progress: reporter(token))
                guard vault.unlocked, generation == vault.generation, !Task.isCancelled else {
                    archive.discard()
                    return
                }
                request = Request(id: token, archive: archive)
            } catch {
                guard generation == vault.generation, vault.unlocked else { return }
                notice = Task.isCancelled || error is CancellationError
                    ? "Transfer cancelled."
                    : "Couldn’t prepare the encrypted backup. " + error.localizedDescription
            }
        }
    }

    func cancel() {
        if let request { finish(request.id, completed: false) }
        if preparation != nil {
            activity?.cancelling = true
            preparation?.cancel()
        }
    }

    func finish(_ id: UUID, completed: Bool) {
        guard let current = request, current.id == id else { return }
        lockObserver = nil
        current.archive.discard()
        request = nil
        notice = completed
            ? "Sharing finished. Verify the received backup on your other iPhone before removing anything here."
            : "Sharing stopped. Check the receiving iPhone before trying again."
    }

    private func reporter(_ token: UUID) -> @Sendable (BackupProgress) -> Void {
        { [weak self] value in
            Task { @MainActor in
                guard let self, var current = self.activity, current.id == token, !current.cancelling else { return }
                if let previous = current.progress {
                    guard value.stage.rawValue > previous.stage.rawValue ||
                        (value.stage == previous.stage && value.completed >= previous.completed) else { return }
                }
                current.progress = value
                switch value.stage {
                case .copyingSnapshot: current.title = "Copying encrypted files"
                case .checkingItems: current.title = "Checking items"
                case .preparingArchive, .writingArchive: current.title = "Creating backup"
                case .checkingArchive, .savingCopy, .checkingSavedCopy: current.title = "Checking backup"
                }
                self.activity = current
            }
        }
    }
}

struct OfflineTransferView: View {
    let onViewLibrary: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @StateObject private var transfer = OfflineTransferModel()
    @State private var confirming = false

    var body: some View {
        ThemedList {
            Section("Send from this iPhone") {
                Text("Keep both iPhones nearby with Wi-Fi and Bluetooth on. Enable AirDrop receiving on the other iPhone.")
                if let activity = transfer.activity {
                    OperationProgressView(title: activity.title, detail: activity.detail ?? "Keep Calc84 open.",
                                          progress: activity.progress?.fraction)
                    Button(activity.cancelling ? "Cancelling…" : "Cancel Transfer", role: .cancel) {
                        transfer.cancel()
                    }.disabled(activity.cancelling)
                } else {
                    Button("Prepare for AirDrop", systemImage: "square.and.arrow.up") { confirming = true }
                        .disabled(!vault.unlocked || vault.busy || transfer.request != nil)
                        .accessibilityIdentifier("transfer.prepare")
                }
                if let notice = transfer.notice { Text(notice).font(.subheadline) }
                Text("Choose AirDrop in the share sheet and check the receiving device. Keep the recovery key separate from the file.")
                StorageEstimateView(bytes: vault.items.reduce(Int64(0)) { $0 + Int64($1.byteCount) })
            }
            Section("Receive on another iPhone") {
                Text("Accept the .calc84backup file and save it in Files under On My iPhone. Keep the original library until you’ve checked the copy.")
                DisclosureGroup("Setting up a new library") {
                    Text("Clear the calculator and hold =. Turn on Start from Existing Backups and choose the file. Enter the sending library’s recovery key and tap Add Backup to Setup.")
                    Text("Save and confirm the new recovery key, set a calculator code and tap Create Library from Backups. The received file still uses its original key.")
                }
                DisclosureGroup("Adding to an existing library") {
                    Text("Open Settings → Backups → Import Backup. Choose the file, enter its original key and tap Review Backup. Review the selected items, then tap Import. Your current key stays the same.")
                }
            }
            Section("Already received the file here?") {
                NavigationLink("Check a Backup") { RecoveryTestView() }
                NavigationLink("Import Backup") { BackupImportView(onViewLibrary: onViewLibrary) }
            }.disabled(vault.busy)
        }
        .navigationTitle("Transfer to iPhone").navigationBarTitleDisplayMode(.inline)
        .alert("Prepare the entire library?", isPresented: $confirming) {
            Button("Prepare Backup") { transfer.prepare(vault: vault) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The encrypted archive includes Recently Deleted and items marked Never Upload. You’ll need this library’s recovery key on the receiving iPhone.")
        }
        .sheet(item: presentation) { request in
            ActivitySheet(urls: [request.archive.url], folder: request.archive.directory) { completed in
                transfer.finish(request.id, completed: completed)
            }
        }
        .onDisappear {
            // A full-screen share may hide this page. The sheet coordinator
            // owns dismissal in that case. A library lock always cancels.
            if transfer.request == nil { transfer.cancel() }
        }
    }

    private var presentation: Binding<OfflineTransferModel.Request?> {
        let id = transfer.request?.id
        return Binding(get: { transfer.request }, set: { value in
            if value == nil, let id { transfer.finish(id, completed: false) }
        })
    }
}
#endif
