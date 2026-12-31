import Foundation

/// A private handoff from a trusted local capture queue. Reuse the same
/// random ID and digest on retry. Neither one grants access to the vault.
public struct CaptureReceipt: Sendable {
    public enum Format: String, Sendable {
        case jpeg = "public.jpeg"
        case heic = "public.heic"
        case movie = "com.apple.quicktime-movie"
        case mp4 = "public.mpeg-4"

        var name: String {
            switch self {
            case .jpeg: return "Photo.jpg"
            case .heic: return "Photo.heic"
            case .movie: return "Video.mov"
            case .mp4: return "Video.mp4"
            }
        }
    }

    public let id: UUID
    public let libraryID: UUID
    public let format: Format
    public let captured: Date
    public let duration: TimeInterval?
    public let digest: Data

    public init(id: UUID, libraryID: UUID, format: Format, captured: Date,
                duration: TimeInterval? = nil, digest: Data) {
        self.id = id
        self.libraryID = libraryID
        self.format = format
        self.captured = captured
        self.duration = duration
        self.digest = digest
    }
}

public enum CaptureAcceptance: Equatable, Sendable {
    case imported, alreadyPresent
}

public actor VaultEngine {
    private let repository: VaultRepository
    public init(root: URL) { repository = VaultRepository(root: root) }
    public func cleanInterruptedSetup() { BackupImportStage.cleanSetup(at: repository.root) }
    public func exists() -> Bool { repository.exists }
    public func identifier() throws -> UUID { try repository.identifier() }
    public func credential() throws -> VaultCredential { try repository.credential() }
    public func unlock(credential: VaultCredential) throws -> [VaultItem] {
        try repository.unlock(credential: credential); return repository.items
    }
    public func create(password: String) throws -> [VaultItem] {
        try repository.create(password: password)
        return repository.items
    }
    public func unlock(password: String) throws -> [VaultItem] {
        try repository.unlock(password: password)
        return repository.items
    }
    public func lock() { repository.lock() }
    public func erase(expectedID: UUID) throws { try repository.erase(expectedID: expectedID) }
    public func add(data: Data, name: String, contentType: String) throws -> [VaultItem] {
        try repository.add(data: data, name: name, contentType: contentType)
        return repository.items
    }
    public func add(file: URL, name: String, contentType: String, details: MediaDetails = .init(),
                    companion: URL? = nil, companionType: String? = nil, thumbnail: Data? = nil) throws -> [VaultItem] {
        // Even videos without a thumbnail need a reservation for crash cleanup.
        try repository.addMedia(file: file, name: name, contentType: contentType, details: details,
                                companion: companion, companionType: companionType, thumbnail: thumbnail)
        return repository.items
    }
    /// Call from the authenticated library session only. The caller retains
    /// the incoming file until this returns and owns its eventual removal.
    public func acceptCapture(_ receipt: CaptureReceipt, file: URL, thumbnail: Data? = nil) throws -> CaptureAcceptance {
        try repository.acceptCapture(receipt, file: file, thumbnail: thumbnail)
    }
    func needsCaptureThumbnail(_ receipt: CaptureReceipt) throws -> Bool {
        try repository.needsCaptureThumbnail(receipt)
    }
    public func currentItems() throws -> [VaultItem] {
        guard repository.isUnlocked else { throw VaultError.locked }
        return repository.items
    }
    public func contents(id: UUID) throws -> Data { try repository.contents(of: id) }
    public func albumPreferences() throws -> [String: AlbumPreference] { try repository.albumPreferences() }
    public func replaceTags(id: UUID, expected: [String], tags: [String]) throws -> (items: [VaultItem], changed: Bool) {
        let changed = try repository.replaceTags(id: id, expected: expected, tags: tags)
        return (repository.items, changed)
    }
    public func organize(ids: Set<UUID>, albums: [String], tags: [String], mode: OrganizationMode) throws -> [VaultItem] {
        try applyOrganization(ids: ids, albums: albums, tags: tags, mode: mode).items
    }
    public func applyOrganization(ids: Set<UUID>, albums: [String], tags: [String], mode: OrganizationMode) throws
        -> (items: [VaultItem], changed: Bool) {
        try applyOrganization(ids: ids, changes: OrganizationChanges(albums: albums, tags: tags, mode: mode),
                              requireUncovered: false)
    }
    public func applyOrganization(ids: Set<UUID>, changes: OrganizationChanges, requireUncovered: Bool) throws
        -> (items: [VaultItem], changed: Bool) {
        let changed = try repository.organize(ids: ids, changes: changes, requireUncovered: requireUncovered)
        return (repository.items, changed)
    }
    public func setAlbumPreference(_ value: AlbumPreference, name: String, createOnly: Bool = false) throws -> [String: AlbumPreference] {
        try repository.setAlbumPreference(value, name: name, createOnly: createOnly)
        return try repository.albumPreferences()
    }
    public func albumDirectory() throws -> AlbumDirectory { try repository.albumDirectory() }
    public func changeFolder(_ change: AlbumFolderChange) throws -> [String: AlbumPreference] {
        try repository.changeFolder(change)
        return try repository.albumPreferences()
    }
    public func setAlbumOrder(_ names: [String]) throws -> [String: AlbumPreference] {
        try repository.setAlbumOrder(names)
        return try repository.albumPreferences()
    }
    /// Saved members still in this collection. The caller places new items in its default order.
    public func savedOrder(for collection: UtilityCollection) throws -> [UUID] {
        try repository.savedOrder(for: collection)
    }
    public func saveOrder(_ ids: [UUID], for collection: UtilityCollection) throws {
        try repository.saveOrder(ids, for: collection)
    }
    public func searchIndex() throws -> PrivateSearchIndex { try repository.searchIndex() }
    public func saveSearchIndex(_ value: PrivateSearchIndex) throws { try repository.saveSearchIndex(value) }
    public func storageReport() throws -> LibraryStorageReport { try repository.storageReport() }
    public func materialize(id: UUID, to: URL) throws { try repository.materialize(id: id, to: to) }
    public func verifyImportedCopies(_ ids: [UUID], allowEmptyDocuments: Bool = false) throws {
        try repository.verifyImportedCopies(ids, allowEmptyDocuments: allowEmptyDocuments)
    }
    public func updateCaptureMetadata(id: UUID, captured: Date?, latitude: Double?, longitude: Double?) throws -> [VaultItem] {
        try repository.updateCaptureMetadata(id: id, captured: captured, latitude: latitude, longitude: longitude)
        return repository.items
    }
    public func update(id: UUID, favorite: Bool? = nil, album: String? = nil, deleted: Bool? = nil) throws -> [VaultItem] {
        try repository.update(id: id, favorite: favorite, album: album, deleted: deleted)
        return repository.items
    }
    public func setPreviewHidden(ids: Set<UUID>, enabled: Bool) throws -> [VaultItem] {
        try repository.setPreviewHidden(ids: ids, enabled: enabled)
        return repository.items
    }
    public func setDeletionProtection(ids: Set<UUID>, enabled: Bool) throws -> [VaultItem] {
        try repository.setDeletionProtection(ids: ids, enabled: enabled)
        return repository.items
    }
    public func duplicate(_ item: VaultItem) throws -> (items: [VaultItem], preferences: CloudPreferences) {
        try repository.duplicate(item)
        return (repository.items, try repository.cloudPreferences())
    }
    public func updateMany(ids: Set<UUID>, album: String? = nil, deleted: Bool? = nil, permanently: Bool = false) throws -> [VaultItem] {
        if permanently { try repository.removeMany(ids: ids) }
        else { try repository.updateMany(ids: ids, album: album, deleted: deleted) }
        return repository.items
    }
    public func remove(id: UUID) throws -> [VaultItem] {
        try repository.remove(id: id)
        return repository.items
    }
    public func prepareReplacement(recovery: String, archive: URL) throws -> RecoveryReplacement {
        try repository.prepareReplacement(recovery: recovery, archive: archive)
    }
    public func finishReplacement(_ proposal: RecoveryReplacement, saved: URL) throws {
        try repository.finishReplacement(proposal, saved: saved)
    }
    public func reviewBackups(_ inputs: [ReviewSource]) throws -> ImportReview {
        try repository.review(inputs)
    }
    public func importReview(_ review: ImportReview, selected: Set<ReviewItemID>, skipDuplicates: Bool) throws -> BackupImportResult {
        try repository.applyReview(review, selected: selected, skipDuplicates: skipDuplicates)
    }
    public func restoreMissingDetails(_ review: ImportReview) throws -> BackupImportResult {
        try repository.applyMissingDetails(review)
    }
    public func export(to: URL, progress: @Sendable (BackupProgress) -> Void = { _ in }) throws {
        try repository.exportBackup(to: to, progress: progress)
    }
    public func exportWithReceipt(to url: URL, progress: @Sendable (BackupProgress) -> Void = { _ in }) throws -> FilesBackupReceipt {
        try repository.exportWithReceipt(to: url, progress: progress)
    }
    public func exportForFolder(to url: URL, progress: @Sendable (BackupProgress) -> Void = { _ in }) throws
        -> (receipt: FilesBackupReceipt, digest: Data) {
        try repository.exportForFolder(to: url, progress: progress)
    }
    public func backupRevision() throws -> Data { try repository.backupRevision() }
    public func filesBackupMembers(_ data: Data, revision: Data) throws -> Set<UUID> {
        try repository.filesBackupMembers(data, revision: revision)
    }
    public func backupExport(password: String? = nil) throws -> VaultBackupExport {
        try repository.backupExport(password: password)
    }
    public func cloudPreferences() throws -> CloudPreferences { try repository.cloudPreferences() }
    public func setCloudLock(ids: Set<UUID>, enabled: Bool) throws -> CloudPreferences {
        try repository.setCloudLock(ids: ids, enabled: enabled)
    }
    public func setCloudPolicy(_ policy: CloudBackupPolicy, provider: CloudProvider) throws {
        try repository.setCloudPolicy(policy, provider: provider)
    }
    public func cloudPlan(provider: CloudProvider) throws -> CloudPlan { try repository.cloudPlan(provider: provider) }
    public func automaticCloudPlan(provider: CloudProvider, receipt: CloudReceipt?) throws -> CloudPlan? {
        try repository.automaticCloudPlan(provider: provider, receipt: receipt)
    }
    public func restore(from: URL, password: String) throws -> [VaultItem] {
        try restore(from: .single(from), password: password)
    }
    public func restore(from: BackupArchiveSource, password: String) throws -> [VaultItem] {
        try repository.restore(from: from, password: password)
        return repository.items
    }
    public func restoreRecoverable(from: URL, password: String) throws -> BackupRecoveryReport {
        try repository.restoreRecoverable(from: from, password: password)
    }
    public func restorationRecoveredMetadata() -> Bool { repository.restorationRecoveredMetadata }
    public func restoredBackupCreatedAt() -> Date? { repository.restoredBackupCreatedAt }
    public func stageForSetup(from source: BackupArchiveSource, password: String) throws -> StagedSetupBackup {
        try repository.stageForSetup(from: source, password: password)
    }

    public func initializeFromSources(_ sources: [SetupInput], recovery: String,
                                      progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> [VaultItem] {
        try repository.initializeFromSources(sources, recovery: recovery, progress: progress)
        return repository.items
    }

    public func initializeFromBackups(_ sources: [SetupBackupSource], recovery: String,
                                      progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws -> [VaultItem] {
        try repository.initializeFromBackups(sources, recovery: recovery, progress: progress)
        return repository.items
    }
    public func importBackup(from root: URL, credential: VaultCredential, selected: Set<UUID>) throws -> BackupImportResult {
        let source = VaultRepository(root: root)
        defer { source.lock() }
        try source.unlock(credential: credential)
        return try repository.importBackup(source, selected: selected)
    }
    public func verifyBackup(from: URL, password: String) throws -> Int {
        try verifyBackupDetails(from: from, password: password).itemCount
    }
    public func verifyBackupDetails(from: URL, password: String) throws -> BackupVerification {
        try verifyBackupDetails(from: .single(from), password: password)
    }
    public func verifyBackupDetails(from: BackupArchiveSource, password: String) throws -> BackupVerification {
        BackupImportStage.cleanSetup(at: repository.root)
        let scratch = try BackupImportStage(root: repository.root)
        defer { scratch.finish(committed: true) }
        let verifier = VaultRepository(root: scratch.directory.appendingPathComponent("verify"))
        try verifier.restore(from: from, password: password)
        return BackupVerification(itemCount: verifier.items.filter(\.visible).count,
                                  metadataRecovered: verifier.restorationRecoveredMetadata,
                                  backupCreatedAt: verifier.restoredBackupCreatedAt)
    }
}

extension VaultEngine {
    /// Probe after authentication. This never acknowledges or changes progress.
    public func unreadablePhotoImport() throws -> PhotoImportRecovery? {
        try Task.checkCancellation()
        return try repository.unreadablePhotoImport()
    }

    /// Only after explicit confirmation for the exact selection shown to the user.
    public func setAsidePhotoImport(_ recovery: PhotoImportRecovery) throws {
        try Task.checkCancellation()
        try repository.setAsidePhotoImport(recovery)
    }

    public func startPhotoImport(_ assetIDs: [String?]) throws -> PhotoImportQueue {
        try Task.checkCancellation()
        let queue = try PhotoImportQueue(assetIDs: assetIDs)
        guard try pendingPhotoImport() == nil else { throw VaultError.exists }
        try repository.savePhotoQueue(queue)
        return queue
    }

    /// Read only after authentication. A finished queue may remain if termination
    /// happened immediately after the last commit. Acknowledge it like any other.
    public func pendingPhotoImport() throws -> PhotoImportQueue? {
        try photoImportStatus()?.queue
    }

    public func extendPhotoImport(_ batchID: UUID, with assetIDs: [String?]) throws -> PhotoImportQueue {
        try Task.checkCancellation()
        guard var queue = try pendingPhotoImport(), queue.id == batchID else { throw VaultError.changed }
        let count = queue.total
        try queue.reserveAdditional(assetIDs, present: Set(repository.items.map(\.id)))
        if queue.total != count { try repository.savePhotoQueue(queue) }
        return queue
    }

    /// If a write committed but the app died before it could update backup
    /// reminders, the index can prove the change without trusting a wall clock.
    public func photoImportStatus(acknowledge: Bool = true) throws -> (queue: PhotoImportQueue, recoveredCommit: Bool)? {
        guard var queue = try repository.loadPhotoQueue() else { return nil }
        let recovered = queue.reconcile(with: repository.items)
        if recovered && acknowledge { try repository.savePhotoQueue(queue) }
        return (queue, recovered)
    }

    public func finishPhotoImport(_ id: UUID) throws {
        guard try repository.loadPhotoQueue()?.id == id else { throw VaultError.changed }
        try repository.savePhotoQueue(nil)
    }

    public func addPhoto(_ slot: PhotoImportQueue.Slot, batchID: UUID, file: URL, name: String,
                         contentType: String, details: MediaDetails = .init(), companion: URL? = nil,
                         companionType: String? = nil, thumbnail: Data? = nil, reselected: Bool = false,
                         originalPickerToken: Bool = false, sourceDigests: PhotoSourceDigests? = nil) throws -> [VaultItem] {
        try Task.checkCancellation()
        guard var queue = try pendingPhotoImport(), queue.id == batchID,
              queue.remaining.contains(slot) else { throw VaultError.changed }
        if reselected, queue.completed > 0 {
            let candidates = queue.possibleReplays(of: slot)
            if !candidates.isEmpty,
               try repository.matchesSavedPhoto(candidates, file: file, companion: companion, sourceDigests: sourceDigests) {
                if slot.isAdditional && (slot.assetID != nil || originalPickerToken) {
                    // This new selection did not represent new work. Keep the
                    // original unresolved slots, even if they are anonymous.
                    queue.dropUnusedReservation(slot)
                    try repository.savePhotoQueue(queue)
                }
                throw PhotoReselectionError.alreadySaved
            }
        }
        try repository.addMedia(file: file, name: name, contentType: contentType, details: details,
                                companion: companion, companionType: companionType, thumbnail: thumbnail,
                                photoID: slot.id, sourceDigests: sourceDigests)
        // The authenticated index is the commit record. Only the next read needs
        // to advance the queue. Never report a committed photo as a failed copy.
        return repository.items
    }
}
