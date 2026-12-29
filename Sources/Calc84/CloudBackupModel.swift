#if os(iOS)
import SwiftUI
import CalcCore

@MainActor
final class CloudBackupModel: ObservableObject {
    @Published private(set) var libraryID: UUID?
    @Published private(set) var connected: Set<CloudProvider> = []
    @Published private(set) var connectionIDs: [CloudProvider: UUID] = [:]
    @Published private(set) var backupConnections: Set<CloudProvider> = []
    @Published var receipts: [CloudProvider: CloudReceipt] = [:]
    @Published var phase = "Connect a service to get started."
    @Published var progress: Double?
    @Published var running = false
    @Published var activeProvider: CloudProvider?
    @Published private(set) var transferringItem: UUID?
    func indicators(for preferences: CloudPreferences) -> BackupIndicators {
        var verified = Set<UUID>()
        for provider in backupConnections {
            guard let current = receipt(for: provider),
                  current.confirmsBackup(libraryID: libraryID, connectionID: connectionIDs[provider]) else { continue }
            verified.formUnion(current.itemIDs.subtracting(current.failedItemIDs ?? []))
        }
        return BackupIndicators(enabled: !backupConnections.isEmpty, verified: verified, transferring: transferringItem,
                                approved: backupConnections, excluded: Dictionary(uniqueKeysWithValues:
                                    CloudProvider.backupProviders.map { ($0, preferences[$0].blocked) }))
    }
    @Published var error: String?
    @Published var snapshots: [CloudSnapshotSummary] = []
    @Published var nextPage: String?
    @Published var skippedCatalogs = 0
    private(set) var listingProvider: CloudProvider?
    private var operation: Task<Void, Never>?
    private let credentials: CloudCredentials
    private let defaults: UserDefaults
    private let retryDirectory: URL
    private var cleanedRetiredConnection = false
    private var stores: [CloudProvider: (id: UUID?, store: any CloudStore)] = [:]
    private var operationID = UUID()
    var wifiOnly: Bool { !AppPreferences.cellular() }
    init(credentials: CloudCredentials = .init(), defaults: UserDefaults = .standard,
         retryDirectory: URL = URL.applicationSupportDirectory.appendingPathComponent("CloudAttempts", isDirectory: true)) {
        self.credentials = credentials
        self.defaults = defaults
        self.retryDirectory = retryDirectory
    }

    func destinationForReview(_ provider: CloudProvider) -> CloudUploadDestination? {
        guard !running, let libraryID, CloudProvider.backupProviders.contains(provider),
              let login = try? credentials.load(provider) else {
            error = "Unlock your library and check the saved connection."
            return nil
        }
        return CloudUploadDestination(provider: provider, email: login.email,
                                      connectionID: login.connectionID, libraryID: libraryID)
    }

    func approve(_ destination: CloudUploadDestination, vault: VaultModel) {
        guard !running, !vault.busy, vault.unlocked, libraryID == destination.libraryID else { return }
        do {
            try credentials.approve(destination)
            error = nil
            refresh()
            if vault.cloudPreferences[destination.provider].mode == .automatic {
                vault.scheduleAutomaticBackup()
            }
        } catch {
            self.error = "Could not confirm the saved account. Check the connection and try again."
            refresh()
        }
    }

    private func clearListing() {
        snapshots = []; nextPage = nil; skippedCatalogs = 0; listingProvider = nil
    }

    func setLibrary(_ id: UUID?) {
        libraryID = id
        backupConnections.removeAll()
        if id != nil { refresh() }
    }
    func receipt(for provider: CloudProvider) -> CloudReceipt? {
        guard let connection = connectionIDs[provider], let receipt = receipts[provider],
              receipt.connectionID == connection, receipt.matches(libraryID: libraryID) else { return nil }
        return receipt
    }
    /// Reset local status only. Keep connections and all remote backups available
    /// for recovery; a fresh library must never inherit their completed status.
    func resetReceipts() {
        receipts = [:]
        for provider in CloudProvider.allCases {
            CloudCatalogRetry.discard(in: retryDirectory, provider: provider)
            defaults.removeObject(forKey: "cloudReceipt." + provider.rawValue)
        }
        refresh()
    }
    func refresh() {
        let activeConnection = activeProvider.flatMap { connectionIDs[$0] }
        if !cleanedRetiredConnection {
            do {
                try credentials.removeRetiredConnection(defaults: defaults)
                cleanedRetiredConnection = true
            } catch {
                self.error = "Unlock your phone to finish removing the old cloud sign-in."
            }
        }
        for provider in CloudProvider.allCases {
            do {
                let login = try credentials.load(provider)
                connectionIDs[provider] = login?.connectionID
                if login != nil { connected.insert(provider) }
                else { connected.remove(provider); stores[provider] = nil }
                if login?.permitsUpload(to: provider, libraryID: libraryID) == true {
                    backupConnections.insert(provider)
                } else { backupConnections.remove(provider) }
                if let data = defaults.data(forKey: "cloudReceipt." + provider.rawValue),
                   let receipt = try? JSONDecoder().decode(CloudReceipt.self, from: data),
                   let current = login?.connectionID, receipt.connectionID == current { receipts[provider] = receipt }
                else { receipts[provider] = nil }
            } catch {
                connected.remove(provider); backupConnections.remove(provider); stores[provider] = nil
                connectionIDs[provider] = nil; receipts[provider] = nil
                self.error = "Unlock your phone to access saved cloud connections."
            }
        }
        // The credentials check can fail while a provider response is pending.
        // Never apply that operation's object checks or failures to a new sign-in.
        if let activeProvider, connectionIDs[activeProvider] != activeConnection || !backupConnections.contains(activeProvider) {
            operation?.cancel()
        }
        if !running, error == nil {
            if !connected.intersection(CloudProvider.backupProviders).isSubset(of: backupConnections) {
                phase = "Review connected accounts to allow backups."
            } else if backupConnections.isEmpty { phase = "Connect a service to get started." }
            else if backupConnections.contains(where: { receipt(for: $0)?.needsBackup != false }) { phase = "Changes waiting for backup" }
            else { phase = "Latest backups completed" }
        }
    }
    private func persist(_ provider: CloudProvider) {
        if let receipt = receipts[provider], let data = try? JSONEncoder().encode(receipt) {
            defaults.set(data, forKey: "cloudReceipt." + provider.rawValue)
        }
    }
    func changed() {
        for provider in CloudProvider.backupProviders {
            guard receipts[provider]?.needsBackup != true else { continue }
            var receipt = receipts[provider] ?? .init(); receipt.needsBackup = true
            receipts[provider] = receipt; persist(provider)
        }
    }
    func pause() { operation?.cancel(); phase = "Pausing…" }
    func lock() {
        transferringItem = nil
        operation?.cancel(); stores.removeAll(); backupConnections.removeAll(); clearListing(); error = nil
        connectionIDs.removeAll()
        // Receipts contain only opaque IDs. They are loaded again after unlock.
    }
    func connectionChanged() { stores.removeAll() }
    func disconnect(_ provider: CloudProvider) {
        guard !running else { return }
        do {
            try credentials.remove(provider)
            connectionIDs[provider] = nil
            backupConnections.remove(provider)
            if listingProvider == provider { clearListing() }
            stores[provider] = nil; receipts[provider] = nil; connected.remove(provider)
            CloudCatalogRetry.discard(in: retryDirectory, provider: provider)
            defaults.removeObject(forKey: "cloudReceipt." + provider.rawValue)
            phase = "Disconnected. Existing cloud backups are still there."
        } catch { self.error = error.localizedDescription }
    }
    func connect(_ provider: CloudProvider, email: String, password: String, appKey: String, code: String, vault: VaultModel) {
        start(vault) {
            self.phase = "Connecting to \(provider.title)…"
            let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
            let store: any CloudStore
            let login: CloudLogin
            switch provider {
            case .koofr:
                let client = try KoofrStore(email: email, password: password, cellular: !self.wifiOnly)
                try await client.connect(); store = client
                login = CloudLogin(email: email, secret: password)
            case .mega:
                let client = try MegaStore(appKey: appKey, cellular: !self.wifiOnly)
                let session = try await client.signIn(email: email, password: password, code: code)
                store = client; login = CloudLogin(email: email, secret: session, appKey: appKey)
            }
            try Task.checkCancellation()
            try self.credentials.save(login, for: provider)
            self.connectionIDs[provider] = login.connectionID
            self.backupConnections.remove(provider)
            self.clearListing()
            // Reconnecting may select another account. Never reuse the old receipts.
            CloudCatalogRetry.discard(in: self.retryDirectory, provider: provider)
            self.receipts[provider] = .init(); self.persist(provider)
            self.stores[provider] = (login.connectionID, store); self.connected.insert(provider)
            self.phase = "\(provider.title) connected. Review this account to allow backups."
        }
    }
    func store(_ provider: CloudProvider, uploading library: UUID? = nil) async throws -> any CloudStore {
        try Task.checkCancellation()
        guard let login = try credentials.load(provider) else { throw CloudError.configuration }
        // Recheck the actual snapshot and current Keychain entry before using
        // even a cached client. Recovery never needs write permission.
        if let library {
            guard library == libraryID, login.connectionID == connectionIDs[provider],
                  login.permitsUpload(to: provider, libraryID: library) else {
                backupConnections.remove(provider)
                throw CloudError.configuration
            }
        }
        if let cached = stores[provider], cached.id == login.connectionID { return cached.store }
        let store: any CloudStore
        switch provider {
        case .koofr:
            let client = try KoofrStore(email: login.email, password: login.secret, cellular: !wifiOnly)
            try await client.connect(); store = client
        case .mega:
            let client = try MegaStore(appKey: login.appKey ?? "", cellular: !wifiOnly)
            try await client.resume(session: login.secret); store = client
        }
        try Task.checkCancellation()
        stores[provider] = (login.connectionID, store); return store
    }
    func testConnection(_ destination: CloudUploadDestination, vault: VaultModel) {
        let provider = destination.provider
        guard vault.unlocked, backupConnections.contains(provider),
              destinationForReview(provider) == destination else {
            error = "Check the connected account and allow backups before testing."
            return
        }
        start(vault, cancellation: "Test stopped. An encrypted sample may remain in your account.") {
            self.phase = "Testing \(provider.title) with an encrypted sample."
            self.activeProvider = provider
            let client = try await self.store(provider, uploading: destination.libraryID)
            let scratch = try Self.scratch()
            defer { try? FileManager.default.removeItem(at: scratch) }
            try await CloudConnectionTest.run(store: client, scratch: scratch)
            try Task.checkCancellation()
            self.phase = "\(provider.title) passed. The sample was uploaded, verified and removed."
        }
    }
    func start(_ vault: VaultModel, cancellation: String = "Paused. Completed uploads will be reused.",
               body: @escaping @MainActor () async throws -> Void) {
        guard !running, !vault.busy else { return }
        let operationToken = vault.beginOperation(); running = true; error = nil; progress = nil
        operationID = UUID(); let ticket = operationID
        operation = Task {
            defer {
                if ticket == operationID { running = false; activeProvider = nil; progress = nil; operation = nil }
                vault.endOperation(operationToken)
            }
            do { try await body() }
            catch {
                if Task.isCancelled {
                    stores.removeAll()
                    phase = cancellation
                }
                else {
                    self.error = Self.message(error); phase = "Backup needs attention"
                    // Expired sessions and policy changes must be checked next time.
                    stores.removeAll()
                }
            }
        }
    }
    private static func message(_ error: Error) -> String {
        if let error = error as? URLError {
            switch error.code {
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .secureConnectionFailed:
                return "The service’s secure connection could not be verified. Nothing was sent over an insecure connection. Try again later or use another service."
            case .notConnectedToInternet, .dataNotAllowed, .networkConnectionLost:
                return "Waiting for an allowed connection. Connect to Wi-Fi, then tap Back Up Now or try the download again."
            default: return "The connection was interrupted. Try again; previous backups remain available."
            }
        }
        return error.localizedDescription
    }
    func backup(vault: VaultModel, only: CloudProvider? = nil, verifyAll: Bool = false, automaticOnly: Bool = false) {
        guard vault.unlocked else { return }
        let providers = CloudProvider.backupProviders.filter {
            backupConnections.contains($0) && (only == nil || only == $0)
                && (!automaticOnly || vault.cloudPreferences[$0].mode == .automatic)
        }
        guard !providers.isEmpty else { if !automaticOnly { error = "Connect a service and allow backups first." }; return }
        start(vault) {
            self.phase = "Checking your encrypted library…"
            var failures: [String] = []
            var completed = 0
            var current = 0
            var empty: [String] = []
            for provider in providers {
                try Task.checkCancellation(); self.activeProvider = provider
                defer { self.transferringItem = nil }
                do {
                    // Re-read the committed policy for each provider; never reuse another plan.
                    let preferences = try await vault.engine.cloudPreferences()
                    if automaticOnly && preferences[provider].mode != .automatic { continue }
                    let previous = self.receipt(for: provider) ?? .init()
                    let plan: CloudPlan?
                    if automaticOnly && !verifyAll {
                        plan = try await vault.engine.automaticCloudPlan(provider: provider, receipt: previous)
                    } else {
                        plan = try await vault.engine.cloudPlan(provider: provider)
                    }
                    try Task.checkCancellation()
                    guard let plan else {
                        if previous.needsBackup {
                            var receipt = previous
                            receipt.needsBackup = false
                            self.receipts[provider] = receipt
                            self.persist(provider)
                        }
                        current += 1
                        continue
                    }
                    guard !plan.itemIDs.isEmpty else { empty.append(provider.title); continue }
                    let scratch = try Self.scratch()
                    defer { try? FileManager.default.removeItem(at: scratch) }
                    let store = try await self.store(provider, uploading: plan.snapshot.vaultID)
                    try Task.checkCancellation()
                    guard let connection = self.connectionIDs[provider] else { throw CloudError.configuration }
                    let retry = CloudCatalogRetry(directory: self.retryDirectory, provider: provider,
                                                 connectionID: connection, confirmedSnapshotID: previous.snapshotID)
                    var owners: [UUID: UUID] = [:]
                    for item in vault.items where plan.itemIDs.contains(item.id) {
                        owners[item.id] = item.id
                        if let thumbnail = item.thumbnailID { owners[thumbnail] = item.id }
                        if let motion = item.companionID { owners[motion] = item.id }
                    }
                    let transferOrder = plan.snapshot.records.map { owners[$0.id] }
                    let publication = try await CloudTransfer.publish(plan, store: store, scratch: scratch, retry: retry,
                        previouslyVerified: verifyAll || previous.vaultID != plan.snapshot.vaultID ? [] : previous.objects,
                        requireSpace: { bytes in try await MainActor.run { try StoragePreflight.require(bytes: bytes) } },
                        verified: { name in await self.recordObject(name, provider: provider) },
                        progress: { value in await self.showProgress(value, provider: provider, order: transferOrder) })
                    try Task.checkCancellation()
                    guard vault.unlocked, self.libraryID == plan.snapshot.vaultID,
                          self.connectionIDs[provider] == connection, self.backupConnections.contains(provider)
                    else { throw CancellationError() }
                    var receipt = self.receipts[provider] ?? .init()
                    receipt.objects.formIntersection(plan.snapshot.records.flatMap { [$0.filename, $0.partsReceipt] })
                    receipt.itemIDs = plan.itemIDs
                    receipt.vaultID = plan.snapshot.vaultID; receipt.saved = Date(); receipt.needsBackup = false
                    receipt.snapshotID = publication.snapshotID
                    receipt.catalogSHA256 = publication.catalogSHA256
                    receipt.revision = plan.revision
                    receipt.connectionID = connection
                    receipt.failedItemIDs = nil
                    self.receipts[provider] = receipt; self.persist(provider); completed += 1
                    if verifyAll { vault.recordVerifiedPhotoBackup(provider: provider, receipt: receipt) }
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    self.markBackupFailure(provider, vault: vault)
                    self.persist(provider)
                    failures.append(provider.title + ": " + Self.message(error)); self.stores[provider] = nil
                }
            }
            self.error = failures.isEmpty ? nil : failures.joined(separator: "\n\n")
            if !failures.isEmpty { self.phase = "Some backups need attention" }
            else if completed > 0 { self.phase = "Selected items backed up" }
            else if current > 0 { self.phase = "Backups are up to date" }
            else { self.phase = "No items eligible for backup" }
            if !empty.isEmpty { self.phase += ". Choose items for " + empty.joined(separator: ", ") + "." }
        }
    }
    private func recordObject(_ name: String, provider: CloudProvider) {
        guard !Task.isCancelled else { return }
        var receipt = receipt(for: provider) ?? .init()
        receipt.vaultID = libraryID; receipt.connectionID = connectionIDs[provider]
        if receipt.objects.contains(name) { return }
        let suffix = ".parts"
        receipt.objects.remove(name.hasSuffix(suffix) ? String(name.dropLast(suffix.count)) : name + suffix)
        receipt.objects.insert(name)
        receipts[provider] = receipt; persist(provider)
    }
    func showProgress(_ value: CloudTransferProgress, provider: CloudProvider, order: [UUID?] = []) {
        guard !Task.isCancelled else { return }
        let active = order.indices.contains(value.completed) ? order[value.completed] : nil
        if transferringItem != active { transferringItem = active }
        phase = provider.title + " · " + value.phase + " (\(value.completed)/\(value.total))"
        if value.totalBytes > 0 {
            phase += " · " + ByteCountFormatter.string(fromByteCount: value.completedBytes, countStyle: .file)
                + " of " + ByteCountFormatter.string(fromByteCount: value.totalBytes, countStyle: .file) + " checked"
        }
        progress = value.totalBytes > 0 ? Double(value.completedBytes) / Double(value.totalBytes) : Double(value.completed) / Double(max(value.total, 1))
    }
    func findBackups(_ provider: CloudProvider, vault: VaultModel, next: Bool = false) {
        guard !running, !vault.busy else { return }
        let cursor = next && listingProvider == provider ? nextPage : nil
        snapshots = []; skippedCatalogs = 0; nextPage = nil; listingProvider = provider
        start(vault) {
            self.phase = "Finding saved backups…"
            let store = try await self.store(provider)
            let page = try await store.listPage(prefix: "c84/v1/", after: cursor, limit: CloudDiscovery.pageSize)
            guard page.next == nil || page.next! > (cursor ?? "") else { throw CloudError.service }
            let scratch = try Self.scratch(); defer { try? FileManager.default.removeItem(at: scratch) }
            try await CloudDiscovery.scan(page, store: store, scratch: scratch, receipt: self.receipts[provider],
                found: { value in await self.foundSnapshot(value) }, skipped: { await self.skippedSnapshot() })
            try Task.checkCancellation()
            self.nextPage = page.next
            self.phase = self.snapshots.isEmpty ? "No readable backups on this page." : "Choose a saved backup."
            if self.skippedCatalogs > 0 { self.phase += " \(self.skippedCatalogs) changed, damaged, or missing catalogs skipped." }
            if page.next != nil { self.phase += " More history is available on the next page." }
        }
    }
    private func foundSnapshot(_ value: CloudSnapshotSummary) {
        guard !Task.isCancelled else { return }
        if !snapshots.contains(where: { $0.path == value.path }) { snapshots.append(value) }
        snapshots.sort { $0.created > $1.created }
    }
    private func skippedSnapshot() { if !Task.isCancelled { skippedCatalogs += 1 } }
    func restore(_ summary: CloudSnapshotSummary, provider: CloudProvider, recovery: String, code: String, vault: VaultModel, testOnly: Bool, newRecovery: String? = nil) {
        guard listingProvider == provider, snapshots.contains(summary) else { return }
        guard testOnly ? vault.unlocked : !vault.exists else { return }
        guard testOnly || (newRecovery.map(VaultCode.validRecovery) == true) else { error = VaultError.invalidRecovery.localizedDescription; return }
        start(vault) {
            self.phase = "Checking recovery key…"
            let store = try await self.store(provider)
            let scratch = try Self.scratch(); defer { try? FileManager.default.removeItem(at: scratch) }
            let catalog = try await CloudDiscovery.load(summary, store: store, scratch: scratch, receipt: self.receipts[provider])
            let snapshot = catalog.snapshot
            _ = try await Task.detached { try VaultRepository.validateCloudRecovery(snapshot, password: recovery) }.value
            try Task.checkCancellation()
            try StoragePreflight.require(bytes: snapshot.records.reduce(Int64(0)) { $0 + Int64($1.bytes) } * 3)
            let archive = scratch.appendingPathComponent("recovery.calc84backup")
            try await CloudTransfer.download(snapshot, store: store, scratch: scratch, destination: archive,
                progress: { value in await self.showProgress(value, provider: provider) })
            try Task.checkCancellation(); self.phase = "Authenticating every recovered file…"
            if testOnly {
                let count = try await vault.engine.verifyBackup(from: archive, password: recovery)
                try Task.checkCancellation()
                vault.recordRecoveryTest(source: provider.title, snapshot: snapshot.id.uuidString + " · SHA-256 " + catalog.sha256,
                                         library: snapshot.vaultID.uuidString)
                vault.recordRecoveryEvidence(source: provider.title, snapshotID: snapshot.id.uuidString, catalogSHA256: catalog.sha256, items: count)
                self.phase = "Recovery test passed · \(count) items in the selected backup."
            } else {
                guard let newRecovery else { throw VaultError.invalidRecovery }
                self.phase = "Copying into your new encrypted library…"
                try await vault.finishCloudRestore(archive, recovery: recovery, newRecovery: newRecovery, code: code)
                self.phase = "Library created. Future backups use the new recovery key you saved."
            }
        }
    }
    static func scratch() throws -> URL {
        let url = TemporaryFiles.directory.appendingPathComponent("cloud-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        return url
    }
    func verifiedCopyDate(_ item: VaultItem, provider: CloudProvider) -> Date? {
        guard backupConnections.contains(provider), let copy = receipt(for: provider),
              copy.confirmsBackup(libraryID: libraryID, connectionID: connectionIDs[provider]),
              copy.itemIDs.contains(item.id), copy.failedItemIDs?.contains(item.id) != true else { return nil }
        return copy.saved
    }
    func itemStatus(_ item: VaultItem, provider: CloudProvider) -> String {
        guard connected.contains(provider) else { return "Not connected" }
        guard backupConnections.contains(provider) else { return "Waiting for backup approval" }
        if receipt(for: provider)?.failedItemIDs?.contains(item.id) == true { return "Last backup failed" }
        guard verifiedCopyDate(item, provider: provider) != nil else { return "No verified backup" }
        return "Included in last completed backup"
    }
}
#endif
