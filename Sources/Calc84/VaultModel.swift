#if os(iOS)
import SwiftUI
import Combine
import CalcCore
import PhotosUI
import Photos
#if canImport(_PhotosUI_SwiftUI)
import _PhotosUI_SwiftUI
#endif
import UniformTypeIdentifiers

struct PreparedBackup: Identifiable {
    let id = UUID()
    let url: URL
    let digest: Data
    let generation: UUID
    let operationToken: UUID
    let archive: OwnedBackupArchive
}

@MainActor
final class VaultModel: ObservableObject {
    @Published var items: [VaultItem] = [] {
        didSet { visiblePositions = nil }
    }
    // Repeated checks for the grid, filmstrip and pager used to scan the
    // full manifest. Keep positions only. Never cache permissions or pixels.
    private var visiblePositions: [UUID: Int]?
    func visibleItem(_ id: UUID) -> VaultItem? {
        guard unlocked, !interrupted else { return nil }
        let snapshot = items
        if visiblePositions == nil {
            var lookup = [UUID: Int](minimumCapacity: snapshot.count)
            for i in snapshot.indices where snapshot[i].visible {
                let key = snapshot[i].id
                // Ambiguous IDs must never choose one thumbnail over another.
                if lookup.updateValue(i, forKey: key) != nil { lookup[key] = -1 }
            }
            visiblePositions = lookup
        }
        guard let i = visiblePositions?[id], snapshot.indices.contains(i),
              snapshot[i].id == id, snapshot[i].visible else { return nil }
        return snapshot[i]
    }
    @Published var cloudPreferences = CloudPreferences()
    @Published var albumPreferences: [String: AlbumPreference] = [:]
    @Published var albumDirectory = AlbumDirectory()
    @Published var unlocked = false
    @Published var exists = false
    @Published private(set) var busy = false
    private var operationGate = VaultOperationGate()
    @Published var message: String?
    @Published var status = ""
    @Published var progress = 0.0
    @Published var importing = false
    @Published private(set) var importCount = ""
    var hasFailedFileImports: Bool { !failedFiles.isEmpty }
    var failedImportCount: Int {
        if hasFailedFileImports { return failedFiles.count }
        guard let batch = photoProgress else { return 0 }
        return batch.total - batch.completed
    }
    private var importTask: Task<Void, Never>?
    private var cameraTask: Task<Void, Never>?
    private var pendingCameraLibrary: UUID?
    private var cameraAuthorizedLibrary: UUID?
    private let cameraInbox: CameraInbox
    let cameraSaves = CameraSaveMonitor()
    private static let cameraRetryMessage = "Some camera saves need attention. Open Camera Saves in Settings to try again."
    private var replacementTask: Task<URL, Error>?
    private var setupTask: Task<Void, Never>?
    private var automaticBackupTask: Task<Void, Never>?
    private var automaticFolderWakeTask: Task<Void, Never>?
    private var folderBackupWork: Task<BackupFolder.SaveResult, Error>?
    private var automaticBackupPending = false
    private var lifecycle = Set<AnyCancellable>()
    // UIKit posts these transitions synchronously on the main thread, including
    // when a nested sheet is covering the SwiftUI calculator.
    let privacyInterruption = PassthroughSubject<Bool, Never>()
    private var interrupted = false
    @Published private(set) var previewAccess: TemporaryPreviewAccess?
    private var previewExpiry: Task<Void, Never>?

    var revealForSession: Bool {
        unlocked && !interrupted && previewAccess?.active(in: generation) == true
    }

    var overviewRevealIsActive: Bool {
        previewAccess?.mode == .showPreviews && revealForSession
    }

    func permitsHiddenVisit(_ id: UUID, generation ticket: UUID) -> Bool {
        generation == ticket && revealForSession && previewAccess?.includes(id) == true
    }

    func rememberReveal(generation ticket: UUID) {
        startPreviewAccess(.showPreviews, until: nil, generation: ticket)
    }

    @discardableResult
    func startPreviewAccess(_ mode: TemporaryPreviewAccess.Mode, until: Date?, generation ticket: UUID) -> Bool {
        guard unlocked, generation == ticket, !interrupted,
              let access = TemporaryPreviewAccess(mode: mode, session: ticket,
                  covered: Set(items.lazy.filter { $0.visible && $0.isPreviewHidden }.map(\.id)), until: until)
        else { return false }
        previewExpiry?.cancel()
        previewExpiry = nil
        previewAccess = access
        if let deadline = access.deadline {
            let id = access.id
            previewExpiry = Task { [weak self] in
                do { try await ContinuousClock().sleep(until: deadline, tolerance: .zero) }
                catch { return }
                guard self?.previewAccess?.id == id else { return }
                self?.endPreviewAccess()
            }
        }
        return true
    }

    func endPreviewAccess() {
        previewExpiry?.cancel()
        previewExpiry = nil
        if previewAccess != nil { previewAccess = nil }
    }

    // Session approval only applies to local browsing. Indexing, wallpaper,
    // backup reviews and external sharing retain their separate restrictions.
    func permitsThumbnail(_ id: UUID, generation ticket: UUID) -> Bool {
        guard generation == ticket, let item = visibleItem(id) else { return false }
        return !item.isPreviewHidden || (overviewRevealIsActive && previewAccess?.includes(id) == true)
    }

    func permitsOverview(_ id: UUID, generation ticket: UUID) -> Bool {
        generation == ticket && visibleItem(id)?.isPreviewHidden == false
    }
    // A deletion review is memory-only. Resumption never carries permission
    // to remove a source from a prior session.
    private var interruptedDeletion: UUID?
    private var failedPhotos: [UUID: (pick: PhotosPickerItem, original: Bool)] = [:]
    private struct PhotoPickerRequest {
        let id = UUID()
        let session: UUID
        let batch: UUID?
        let addingNew: Bool
        var presented = true
        var picks = [PhotosPickerItem]()
    }
    private var photoPickerRequest: PhotoPickerRequest?
    var awaitingPhotoPicker: Bool {
        guard let request = photoPickerRequest else { return false }
        return request.presented || !request.picks.isEmpty
    }
    @Published private(set) var photoProgress: PhotoImportQueue?
    @Published private(set) var photoReselectionRequired = false
    @Published private var failedFiles: [URL] = []
    @Published private(set) var photoImportIssue: PhotoImportIssue?
    @Published var photoImportReview: PhotoImportReview?
    @Published var fileImportReview: FileImportReview?
    private var failedFileAccess: ImportAccess?
    private var fileDeletionTask: Task<FileTrashResult, Never>?
    let engine: VaultEngine
    let cloud = CloudBackupModel()
    let textSearch = LibraryTextSearch()
    private let deviceAccess: DeviceAccess
    private(set) var generation = UUID()
    private var lockTask: Task<Void, Never>?
    @Published private(set) var pendingBackup: PreparedBackup?
    @Published private(set) var backupActivity: BackupActivity?
    private var backupPreparation: Task<Void, Never>?
    private var backupVerification: Task<Void, Never>?
    private var backupCheck: Task<Bool, Never>?
    // An export can be writable without allowing immediate read-back. Keep
    // only the expected digest for an explicit check during this session.
    // This never marks a destination as saved or replaces provider evidence.
    private var lastFilesExportDigest: String?
    private(set) var lastFilesMembers: Set<UUID>?
    private var manualBackupTask: Task<Void, Never>?
    private var manualRun: ManualBackupRun?
    private var retainedBackup: OwnedBackupArchive?
    private let backupRuntime: @MainActor () -> any ManualBackupRuntime

    /// Keep ownership through cancellation until the operation has unwound. A
    /// privacy lock hides content immediately, but must not allow overlapping writes.
    func beginOperation() -> UUID {
        precondition(!busy)
        let token = operationGate.begin()!
        busy = true
        return token
    }
    func endOperation(_ token: UUID) {
        if operationGate.end(token) { busy = false }
    }

    init(engine: VaultEngine? = nil, deviceAccess: DeviceAccess = DeviceAccess(), cameraInbox: CameraInbox = .shared,
         privacyNotifications: NotificationCenter = .default,
         backupRuntime: @escaping @MainActor () -> any ManualBackupRuntime = makeManualBackupRuntime) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.engine = engine ?? VaultEngine(root: base.appendingPathComponent("Calc84Library", isDirectory: true))
        self.deviceAccess = deviceAccess
        self.cameraInbox = cameraInbox
        self.backupRuntime = backupRuntime
        NotificationCenter.default.publisher(for: CameraInbox.didFinish)
            .receive(on: RunLoop.main).sink { [weak self] note in
                guard let self, let sender = note.object as? CameraInbox, sender === self.cameraInbox else { return }
                self.retryCameraSaves()
            }.store(in: &lifecycle)
        for name in [UIScene.willDeactivateNotification, UIApplication.willResignActiveNotification,
                     UIApplication.protectedDataWillBecomeUnavailableNotification,
                     UIScene.didEnterBackgroundNotification, UIApplication.didEnterBackgroundNotification] {
            privacyNotifications.publisher(for: name).sink { [weak self] notice in
                self?.protectSession(background: notice.name == UIScene.didEnterBackgroundNotification ||
                                        notice.name == UIApplication.didEnterBackgroundNotification)
            }.store(in: &lifecycle)
        }
        privacyNotifications.publisher(for: UIApplication.significantTimeChangeNotification).sink { [weak self] _ in
            guard let self, let access = self.previewAccess, !access.active(in: self.generation) else { return }
            self.endPreviewAccess()
        }.store(in: &lifecycle)
        for name in [UIScene.didActivateNotification, UIApplication.didBecomeActiveNotification] {
            privacyNotifications.publisher(for: name).sink { [weak self] _ in
                self?.interrupted = false
            }.store(in: &lifecycle)
        }
        Publishers.CombineLatest3($busy, $photoImportReview, $fileImportReview)
            .receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self else { return }
                self.receivePhotosIfReady()
                self.receiveCameraIfReady()
                if self.busy { self.textSearch.pause() }
                else { self.textSearch.resumeWhenIdle(vault: self) }
                self.resumeAutomaticBackup()
            }.store(in: &lifecycle)
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
                     UIApplication.didBecomeActiveNotification, UIApplication.willResignActiveNotification] {
            NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] note in
                guard let self else { return }
                if note.name == UIApplication.willResignActiveNotification {
                    self.automaticBackupTask?.cancel(); self.automaticFolderWakeTask?.cancel(); self.textSearch.pause()
                    if self.unlocked { self.automaticBackupPending = true }
                } else {
                    if !self.allowsOptionalWork { self.textSearch.pause() }
                    self.textSearch.resumeWhenIdle(vault: self)
                    self.resumeAutomaticBackup()
                }
            }.store(in: &lifecycle)
        }
        Task {
            // Unpublished setup scratch can be large and may otherwise keep
            // the next restore from passing the free-space check.
            await self.engine.cleanInterruptedSetup()
            exists = await self.engine.exists()
        }
    }
    /// Public Lock Screen actions revoke private access without discarding an
    /// encrypted export. They can also arrive while the scene is already active.
    func returnForPublicShortcut() {
        privacyInterruption.send(true)
        lock(forBackground: true)
    }

    func protectSession(background: Bool) {
        let firstInterruption = !interrupted
        interrupted = true
        if firstInterruption || background { privacyInterruption.send(background) }
        if firstInterruption {
            // Invalidate even an unlock task queued before it starts running.
            lock(forBackground: true)
        }
    }

    func requestPhotoAccessIfNeeded(_ level: PHAccessLevel) async {
        guard unlocked, !Task.isCancelled,
              PHPhotoLibrary.authorizationStatus(for: level) == .notDetermined else { return }
        _ = await PHPhotoLibrary.requestAuthorization(for: level)
    }

    func toggleEmergencyBlock() {
        guard EmergencyAccess.enabled, !interrupted else { return }
        let blocking = !EmergencyAccess.blocked
        UserDefaults.standard.set(blocking, forKey: EmergencyAccess.blockedKey)
        // Both edges invalidate pending unlocks, reveals and presentations.
        privacyInterruption.send(true)
        lock()
        CalculatorActivity.shared.reconcile(start: blocking)
    }

    /// True means show the library or first-run setup. Wrong codes leave a normal calculator.
    func enter(code: String, whileCurrent: @MainActor () -> Bool = { true }) async -> Bool {
        let ticket = generation
        // Recheck the initiating gesture before publishing any library state.
        // An edit can invalidate it even without changing the lock generation.
        @MainActor func current() -> Bool {
            !Task.isCancelled && ticket == generation && !interrupted && !EmergencyAccess.blocked && whileCurrent()
        }
        guard current() else { return false }
        guard !busy else { message = "Finishing the previous operation. Try again in a moment."; return false }
        var authenticatedLibrary: UUID?
        let operationToken = beginOperation()
        defer {
            endOperation(operationToken)
            if let authenticatedLibrary {
                // Save a retained archive first. It predates any camera captures
                // taken while locked, so its receipt must not cover those captures.
                offerRetainedBackup(for: authenticatedLibrary)
                cameraAuthorizedLibrary = authenticatedLibrary
                retryCameraSaves()
            }
        }
        await lockTask?.value
        guard current() else { return false }
        let hasLibrary = await engine.exists()
        guard current() else { return false }
        exists = hasLibrary
        // An empty hold presents setup or authenticated recovery. It never unlocks a library.
        if code.isEmpty { return true }
        guard exists, VaultCode.valid(code) else { return false }
        var opened = false
        do {
            let id = try await engine.identifier()
            guard current() else { return false }
            guard let credential = try await deviceAccess.unlock(code: code, id: id),
                  current() else { return false }
            let result = try await engine.unlock(credential: credential)
            opened = true
            guard current() else { await engine.lock(); return false }
            let preferences = try await engine.cloudPreferences()
            guard current() else { await engine.lock(); return false }
            let libraryIdentifier = try await engine.identifier()
            guard libraryIdentifier == id, current() else { await engine.lock(); return false }
            let pending = await loadPhotoProgress()
            guard current() else { await engine.lock(); return false }
            let outdated = await savedCopyIsStale(libraryID: id, items: result)
            guard current() else { await engine.lock(); return false }
            let members = await savedFilesMembers(libraryID: id)
            guard current() else { await engine.lock(); return false }
            lastFilesMembers = members
            authenticatedLibrary = libraryIdentifier
            showPhotoProgress(pending.batch, issue: pending.issue)
            cloudPreferences = preferences; items = result; cloud.setLibrary(libraryIdentifier)
            if outdated { changed() }
            if interruptedDeletion == libraryIdentifier {
                photoImportReview = .init(imported: 0, requested: 0, originals: [], retainedReasons: [],
                                          importError: nil, acknowledgementOnly: true)
            }
            interruptedDeletion = nil
            unlocked = true
            scheduleAutomaticBackup()
            return true
        } catch {
            if opened { await engine.lock() }
            if current() { message = error.localizedDescription }
            return false
        }
    }
    func open(password: String, code: String, creating: Bool, backups: [SetupEntry] = []) {
        guard !EmergencyAccess.blocked, !interrupted else { return }
        guard !busy, VaultCode.valid(code) else { message = VaultError.invalidCode.localizedDescription; return }
        let operationToken = beginOperation(); let ticket = generation
        setupTask = Task {
            var authenticatedLibrary: UUID?
            defer {
                endOperation(operationToken); setupTask = nil; withExtendedLifetime(backups) {}
                if let authenticatedLibrary { offerRetainedBackup(for: authenticatedLibrary) }
            }
            await lockTask?.value
            guard ticket == generation else { return }
            do {
                try Task.checkCancellation()
                let result: [VaultItem]
                if creating && !backups.isEmpty {
                    try StoragePreflight.require(bytes: SetupEntry.additionalBytes(for: backups))
                    status = "Creating your new encrypted library…"
                    result = try await engine.initializeFromSources(backups.map(\.source), recovery: password) { [weak self] completed, total in
                        Task { @MainActor in
                            guard let self, self.generation == ticket, self.busy else { return }
                            self.status = "Prepared \(completed) of \(total) backups"
                        }
                    }
                } else if creating { result = try await engine.create(password: password) }
                else { result = try await engine.unlock(password: password) }
                // Creation/restore commits before enrollment. A failed Keychain save is recoverable with the saved recovery secret.
                exists = await engine.exists()
                guard ticket == generation else { await engine.lock(); return }
                try await deviceAccess.enroll(code: code, credential: engine.credential())
                guard ticket == generation else { await engine.lock(); return }
                let preferences = try await engine.cloudPreferences()
                let libraryIdentifier = try await engine.identifier()
                guard ticket == generation else { await engine.lock(); return }
                let pending = await loadPhotoProgress()
                guard ticket == generation else { await engine.lock(); return }
                authenticatedLibrary = libraryIdentifier
                showPhotoProgress(pending.batch, issue: pending.issue)
                cloudPreferences = preferences; items = result; cloud.setLibrary(libraryIdentifier); unlocked = true; changed()
            } catch {
                await engine.lock()
                exists = await engine.exists()
                if ticket == generation { message = error.localizedDescription }
            }
        }
    }
    func replaceRecoveryKey(code: String, recovery: String, in folder: BackupSelection) async throws -> URL {
        guard unlocked, !busy, replacementTask == nil, VaultCode.valid(code),
              VaultCode.validRecovery(recovery) else { throw VaultError.invalidCode }
        let ticket = generation
        let token = beginOperation()
        let operation = Task<URL, Error> { @MainActor in
            let current = try await engine.credential()
            guard let fresh = try await deviceAccess.unlock(code: code, id: current.id, reportThrottle: true),
                  VaultCode.equal(current.key, fresh.key) else {
                throw MediaBridge.failure("Check your personal calculator code and try again.")
            }
            try Task.checkCancellation()
            guard unlocked, ticket == generation else { throw VaultError.locked }
            let bytes = items.reduce(Int64(0)) { $0 + Int64($1.byteCount) }
            // The final write can commit while a lock clears the on-screen items.
            let archivedCount = items.lazy.filter(\.visible).count
            try StoragePreflight.require(bytes: 3 * bytes)
            let temporary = try TemporaryFiles.fresh(extension: "calc84backup")
            defer { try? FileManager.default.removeItem(at: temporary); withExtendedLifetime(folder) {} }
            status = "Creating and testing the replacement backup…"
            let plan = try await engine.prepareReplacement(recovery: recovery, archive: temporary)
            try Task.checkCancellation()
            guard unlocked, ticket == generation else { throw VaultError.locked }
            status = "Saving and checking the new file…"
            let saving = Task.detached(priority: .userInitiated) {
                try BackupFolder.saveReplacement(temporary, in: folder.url, expected: plan.digest)
            }
            let saved = try await withTaskCancellationHandler { try await saving.value } onCancel: { saving.cancel() }
            try Task.checkCancellation()
            guard unlocked, ticket == generation else { throw VaultError.locked }
            try await engine.finishReplacement(plan, saved: saved)
            let digest = plan.digest.map { String(format: "%02x", $0) }.joined()
            cloud.resetReceipts()
            recordBackup(saved, digest: digest, libraryID: plan.libraryID, receipt: plan.filesReceipt)
            recordRecoveryEvidence(source: "Files", snapshotID: digest, items: archivedCount)
            if ticket == generation, unlocked { scheduleAutomaticBackup() }
            return saved
        }
        replacementTask = operation
        defer {
            replacementTask = nil
            if generation == ticket { status = "" }
            endOperation(token)
        }
        return try await withTaskCancellationHandler { try await operation.value } onCancel: { operation.cancel() }
    }

    func changeCode(old: String, new: String) async -> Bool {
        guard unlocked, !busy else { return false }
        let operationToken = beginOperation(); defer { endOperation(operationToken) }
        let ticket = generation
        do {
            let credential = try await engine.credential()
            guard ticket == generation, unlocked else { return false }
            try await deviceAccess.change(old: old, new: new, id: credential.id)
            guard ticket == generation else { return false }
            status = "Calculator code changed. Your recovery key and backups still work."
            return true
        } catch { if ticket == generation { message = error.localizedDescription }; return false }
    }
    func lock(forBackground: Bool = false) {
        if !forBackground { interruptedDeletion = nil }
        endPreviewAccess()
        let continuing = forBackground && manualRun?.runtime.canContinue == true && manualRun?.cancelled == false
        if !continuing {
            manualRun?.cancel()
            backupPreparation?.cancel(); backupVerification?.cancel(); manualBackupTask?.cancel()
        }
        backupCheck?.cancel()
        if forBackground, let request = pendingBackup {
            // Only ciphertext survives the session. Old picker callbacks lose their ID.
            retainedBackup = request.archive; pendingBackup = nil
            endOperation(request.operationToken)
        } else if !forBackground {
            retainedBackup?.discard(); retainedBackup = nil
        }
        backupActivity = nil
        lastFilesExportDigest = nil
        automaticBackupPending = false
        replacementTask?.cancel()
        pendingCameraLibrary = nil
        cameraAuthorizedLibrary = nil
        cameraSaves.reset()
        cameraTask?.cancel()
        setupTask?.cancel(); importTask?.cancel(); automaticBackupTask?.cancel(); automaticFolderWakeTask?.cancel()
        folderBackupWork?.cancel(); folderBackupWork = nil; fileDeletionTask?.cancel()
        fileImportReview = nil; failedFileAccess = nil
        photoPickerRequest = nil; failedPhotos = [:]; failedFiles = []
        photoProgress = nil; photoReselectionRequired = false; photoImportIssue = nil
        cloud.lock(); cloud.setLibrary(nil); textSearch.lock(); cloudPreferences = .init(); albumPreferences = [:]; albumDirectory = .init()
        generation = UUID(); unlocked = false; items = []; lastFilesMembers = nil
        status = ""; message = nil; photoImportReview = nil
        if let pendingBackup { finishBackupExport(pendingBackup, destination: nil) }
        lockTask = Task { await engine.lock(); exists = await engine.exists() }
    }
    func eraseLockedLibrary(confirmation: String) async -> Bool {
        guard !EmergencyAccess.blocked, !interrupted, confirmation == "ERASE", exists, !unlocked, !busy, !cloud.running else { return false }
        lock()
        let operationToken = beginOperation()
        defer { endOperation(operationToken) }
        let ticket = generation
        await lockTask?.value
        do {
            let id = try await engine.identifier()
            guard ticket == generation else { return false }
            try await engine.erase(expectedID: id)
            exists = false
            TemporaryFiles.clean()
            cloud.resetReceipts()
            BackupFolder.forget() // Disconnect only; never remove an external copy.
            for key in ["lastBackupDigest", "lastBackupLibraryID", "lastBackupRevision", "lastBackupMembers",
                        "lastBackupFilename", "lastBackupFolder",
                        "lastEncryptedExport", "backupReminderSnoozedUntil", "libraryNeedsBackup", RecoveryEvidenceStore.key] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            do { try await cameraInbox.discard(libraryID: id) }
            catch { message = "The library was erased, but pending camera files couldn’t be removed." }
            do { try await deviceAccess.forget(for: id) }
            catch { message = "The library was erased, but secure-code cleanup failed. " + error.localizedDescription }
            return true
        } catch {
            exists = await engine.exists()
            message = "Couldn’t finish erasing the library. " + error.localizedDescription
            return false
        }
    }
    func changed() {
        lastFilesExportDigest = nil
        if !UserDefaults.standard.bool(forKey: "libraryNeedsBackup") {
            UserDefaults.standard.set(true, forKey: "libraryNeedsBackup")
        }
        cloud.changed()
    }
    /// A successful write can finish just before the library locks. The
    /// backup is then out of date even when its UI must discard the result.
    func recordCommittedChange(in ticket: UUID) -> Bool {
        changed()
        return unlocked && generation == ticket
    }

    func refreshLibraryExtras() async {
        let ticket = generation
        do {
            let preferences = try await engine.albumPreferences()
            let directory = try await engine.albumDirectory()
            guard unlocked, ticket == generation else { return }
            albumPreferences = preferences; albumDirectory = directory
            await textSearch.load(vault: self)
        } catch { if unlocked, ticket == generation { message = error.localizedDescription } }
    }
    func duplicate(_ expected: VaultItem, generation ticket: UUID) async throws {
        guard unlocked, !busy, !interrupted, generation == ticket, expected.visible,
              expected.deletedAt == nil, items.contains(expected) else { throw VaultError.changed }
        let token = beginOperation()
        defer { endOperation(token) }
        func size(_ id: UUID?) -> Int? {
            guard let id else { return nil }
            return items.first(where: { $0.id == id })?.byteCount
        }
        let bytes = try StorageBudget.stagedPhoto(primary: expected.byteCount,
            motion: size(expected.companionID), thumbnail: size(expected.thumbnailID))
        try StoragePreflight.require(bytes: bytes)
        try Task.checkCancellation()
        let result = try await engine.duplicate(expected)
        guard recordCommittedChange(in: ticket) else { throw VaultError.locked }
        cloudPreferences = result.preferences
        items = result.items
        scheduleAutomaticBackup()
    }

    func replaceTags(id: UUID, expected: [String], tags: [String]) async -> Bool {
        let ticket = generation
        guard !busy, permitsOverview(id, generation: ticket) else { return false }
        let token = beginOperation()
        defer { endOperation(token) }
        do {
            let result = try await engine.replaceTags(id: id, expected: expected, tags: tags)
            guard result.changed else { return unlocked && generation == ticket }
            guard recordCommittedChange(in: ticket) else { return false }
            items = result.items
            scheduleAutomaticBackup()
            return true
        } catch {
            if unlocked, generation == ticket { message = error.localizedDescription }
            return false
        }
    }
    func organize(ids: Set<UUID>, albums: [String], tags: [String], mode: OrganizationMode) async -> Bool {
        await organize(ids: ids, changes: OrganizationChanges(albums: albums, tags: tags, mode: mode),
                       requireUncovered: false)
    }
    func organize(ids: Set<UUID>, changes: OrganizationChanges, requireUncovered: Bool) async -> Bool {
        guard unlocked, !busy else { return false }
        let operationToken = beginOperation(); defer { endOperation(operationToken) }; let ticket = generation
        do {
            let result = try await engine.applyOrganization(ids: ids, changes: changes, requireUncovered: requireUncovered)
            // Covered selections must dismiss identically whether or not a
            // label already applied. Only a real change needs another backup.
            guard result.changed else { return unlocked && ticket == generation }
            guard recordCommittedChange(in: ticket) else { return false }
            let preferences = try await engine.albumPreferences()
            let directory = try await engine.albumDirectory()
            guard unlocked, ticket == generation else { return false }
            items = result.items; albumPreferences = preferences; albumDirectory = directory; scheduleAutomaticBackup(); return true
        } catch { if ticket == generation { message = error.localizedDescription }; return false }
    }
    func setAlbumPreference(_ value: AlbumPreference, name: String, createOnly: Bool = false) async -> Bool {
        await changeAlbumPreferences { try await $0.setAlbumPreference(value, name: name, createOnly: createOnly) }
    }
    func changeFolder(_ change: AlbumFolderChange) async -> Bool {
        await changeAlbumPreferences { try await $0.changeFolder(change) }
    }
    func setAlbumOrder(_ names: [String]) async -> Bool {
        await changeAlbumPreferences { try await $0.setAlbumOrder(names) }
    }
    private func changeAlbumPreferences(_ change: (VaultEngine) async throws -> [String: AlbumPreference]) async -> Bool {
        guard unlocked, !busy else { return false }
        let operationToken = beginOperation(); defer { endOperation(operationToken) }; let ticket = generation
        do {
            let result = try await change(engine)
            guard recordCommittedChange(in: ticket) else { return false }
            let directory = try await engine.albumDirectory()
            guard unlocked, ticket == generation else { return false }
            albumPreferences = result; albumDirectory = directory; scheduleAutomaticBackup(); return true
        } catch { if ticket == generation { message = error.localizedDescription }; return false }
    }
    func cancelImport() { importTask?.cancel(); status = "Cancelling import…" }
    func addReviewed(_ plan: ImportReview, selected: Set<ReviewItemID>, skip: Bool, action: BackupReviewAction,
                     completion: @escaping (Result<BackupImportResult, Error>) -> Void) {
        guard unlocked, !busy else { return }
        switch action {
        case .items: guard !selected.isEmpty else { return }
        case .restoreDetails: guard skip, selected.isEmpty, plan.missingDetails != nil else { return }
        }
        let operationToken = beginOperation(); importing = true; progress = 0
        status = action == .restoreDetails ? "Restoring details…" : "Adding encrypted items…"
        let ticket = generation
        importTask = Task {
            defer { endOperation(operationToken); importing = false; importCount = ""; importTask = nil }
            do {
                let result: BackupImportResult
                try StoragePreflight.require(bytes: plan.additionalBytes(for: selected))
                switch action {
                case .items: result = try await engine.importReview(plan, selected: selected, skipDuplicates: skip)
                case .restoreDetails: result = try await engine.restoreMissingDetails(plan)
                }
                guard recordCommittedChange(in: ticket) else { return }
                let policies = try await engine.cloudPreferences()
                let preferences = try await engine.albumPreferences()
                let directory = try await engine.albumDirectory()
                guard unlocked, ticket == generation else { return }
                items = result.items
                cloudPreferences = policies
                albumPreferences = preferences; albumDirectory = directory
                if action == .restoreDetails, let details = plan.missingDetails {
                    status = details.restoredSummary
                } else {
                    status = "Added \(result.added) items. Left out \(result.skipped)."
                }
                completion(.success(result)); scheduleAutomaticBackup()
            } catch {
                if ticket == generation {
                    status = ""
                    completion(.failure(error))
                }
            }
        }
    }
    /// No Photos permissions are requested here. The picker must be shown
    /// by the user's tap if none of the pending sources can still be fetched.
    func photoPickerForRetry(_ selectedBatch: UUID? = nil) -> UUID? {
        guard unlocked, !busy, let batch = photoProgress else { return nil }
        // A generic retry belongs to Files first. The Photos row explicitly
        // identifies its batch and must never discard or consume a Files retry.
        if let selectedBatch {
            guard selectedBatch == batch.id else { return nil }
        } else if !failedFiles.isEmpty { return nil }
        let remaining = batch.remaining
        let retained = remaining.compactMap { failedPhotos[$0.id]?.pick }
        if retained.contains(where: Self.canReadPickerCopy) { return nil }
        let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard access == .limited || access == .authorized else { return batch.id }
        let ids = remaining.compactMap(\.assetID) + retained.compactMap(\.itemIdentifier)
        return MediaBridge.selectedAssets(ids).isEmpty ? batch.id : nil
    }

    func retryImports() {
        guard unlocked, !busy else { return }
        if !failedFiles.isEmpty { let values = failedFiles; importFiles(values) }
        else if let batch = photoProgress { continuePhotoImport(id: batch.id) }
    }
    private func importStopped(_ error: Error) -> Bool {
        Task.isCancelled || (error as NSError).domain == NSCocoaErrorDomain && (error as NSError).code == NSFileWriteOutOfSpaceError
    }
    func importFiles(_ selections: [URL], receivedCopies: Bool = false, completion: ((Set<URL>) -> Void)? = nil) {
        guard unlocked, !busy, !selections.isEmpty else { return }
        let access = ImportAccess(selections, parent: failedFileAccess)
        fileImportReview = nil; failedFileAccess = nil
        let operationToken = beginOperation(); importing = true; progress = 0; let ticket = generation
        failedFiles = []
        importTask = Task {
            var committed = Set<URL>()
            defer { completion?(committed) }
            let urls: [URL]
            do {
                status = "Reading selected files…"
                let worker = Task.detached { try ImportFileList.expand(selections) }
                urls = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            } catch {
                endOperation(operationToken); importing = false; importCount = ""; importTask = nil
                if ticket == generation {
                    message = error.localizedDescription
                }
                return
            }
            var originals: [ImportedFileOriginal] = []
            var failures: [URL] = []
            var errors: [String] = []
            var latestItems = items
            var knownIDs = Set(items.map(\.id))
            var lastPublication = -Double.infinity
            for (position, url) in urls.enumerated() {
                guard ticket == generation, !Task.isCancelled else { failures += urls.dropFirst(position); break }
                importCount = "\(position + 1) of \(urls.count)"
                status = "Importing \(importCount)…"
                do {
                    let bytes = Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                    guard bytes <= VaultLimits.fileBytes else { throw VaultError.limit }
                    try StoragePreflight.require(bytes: bytes * 3)
                    let snapshot = try TemporaryFiles.fresh(extension: url.pathExtension)
                    defer { try? FileManager.default.removeItem(at: snapshot) }
                    let worker = Task.detached { try OriginalFiles.snapshot(url, to: snapshot) }
                    let digest = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                    let type = UTType(filenameExtension: url.pathExtension)?.identifier ?? UTType.data.identifier
                    let details = await MediaBridge.metadata(snapshot, type: type)
                    let thumb = await MediaBridge.thumbnail(snapshot, type: type)
                    try Task.checkCancellation()
                    guard ticket == generation else { break }
                    let result = try await engine.add(file: snapshot, name: url.lastPathComponent, contentType: type, details: details, thumbnail: thumb)
                    changed()
                    guard ticket == generation else { break }
                    if let added = result.first(where: { $0.visible && !knownIDs.contains($0.id) }) {
                        originals.append(.init(vaultID: added.id, url: url, digest: digest))
                        committed.insert(url)
                        knownIDs.insert(added.id)
                    }
                    latestItems = result
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastPublication >= 0.25 {
                        items = result; lastPublication = now
                    }
                } catch {
                    failures.append(url); errors.append(url.lastPathComponent + ": " + error.localizedDescription)
                    if importStopped(error) { failures += urls.dropFirst(position + 1); break }
                }
                progress = Double(position + 1) / Double(max(urls.count, 1))
            }
            endOperation(operationToken); importing = false; importCount = ""; importTask = nil
            guard ticket == generation, unlocked else { return }
            items = latestItems
            failedFiles = failures
            failedFileAccess = failures.isEmpty ? nil : access
            status = "Imported \(originals.count) of \(urls.count). Originals stay where they are."
            if !receivedCopies { fileImportReview = FileImportReview(imported: originals.count, requested: urls.count, originals: originals, access: access,
                detail: urls.isEmpty ? "No regular files were found. Hidden files, links, and app packages are skipped." : errors.prefix(3).joined(separator: "\n")) }
            else { failedFiles = []; failedFileAccess = nil }
            if !originals.isEmpty { scheduleAutomaticBackup() }
        }
    }
    func trashImportedFiles(_ review: FileImportReview) {
        guard unlocked, !busy, fileImportReview?.id == review.id, !review.originals.isEmpty else { return }
        let operationToken = beginOperation(); let ticket = generation; let engine = engine
        let worker = Task.detached(priority: .userInitiated) {
            var result = FileTrashResult()
            do {
                try await engine.verifyImportedCopies(review.originals.map(\.vaultID), allowEmptyDocuments: true)
                for original in review.originals {
                    try Task.checkCancellation()
                    do { try OriginalFiles.trash(original); result.removed.insert(original.vaultID) }
                    catch {
                        if Task.isCancelled { throw CancellationError() }
                        result.errors.append(original.url.lastPathComponent + ": " + error.localizedDescription)
                    }
                }
            } catch { result.errors.append(error.localizedDescription) }
            // Retain the source scopes until all coordinated operations have finished.
            withExtendedLifetime(review.access) {}
            return result
        }
        fileDeletionTask = worker
        Task {
            let result = await worker.value
            endOperation(operationToken); fileDeletionTask = nil
            guard ticket == generation, unlocked else { return }
            let remaining = review.originals.filter { !result.removed.contains($0.vaultID) }
            status = "\(result.removed.count) originals moved to Trash. Vault copies remain."
            if remaining.isEmpty { fileImportReview = nil }
            else {
                fileImportReview = FileImportReview(imported: review.imported, requested: review.requested,
                    originals: remaining, access: review.access,
                    detail: status + " \(remaining.count) kept. " + result.errors.prefix(3).joined(separator: "\n"))
            }
        }
    }
    /// Only a fresh code entry grants this session access. Neither foreground
    /// notifications nor a setup or recovery session confer that permission.
    func retryCameraSaves() {
        guard let id = cameraAuthorizedLibrary, unlocked, !interrupted, !EmergencyAccess.blocked else { return }
        if message == Self.cameraRetryMessage { message = nil }
        guard cameraInbox.hasPending(libraryID: id) else {
            pendingCameraLibrary = nil
            if cameraTask == nil { cameraSaves.settle() }
            return
        }
        pendingCameraLibrary = id
        if cameraTask == nil { cameraSaves.begin() }
        receiveCameraIfReady()
    }

    private func receiveCameraIfReady() {
        guard let id = pendingCameraLibrary, cameraAuthorizedLibrary == id,
              unlocked, !busy, !interrupted, !EmergencyAccess.blocked,
              cameraTask == nil, photoImportReview == nil, fileImportReview == nil else { return }
        pendingCameraLibrary = nil
        guard cameraInbox.hasPending(libraryID: id) else { cameraSaves.settle(); return }
        let ticket = generation, token = beginOperation()
        cameraSaves.begin()
        status = "Saving camera captures…"
        cameraTask = Task {
            defer {
                cameraTask = nil
                endOperation(token)
            }
            var incomplete = false
            do {
                _ = try await cameraInbox.importPending(into: engine, libraryID: id,
                                                        waitForLiveCapture: false) { [weak self] progress in
                    guard let self, self.generation == ticket, self.unlocked else { return }
                    self.cameraSaves.update(progress)
                }
            } catch { incomplete = true }
            // A previous capture may already have committed when a later one
            // failed. Refresh the checked items and both providers' exclusions.
            guard ticket == generation, unlocked, !Task.isCancelled else { return }
            do {
                let saved = try await engine.currentItems()
                let preferences = try await engine.cloudPreferences()
                guard ticket == generation, unlocked, !Task.isCancelled else { return }
                if items != saved || cloudPreferences != preferences {
                    changed()
                    cloudPreferences = preferences
                    items = saved
                    scheduleAutomaticBackup()
                }
            } catch { incomplete = true }
            guard ticket == generation, unlocked, !Task.isCancelled else { return }
            status = ""
            cameraSaves.settle(incomplete: incomplete, waiting: cameraSaves.progress.waiting > 0 && cameraInbox.hasPending(libraryID: id))
            if incomplete, message == nil { message = Self.cameraRetryMessage }
        }
    }

    enum PhotoImportIssue: Equatable {
        case unavailable
        case unreadable(PhotoImportRecovery)
    }

    private static func canReadPickerCopy(_ pick: PhotosPickerItem) -> Bool {
        // A Live Photo needs PhotoKit access to the still and motion together.
        !pick.supportedContentTypes.contains { $0.conforms(to: .livePhoto) }
    }

    /// The caller rechecks the authenticated session before showing either
    /// progress or a recovery choice. Neither is restored on the calculator.
    private func loadPhotoProgress() async -> (batch: PhotoImportQueue?, issue: PhotoImportIssue?) {
        do {
            guard let progress = try await engine.photoImportStatus(acknowledge: false) else { return (nil, nil) }
            let batch = progress.queue
            // Invalidate any earlier backup before acknowledging a recovered
            // commit. This must hold even when interrupted a second time.
            if batch.completed == batch.total {
                changed()
                try await engine.finishPhotoImport(batch.id)
                return (nil, nil)
            }
            if progress.recoveredCommit {
                changed()
                _ = try await engine.pendingPhotoImport()
            }
            return (batch, nil)
        } catch {
            if let recovery = try? await engine.unreadablePhotoImport() {
                // The last save may have finished before progress was lost.
                changed()
                return (nil, .unreadable(recovery))
            }
            return (nil, .unavailable)
        }
    }

    private func showPhotoProgress(_ batch: PhotoImportQueue?, needsPicker: Bool? = nil, issue: PhotoImportIssue? = nil) {
        photoProgress = batch
        photoImportIssue = issue
        if let batch, batch.remaining.contains(where: { slot in
            failedPhotos[slot.id].map { Self.canReadPickerCopy($0.pick) } == true
        }) {
            photoReselectionRequired = false
        } else if let needsPicker {
            photoReselectionRequired = needsPicker
        } else if let batch {
            // Never fetch photos or prompt during unlock. Recheck actual asset
            // availability on tap, including when access is limited.
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            photoReselectionRequired = (access != .limited && access != .authorized) ||
                !batch.remaining.contains(where: { $0.assetID != nil })
        } else {
            photoReselectionRequired = false
        }
    }

    /// The actor must match the exact unreadable record again when confirmed.
    func resolvePhotoImportIssue(_ issue: PhotoImportIssue, setAside: Bool = false) {
        guard unlocked, !busy, !interrupted, issue == photoImportIssue else { return }
        if setAside, issue == .unavailable { return }
        let token = beginOperation(), ticket = generation
        importTask = Task {
            defer { endOperation(token); importTask = nil }
            guard ticket == generation, !Task.isCancelled else { return }
            var couldNotSetAside = false
            if setAside, case let .unreadable(receipt) = issue {
                do { try await engine.setAsidePhotoImport(receipt) }
                catch { couldNotSetAside = true }
            }
            guard ticket == generation, unlocked, !Task.isCancelled else { return }
            let pending = await loadPhotoProgress()
            guard ticket == generation, unlocked, !Task.isCancelled else { return }
            failedPhotos.removeAll()
            showPhotoProgress(pending.batch, issue: pending.issue)
            if couldNotSetAside {
                message = "The selection couldn’t be set aside. Your saved copies are unchanged."
            } else if pending.issue != nil {
                message = "The unfinished selection still can’t be read. Your saved copies are in Library."
            }
        }
    }

    func stopPhotoImport(id: UUID) {
        guard unlocked, !busy, photoProgress?.id == id else { return }
        let token = beginOperation(), ticket = generation
        importTask = Task {
            defer { endOperation(token); importTask = nil }
            guard ticket == generation, !Task.isCancelled else { return }
            do {
                try await engine.finishPhotoImport(id)
                guard ticket == generation else { return }
                failedPhotos = [:]
                showPhotoProgress(nil)
            } catch {
                if ticket == generation { message = error.localizedDescription }
            }
        }
    }

    // Another operation may already own the library by the time the Add sheet
    // closes. Never interrupt that operation or send a retry to a newer batch.
    func beginPhotoPicker(session: UUID, retry: UUID? = nil) -> UUID? {
        guard session == generation, unlocked, !interrupted, !EmergencyAccess.blocked,
              !awaitingPhotoPicker, photoImportIssue == nil else { return nil }
        if let retry, retry != photoProgress?.id { return nil }
        let request = PhotoPickerRequest(session: session, batch: photoProgress?.id, addingNew: retry == nil)
        photoPickerRequest = request
        return request.id
    }

    func pickedPhotos(_ picks: [PhotosPickerItem], for id: UUID) {
        guard !picks.isEmpty, photoPickerRequest?.id == id, photoPickerRequest?.picks.isEmpty == true else { return }
        photoPickerRequest?.picks = picks
        receivePhotosIfReady()
    }

    func photoPickerDismissed(_ id: UUID) {
        guard photoPickerRequest?.id == id else { return }
        // A cancelled picker releases automatic work. Keep just its request
        // identity for a result delivered after dismissal, until the next pick.
        photoPickerRequest?.presented = false
        receivePhotosIfReady()
        resumeAutomaticBackup()
    }

    private func receivePhotosIfReady() {
        guard let request = photoPickerRequest, !request.presented, !request.picks.isEmpty,
              !busy, photoImportReview == nil, fileImportReview == nil else { return }
        photoPickerRequest = nil
        guard request.session == generation, unlocked, !interrupted, !EmergencyAccess.blocked else { return }
        guard request.batch == photoProgress?.id else {
            message = "The unfinished import changed. Choose the photos again."
            return
        }
        importPhotos(request.picks, addingNew: request.addingNew)
    }

    func importPhotos(_ selections: [PhotosPickerItem], addingNew: Bool = false) {
        guard !selections.isEmpty else { return }
        guard photoImportIssue == nil else {
            if unlocked { message = "Check the unfinished import in Library before selecting more photos." }
            return
        }
        runPhotoImport(selections, resuming: photoProgress, addingNew: addingNew)
    }

    func continuePhotoImport(id: UUID) {
        guard let batch = photoProgress, batch.id == id else { return }
        runPhotoImport([], resuming: batch)
    }

    /// A new identifier may stand in for an unidentified slot only after all
    /// direct matches, including unidentified picks. Keep picker order within
    /// each group and the original indices for any per-item error.
    static func photoRetryOrder(_ identifiers: [String?], remaining: [PhotoImportQueue.Slot]) -> [Int] {
        guard remaining.contains(where: { $0.assetID == nil }) else { return Array(identifiers.indices) }
        let expected = Set(remaining.compactMap(\.assetID))
        var direct = [Int]()
        var substitutes = [Int]()
        for (index, id) in identifiers.enumerated() {
            if let id, !id.isEmpty, !expected.contains(id) { substitutes.append(index) }
            else { direct.append(index) }
        }
        return direct + substitutes
    }

    private func runPhotoImport(_ selections: [PhotosPickerItem], resuming previous: PhotoImportQueue?,
                                addingNew: Bool = false) {
        guard unlocked, !busy, !interrupted, !selections.isEmpty || previous != nil else { return }
        let token = beginOperation(), ticket = generation
        importing = true; progress = 0; photoImportReview = nil
        // Retry Files remains available, with its security scope, until its
        // own selections are resolved or the library locks.
        importTask = Task {
            defer { endOperation(token); importing = false; importCount = ""; importTask = nil }
            let batch: PhotoImportQueue
            do {
                guard ticket == generation, unlocked, !Task.isCancelled else { return }
                if let previous, addingNew {
                    batch = try await engine.extendPhotoImport(previous.id, with: selections.map(\.itemIdentifier))
                } else if let previous {
                    guard let current = try await engine.pendingPhotoImport(), current.id == previous.id
                    else { throw VaultError.changed }
                    batch = current
                } else {
                    // Save the selection before even the first permission prompt.
                    batch = try await engine.startPhotoImport(selections.map(\.itemIdentifier))
                }
            } catch {
                guard ticket == generation, unlocked else { return }
                let pending = await loadPhotoProgress()
                guard ticket == generation, unlocked else { return }
                showPhotoProgress(pending.batch, issue: pending.issue)
                if !Task.isCancelled { message = error.localizedDescription }
                return
            }
            guard ticket == generation, unlocked else { return }
            if previous == nil || addingNew { await requestPhotoAccessIfNeeded(.readWrite) }
            guard ticket == generation, unlocked else { return }
            let remaining = batch.remaining
            let retryIDs = remaining.compactMap { failedPhotos[$0.id]?.pick.itemIdentifier }
            let ids = Array(Set(remaining.compactMap(\.assetID) + selections.compactMap(\.itemIdentifier) + retryIDs))
            let permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            let assets = permission == .authorized || permission == .limited ? MediaBridge.selectedAssets(ids) : [:]
            let picks: [PhotosPickerItem]
            var retainedSlots: [PhotoImportQueue.Slot] = []
            if selections.isEmpty {
                // Never turn an identifier alone into a new picker permission.
                var available: [PhotosPickerItem] = []
                for slot in remaining {
                    if let value = failedPhotos[slot.id] { available.append(value.pick) }
                    else if let id = slot.assetID, assets[id] != nil { available.append(PhotosPickerItem(itemIdentifier: id)) }
                    else { continue }
                    retainedSlots.append(slot)
                }
                picks = available
            } else { picks = selections }
            // + may contain both new items and known pending IDs. New photos
            // without IDs must never take an earlier unidentified item's place.
            let prior = previous?.remaining ?? []
            let adding = addingNew && previous != nil
            let assignments = adding ? batch.match(picks.map(\.itemIdentifier),
                excluding: Set(prior.filter { $0.assetID == nil }.map(\.id))) : []
            let reselecting = previous != nil && !adding && !selections.isEmpty
            let positions = reselecting
                ? Self.photoRetryOrder(picks.map(\.itemIdentifier), remaining: remaining)
                : Array(picks.indices)
            var claimed = Set<UUID>()
            var consumed = Set<UUID>()
            var discarded = Set<UUID>()
            var seen = Set<String>()
            var originals: [ImportedOriginal] = []
            var retainedReasons: [PhotoOriginalRetentionReason] = []
            var errors: [String] = []
            var latestItems = items
            var lastPublication = -Double.infinity
            var attempted = 0
            var unmatched = 0
            var requested = remaining.count
            for position in positions {
                guard ticket == generation, !Task.isCancelled else { break }
                let selection = picks[position]
                let slot: PhotoImportQueue.Slot
                if previous == nil { slot = remaining[position] }
                else if selections.isEmpty { slot = retainedSlots[position] }
                else if adding {
                    guard let assigned = assignments[position] else { continue }
                    slot = assigned
                }
                else {
                    if let id = selection.itemIdentifier, !id.isEmpty, !seen.insert(id).inserted { continue }
                    // Re-evaluate after each result. A duplicate anonymous pick must
                    // not consume the slot needed by a later, genuinely missing item.
                    guard let match = batch.match([selection.itemIdentifier], excluding: claimed).first ?? nil else {
                        if !batch.alreadySaved(assetID: selection.itemIdentifier) { unmatched += 1 }
                        continue
                    }
                    slot = match
                }
                // An automatic retry is bound to the token's own slot. A
                // fresh anonymous re-selection cannot prove that identity.
                let boundPick = adding || (selections.isEmpty && failedPhotos[slot.id]?.original == true)
                attempted += 1
                importCount = "\(min(batch.total, batch.completed + attempted)) of \(batch.total)"
                guard ticket == generation, !Task.isCancelled else { break }
                status = "Importing \(importCount)…"
                var prepared = false
                do {
                    #if DEBUG && targetEnvironment(simulator)
                    // Give XCUITest a deterministic chance to terminate the real
                    // process after a successful commit, before reading item two.
                    if selections.isEmpty, remaining.count == 3, attempted == 2, consumed.count == 1,
                       ProcessInfo.processInfo.environment["CALC84_PAUSE_SECOND_PHOTO"] == "1" {
                        try await Task.sleep(for: .seconds(90))
                        guard ticket == generation else { break }
                    }
                    #endif
                    let media = try await MediaBridge.prepare(selection, asset: selection.itemIdentifier.flatMap { assets[$0] })
                    prepared = true
                    defer { media.clean() }
                    try Task.checkCancellation()
                    guard ticket == generation else { break }
                    func stagedBytes(_ file: URL) throws -> Int {
                        guard let count = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, count > 0
                        else { throw CocoaError(.fileReadCorruptFile) }
                        return count
                    }
                    let remainingBytes = try StorageBudget.stagedPhoto(primary: stagedBytes(media.url),
                        motion: media.companion.map(stagedBytes), thumbnail: media.thumbnail?.count)
                    try StoragePreflight.require(bytes: remainingBytes)
                    let result = try await engine.addPhoto(slot, batchID: batch.id, file: media.url, name: media.name,
                        contentType: media.type, details: media.details, companion: media.companion,
                        companionType: media.companion == nil ? nil : "com.apple.quicktime-movie",
                        thumbnail: media.thumbnail, reselected: previous != nil,
                        originalPickerToken: boundPick, sourceDigests: media.sourceDigests)
                    if consumed.isEmpty { changed() }
                    consumed.insert(slot.id)
                    guard ticket == generation else { return }
                    failedPhotos[slot.id] = nil
                    if let original = media.original {
                        // A substitute can be copied, but even an automatic retry
                        // cannot prove it was the originally selected asset.
                        if slot.assetID == original.identifier {
                            originals.append(ImportedOriginal(vaultID: slot.id, source: original))
                        } else { retainedReasons.append(.copyUnavailable) }
                    } else { retainedReasons.append(media.retentionReason ?? .sourceUnavailable) }
                    latestItems = result
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastPublication >= 0.25 {
                        items = result; lastPublication = now
                    }
                } catch PhotoReselectionError.alreadySaved {
                    guard ticket == generation else { return }
                    // A retained picker token could be a repeated selection.
                    // Drop it on rejection, even if a previous read failed.
                    failedPhotos[slot.id] = nil
                    if slot.isAdditional && (slot.assetID != nil || boundPick) { discarded.insert(slot.id) }
                    attempted -= 1
                    continue
                } catch {
                    guard ticket == generation else { return }
                    let unavailable = selection.itemIdentifier.flatMap { assets[$0] } == nil
                    let expired = selections.isEmpty && !prepared && unavailable && !importStopped(error)
                    failedPhotos[slot.id] = expired ? nil : (selection, boundPick)
                    if !Task.isCancelled { errors.append("Item \(position + 1): " + error.localizedDescription) }
                    if importStopped(error) { break }
                }
                // Preserve a failed pick's slot until the next retry. A confirmed
                // duplicate took the continue above and leaves the slot free.
                if reselecting { claimed.insert(slot.id) }
                progress = Double(batch.completed + consumed.count) / Double(batch.total)
            }
            guard ticket == generation, unlocked else { return }
            items = latestItems
            // Preserve short-lived picker access only while this session is valid.
            if previous == nil || adding {
                for (index, selection) in selections.enumerated() {
                    guard let slot = adding ? assignments[index] : remaining[index],
                          !consumed.contains(slot.id), !discarded.contains(slot.id) else { continue }
                    failedPhotos[slot.id] = (selection, true)
                }
            }
            do {
                if consumed.count + discarded.count == remaining.count {
                    try await engine.finishPhotoImport(batch.id)
                    guard ticket == generation else { return }
                    failedPhotos = [:]
                    showPhotoProgress(nil)
                } else {
                    let current = try await engine.pendingPhotoImport()
                    guard ticket == generation, let current, current.id == batch.id else { return }
                    let needsPicker = current.remaining.allSatisfy { slot in
                        let identifier = failedPhotos[slot.id]?.pick.itemIdentifier ?? slot.assetID
                        return identifier.flatMap { assets[$0] } == nil
                    }
                    showPhotoProgress(current, needsPicker: needsPicker)
                }
            } catch {
                guard ticket == generation else { return }
                // A committed copy can outlive a failed progress write. Never
                // show the pre-import count as though those saves had failed.
                let pending = await loadPhotoProgress()
                guard ticket == generation, unlocked else { return }
                showPhotoProgress(pending.batch, issue: pending.issue)
                errors.append(error.localizedDescription)
            }
            if previous != nil { requested = min(requested, attempted) }
            // Returning from a picker with the wrong originals should not
            // silently drop that choice or assign it to an unrelated slot.
            guard requested > 0 || !errors.isEmpty else {
                if !selections.isEmpty, !Task.isCancelled {
                    message = unmatched > 0
                        ? "No items matched. Choose the remaining originals, or tap + to add different photos or videos."
                        : "Those items were already saved. Choose the remaining photos or videos."
                } else if !picks.isEmpty, !Task.isCancelled {
                    message = "Those items were already saved. Tap + to add different photos or stop this import."
                }
                return
            }
            if unmatched > 0 {
                requested += unmatched
                errors.append("Some items didn’t match the unfinished import. Tap + to add them separately.")
            }
            status = "Imported \(consumed.count) of \(requested). Originals remain in Photos."
            // Deletion approval is never reconstructed for a previous session.
            photoImportReview = PhotoImportReview(imported: consumed.count, requested: requested, originals: originals,
                retainedReasons: retainedReasons,
                importError: errors.isEmpty ? nil : errors.prefix(3).joined(separator: "\n"))
            if !consumed.isEmpty { scheduleAutomaticBackup() }
        }
    }

    /// Recheck the committed vault copies and exact source assets only after the
    /// user's explicit choice. PhotoKit supplies the final system confirmation.
    func deleteImportedOriginals(_ review: PhotoImportReview) async -> String? {
        guard unlocked, !busy, let current = photoImportReview, current.id == review.id, !current.originals.isEmpty else { return "Unlock the library and try again." }
        let requireBackup = UserDefaults.standard.bool(forKey: PhotoBackupProof.preference)
        let operationToken = beginOperation(); let ticket = generation
        defer { endOperation(operationToken) }
        do {
            status = "Checking imported copies…"
            try await engine.verifyImportedCopies(current.originals.map(\.vaultID))
            guard ticket == generation, unlocked else { return nil }
            guard photoImportReview?.id == current.id else { return "Review the imported items again." }
            if requireBackup || UserDefaults.standard.bool(forKey: PhotoBackupProof.preference) {
                cloud.refresh()
                guard checkedDestination(for: current) != nil else {
                    return "Back up and check these items in a connected cloud account first. Originals remain in Photos."
                }
            }
            let assets = try MediaBridge.originalsForDeletion(current.originals.map(\.source))
            guard ticket == generation, unlocked else { return nil }
            status = "Confirm deletion in Photos."
            let libraryID = try await engine.identifier()
            guard ticket == generation, unlocked, photoImportReview?.id == current.id else { return nil }
            do {
                try await PHPhotoLibrary.shared().performChanges { @Sendable in
                    PHAssetChangeRequest.deleteAssets(assets as NSArray)
                }
            } catch {
                if ticket != generation, !EmergencyAccess.blocked {
                    interruptedDeletion = libraryID
                }
                throw error
            }
            guard ticket == generation else { return nil }
            photoImportReview = nil
            status = "Imported originals deleted from Photos. Check Photos → Recently Deleted; your vault copies remain."
            return nil
        } catch {
            guard ticket == generation else { return nil }
            return "Deletion wasn’t completed. Your vault copies are unchanged. " + error.localizedDescription
        }
    }
    func update(_ item: VaultItem, favorite: Bool? = nil, album: String? = nil, deleted: Bool? = nil, permanently: Bool = false) {
        guard unlocked, !busy else { return }
        let operationToken = beginOperation(); let ticket = generation
        Task {
            do {
                let result: [VaultItem]
                if permanently { result = try await engine.remove(id: item.id) }
                else { result = try await engine.update(id: item.id, favorite: favorite, album: album, deleted: deleted) }
                changed()
                if ticket == generation {
                    items = result
                    let current = Set(result.filter(\.visible).map(\.id))
                    for provider in CloudProvider.allCases {
                        cloudPreferences[provider].selected.formIntersection(current)
                        cloudPreferences[provider].blocked.formIntersection(current)
                    }
                }
            } catch { if ticket == generation { message = error.localizedDescription } }
            endOperation(operationToken)
            if ticket == generation { scheduleAutomaticBackup() }
        }
    }
    @discardableResult
    func setPreviewHidden(_ ids: Set<UUID>, enabled: Bool) async -> Bool {
        guard unlocked, !busy, !ids.isEmpty else { return false }
        let token = beginOperation(), ticket = generation
        defer { endOperation(token) }
        do {
            let result = try await engine.setPreviewHidden(ids: ids, enabled: enabled)
            guard recordCommittedChange(in: ticket) else { return false }
            if enabled { endPreviewAccess() }
            items = result
            textSearch.prune(items: result)
            scheduleAutomaticBackup()
            return true
        } catch { if generation == ticket { message = error.localizedDescription }; return false }
    }

    @discardableResult
    func setDeletionProtection(_ ids: Set<UUID>, enabled: Bool) async -> Bool {
        guard unlocked, !busy, !ids.isEmpty else { return false }
        let token = beginOperation(), ticket = generation
        defer { endOperation(token) }
        do {
            let result = try await engine.setDeletionProtection(ids: ids, enabled: enabled)
            guard recordCommittedChange(in: ticket) else { return false }
            items = result
            scheduleAutomaticBackup()
            return true
        } catch { if generation == ticket { message = error.localizedDescription }; return false }
    }
    @discardableResult
    func setCloudLock(_ ids: Set<UUID>, enabled: Bool) async -> Bool {
        guard unlocked, !busy, !ids.isEmpty else { return false }
        let token = beginOperation(), ticket = generation
        defer { endOperation(token) }
        do {
            let updated = try await engine.setCloudLock(ids: ids, enabled: enabled)
            guard recordCommittedChange(in: ticket) else { return false }
            cloudPreferences = updated
            scheduleAutomaticBackup()
            return true
        } catch {
            if ticket == generation { message = error.localizedDescription }
            return false
        }
    }
    func saveCloudPolicy(_ policy: CloudBackupPolicy, provider: CloudProvider) async -> Bool {
        guard unlocked, !busy else { return false }
        let operationToken = beginOperation(); let ticket = generation
        defer { endOperation(operationToken) }
        do {
            try await engine.setCloudPolicy(policy, provider: provider)
            guard recordCommittedChange(in: ticket) else { return false }
            cloudPreferences[provider] = policy; scheduleAutomaticBackup()
            return true
        } catch { if ticket == generation { message = error.localizedDescription }; return false }
    }
    func scheduleAutomaticBackup() {
        automaticFolderWakeTask?.cancel()
        automaticBackupPending = true
        resumeAutomaticBackup()
    }
    private var allowsOptionalWork: Bool {
        LibraryEfficiency.allowsOptionalWork(active: UIApplication.shared.applicationState == .active,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermallyLimited: ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical)
    }
    private var readyForAutomaticBackup: Bool {
        unlocked && !busy && !awaitingPhotoPicker && photoImportReview == nil && fileImportReview == nil && allowsOptionalWork
    }
    private func resumeAutomaticBackup() {
        guard automaticBackupPending else { return }
        automaticBackupTask?.cancel()
        guard readyForAutomaticBackup else { return }
        let ticket = generation
        automaticBackupTask = Task {
            do {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                try Task.checkCancellation()
                guard readyForAutomaticBackup, ticket == generation else { return }
                automaticBackupPending = false
                if UserDefaults.standard.bool(forKey: "automaticFolderBackup"),
                   UserDefaults.standard.bool(forKey: "libraryNeedsBackup"), BackupFolder.configured { await backup(automatic: true) }
                try Task.checkCancellation()
                if ticket == generation, readyForAutomaticBackup {
                    cloud.refresh(); cloud.backup(vault: self, automaticOnly: true)
                } else if unlocked, ticket == generation {
                    automaticBackupPending = true
                }
            } catch {
                // An interruption defers work; a privacy lock discards the request.
                if unlocked, ticket == generation { automaticBackupPending = true }
            }
        }
    }
    private func wakeAutomaticFolderBackup(after delay: TimeInterval) {
        automaticFolderWakeTask?.cancel()
        let ticket = generation
        automaticFolderWakeTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(max(1, delay) * 1_000_000_000)) }
            catch { return }
            guard let self, self.unlocked, self.generation == ticket else { return }
            self.scheduleAutomaticBackup()
        }
    }
    func finishCloudRestore(_ archive: URL, recovery: String, newRecovery: String, code: String) async throws {
        guard !EmergencyAccess.blocked, !interrupted else { throw VaultError.locked }
        guard !exists, VaultCode.valid(code) else { throw VaultError.exists }
        let ticket = generation
        let result = try await engine.initializeFromBackups([.init(url: archive, recovery: recovery)], recovery: newRecovery)
        exists = await engine.exists()
        guard ticket == generation, !Task.isCancelled else { await engine.lock(); throw CancellationError() }
        do { try await deviceAccess.enroll(code: code, credential: engine.credential()) }
        catch { await engine.lock(); throw error }
        guard ticket == generation, !Task.isCancelled else { await engine.lock(); throw CancellationError() }
        let preferences = try await engine.cloudPreferences()
        let libraryIdentifier = try await engine.identifier()
        guard ticket == generation, !Task.isCancelled else { await engine.lock(); throw CancellationError() }
        cloudPreferences = preferences; items = result; cloud.setLibrary(libraryIdentifier); unlocked = true; changed()
    }
    @discardableResult
    func updateMany(_ chosen: [VaultItem], album: String? = nil, deleted: Bool? = nil, permanently: Bool = false) async -> Bool {
        guard unlocked, !busy, !chosen.isEmpty else { return false }
        let operationToken = beginOperation(); let ticket = generation
        defer { endOperation(operationToken) }
        do {
            let result = try await engine.updateMany(ids: Set(chosen.map(\.id)), album: album, deleted: deleted, permanently: permanently)
            changed()
            guard ticket == generation, unlocked else { return false }
            items = result
            let current = Set(result.filter(\.visible).map(\.id))
            for provider in CloudProvider.allCases {
                cloudPreferences[provider].selected.formIntersection(current)
                cloudPreferences[provider].blocked.formIntersection(current)
            }
            scheduleAutomaticBackup()
            return true
        } catch {
            if ticket == generation { message = error.localizedDescription }
            return false
        }
    }
    func startBackupForFiles(password: String? = nil) {
        guard unlocked, !interrupted, !busy, backupPreparation == nil else { return }
        let ticket = generation
        backupPreparation = Task {
            defer { backupPreparation = nil }
            guard ticket == generation, !Task.isCancelled else { return }
            _ = await prepareBackupForFiles(password: password)
        }
    }

    func startFolderBackup() {
        guard unlocked, !busy, manualBackupTask == nil else { return }
        manualBackupTask = Task {
            defer { manualBackupTask = nil }
            await backup()
        }
    }

    var canCancelBackup: Bool {
        pendingBackup != nil || (backupActivity?.running == true && backupActivity?.cancellable == true)
    }

    func cancelBackup() {
        guard canCancelBackup else { return }
        manualRun?.cancel()
        if let pendingBackup {
            backupActivity?.cancelling = true
            finishBackupExport(pendingBackup, destination: nil)
            return
        }
        backupActivity?.cancelling = true
        backupActivity?.progress = nil
        backupActivity?.title = "Cancelling…"
        backupPreparation?.cancel(); backupVerification?.cancel(); manualBackupTask?.cancel(); backupCheck?.cancel()
        automaticBackupTask?.cancel(); folderBackupWork?.cancel()
    }

    private func finishBackupActivity(_ token: UUID, title: String, error: String? = nil) {
        guard backupActivity?.id == token else { return }
        backupActivity?.title = title
        backupActivity?.running = false
        backupActivity?.acceptsProgress = false
        backupActivity?.error = error
        status = title
    }

    // Publish one consistent activity value per event instead of separately
    // invalidating every observer for the counter, title and background hint.
    private func publishProgress(_ value: BackupProgress, token: UUID, generation ticket: UUID,
                                 hint: String? = nil) {
        guard generation == ticket, var activity = backupActivity, activity.id == token,
              activity.running, activity.acceptsProgress, !activity.cancelling else { return }
        if let previous = activity.progress {
            guard value.stage.rawValue > previous.stage.rawValue ||
                (value.stage == previous.stage && value.completed >= previous.completed) else { return }
            if previous == value && (hint == nil || hint == activity.continuationHint) { return }
        }
        activity.progress = value
        if let hint { activity.continuationHint = hint }
        switch value.stage {
        case .copyingSnapshot: activity.title = "Copying encrypted snapshot"
        case .checkingItems: activity.title = "Checking items"
        case .preparingArchive: activity.title = "Preparing backup"
        case .writingArchive: activity.title = "Creating backup"
        case .checkingArchive: activity.title = "Checking backup"
        case .savingCopy: activity.title = "Saving encrypted copy"
        case .checkingSavedCopy: activity.title = "Checking saved copy"
        }
        backupActivity = activity
    }

    private func backupProgressHandler(_ token: UUID, generation ticket: UUID) -> @Sendable (BackupProgress) -> Void {
        { [weak self] value in
            Task { @MainActor in
                self?.publishProgress(value, token: token, generation: ticket)
            }
        }
    }

    func backup(automatic: Bool = false) async {
        if !automatic { await manualFolderBackup(); return }
        guard unlocked, !busy else { return }
        let operationToken = beginOperation(); progress = 0; let ticket = generation
        backupActivity = BackupActivity(id: operationToken, title: "Checking backup destination", cancellable: true)
        defer {
            endOperation(operationToken)
            if ticket == generation {
                folderBackupWork = nil
                // Automatic work can defer its start without producing a result.
                if backupActivity?.id == operationToken, backupActivity?.running == true { backupActivity = nil }
            }
        }
        do {
            let libraryID = try await engine.identifier()
            try Task.checkCancellation()
            guard ticket == generation, unlocked else { return }
            if automatic {
                let delay = try await Task.detached(priority: .utility) { try BackupFolder.automaticDelay(library: libraryID) }.value
                try Task.checkCancellation()
                guard ticket == generation else { return }
                guard readyForAutomaticFolderWork else {
                    if unlocked { automaticBackupPending = true }
                    return
                }
                if delay > 0 {
                    wakeAutomaticFolderBackup(after: delay)
                    return
                }
            }
            let source = try TemporaryFiles.fresh(extension: "c84backup")
            defer { try? FileManager.default.removeItem(at: source) }
            backupActivity = BackupActivity(id: operationToken, title: "Checking items", cancellable: true)
            try StoragePreflight.require(bytes: items.reduce(Int64(0)) { $0 + Int64($1.byteCount) } * 2)
            let (receipt, digest) = try await engine.exportForFolder(to: source,
                progress: backupProgressHandler(operationToken, generation: ticket))
            try Task.checkCancellation()
            guard ticket == generation, unlocked else { return }
            backupActivity?.title = "Saving encrypted copy"
            backupActivity?.progress = nil; backupActivity?.acceptsProgress = false
            let work = Task.detached(priority: .utility) {
                try BackupFolder.save(source, library: libraryID, automatic: automatic, expected: digest)
            }
            folderBackupWork = work
            let saved = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try Task.checkCancellation()
            guard ticket == generation else { return }
            recordBackup(saved.url, digest: saved.digest.map { String(format: "%02x", $0) }.joined(),
                         libraryID: libraryID, receipt: receipt)
            let title = saved.cleanupDeferred
                ? "Backup saved. Some older automatic copies were kept because cleanup could not finish."
                : "Backup saved. Check Files for cloud upload status."
            finishBackupActivity(operationToken, title: title, error: saved.cleanupDeferred
                ? "Older copies will be checked again after the next automatic backup." : nil)
        } catch { if ticket == generation {
            if Task.isCancelled { finishBackupActivity(operationToken, title: "Backup cancelled. Changes still need a backup."); return }
            finishBackupActivity(operationToken, title: "Backup not completed. Your local library is unchanged.",
                error: "Couldn't save to the connected folder. Use Create Backup, or reconnect the folder.\n\n" + error.localizedDescription)
            if automatic { wakeAutomaticFolderBackup(after: 60 * 60) }
        } }
    }
    private var readyForAutomaticFolderWork: Bool {
        unlocked && !awaitingPhotoPicker && allowsOptionalWork && UserDefaults.standard.bool(forKey: "automaticFolderBackup") && BackupFolder.configured
    }

    /// A process can stop after the library index commits but before changed()
    /// runs. Only a matching snapshot may continue to claim Files coverage.
    func savedCopyIsStale(libraryID: UUID, items: [VaultItem], defaults: UserDefaults = .standard) async -> Bool {
        guard defaults.object(forKey: "libraryNeedsBackup") as? Bool == false,
              defaults.string(forKey: "lastBackupLibraryID") == libraryID.uuidString else { return false }
        let saved = defaults.double(forKey: "lastEncryptedExport")
        guard saved > 0, defaults.string(forKey: "lastBackupDigest")?.utf8.count == 64 else { return true }
        guard defaults.object(forKey: "lastBackupRevision") != nil else {
            // Older copies have only a date. Preserve that receipt unless a
            // later import is visible. The next checked export adds a revision.
            return items.contains { $0.added.timeIntervalSince1970 > saved }
        }
        guard let expected = defaults.data(forKey: "lastBackupRevision"), expected.count == 32,
              let actual = try? await engine.backupRevision() else { return true }
        return expected != actual
    }

    func savedFilesMembers(libraryID: UUID, defaults: UserDefaults = .standard) async -> Set<UUID>? {
        guard defaults.string(forKey: "lastBackupLibraryID") == libraryID.uuidString,
              let revision = defaults.data(forKey: "lastBackupRevision"),
              let data = defaults.data(forKey: "lastBackupMembers") else { return nil }
        return try? await engine.filesBackupMembers(data, revision: revision)
    }

    private func recordBackup(_ destination: URL, digest: String, libraryID: UUID, receipt: FilesBackupReceipt) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastEncryptedExport")
        UserDefaults.standard.set(destination.lastPathComponent, forKey: "lastBackupFilename")
        UserDefaults.standard.set(destination.deletingLastPathComponent().lastPathComponent, forKey: "lastBackupFolder")
        UserDefaults.standard.set(digest, forKey: "lastBackupDigest")
        UserDefaults.standard.set(libraryID.uuidString, forKey: "lastBackupLibraryID")
        UserDefaults.standard.set(receipt.encryptedMembers, forKey: "lastBackupMembers")
        UserDefaults.standard.set(receipt.revision, forKey: "lastBackupRevision")
        // The operation owns the library until this save finishes. If it
        // finished while locked, reload the protected list only after unlock.
        lastFilesMembers = unlocked ? Set(items.lazy.filter(\.visible).map(\.id)) : nil
        UserDefaults.standard.set(false, forKey: "libraryNeedsBackup")
    }

    func disconnectBackupFolder() -> Bool {
        guard unlocked, !busy, manualBackupTask == nil, BackupFolder.configured else { return false }
        automaticFolderWakeTask?.cancel()
        automaticFolderWakeTask = nil
        BackupFolder.forget()
        // The activity is shared with saved copies and recovery checks. Only
        // the result of connecting this folder has become obsolete.
        if let activity = backupActivity, activity.isFolderConnection {
            if status == activity.title { status = "" }
            backupActivity = nil
        }
        return true
    }

    func connectBackupFolder(_ url: URL) {
        guard unlocked, !busy else { return }
        let access = url.startAccessingSecurityScopedResource()
        let ticket = generation
        let operationToken = beginOperation()
        backupActivity = BackupActivity(id: operationToken, title: "Checking folder access", isFolderConnection: true)
        Task {
            defer { if access { url.stopAccessingSecurityScopedResource() }; endOperation(operationToken) }
            do {
                try await Task.detached(priority: .utility) { try BackupFolder.remember(url) }.value
                if ticket == generation { finishBackupActivity(operationToken, title: "Folder connected. Tap Back Up to Connected Folder to save your library.") }
            } catch { if ticket == generation {
                finishBackupActivity(operationToken, title: "Folder connection failed. Your files are unchanged.",
                    error: "Couldn't connect this folder. You can still use Create Backup.\n\n" + error.localizedDescription)
            } }
        }
    }
    private func beginManualBackup(token: UUID? = nil) -> ManualBackupRun {
        let run = ManualBackupRun(token: token ?? beginOperation(), runtime: backupRuntime())
        manualRun = run
        backupActivity = BackupActivity(id: run.token, title: "Preparing backup", cancellable: true)
        backupActivity?.continuationHint = "Keep Calc84 open until iOS allows this task to continue in the background."
        run.runtime.begin { [weak run] in run?.cancel() }
        return run
    }

    private func manualProgress(_ run: ManualBackupRun) -> @Sendable (BackupProgress) -> Void {
        let ticket = generation
        return { [weak self, weak run] value in
            Task { @MainActor in
                guard let self, let run, self.manualRun === run, !run.cancelled else { return }
                // The system task can outlive a lock. Only the originating
                // unlocked session may receive any presentation updates.
                run.runtime.report(value)
                guard self.unlocked else { return }
                let hint = run.runtime.canContinue
                    ? "You can switch apps. The library will lock; iOS may stop the task."
                    : "Keep Calc84 open to finish this task."
                self.publishProgress(value, token: run.token, generation: ticket, hint: hint)
            }
        }
    }

    private func requireCurrent(_ run: ManualBackupRun) throws {
        try Task.checkCancellation()
        guard manualRun === run, !run.cancelled else { throw CancellationError() }
    }

    private func endManualBackup(_ run: ManualBackupRun, success: Bool, releaseGate: Bool = true) {
        run.cancelWork = nil
        run.runtime.finish(success: success)
        if manualRun === run { manualRun = nil }
        if releaseGate { endOperation(run.token) }
    }

    private func createManualArchive(_ run: ManualBackupRun, password: String? = nil) async throws -> OwnedBackupArchive {
        try requireCurrent(run)
        guard unlocked, !interrupted else { throw CancellationError() }
        try StoragePreflight.require(bytes: StorageBudget.archivePreparation(items))
        let report = manualProgress(run)
        let work = Task { try await OwnedBackupArchive.create(engine: engine, password: password, progress: report) }
        run.cancelWork = { work.cancel() }
        let archive = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try requireCurrent(run)
        return archive
    }

    private func offerArchive(_ archive: OwnedBackupArchive, token: UUID) -> PreparedBackup {
        lastFilesExportDigest = nil
        let request = PreparedBackup(url: archive.url, digest: archive.digest, generation: generation,
                                     operationToken: token, archive: archive)
        let title = archive.usesFilePassword
            ? "Ready to save. Return to Backups and keep the file password separately."
            : "Ready to save. Return to Backups to choose a destination."
        backupActivity = BackupActivity(id: token, title: title)
        backupActivity?.running = false; backupActivity?.acceptsProgress = false
        pendingBackup = request
        return request
    }

    /// Called synchronously after the authentication gate releases. Never unlocks
    /// the engine itself and never attaches a prior library's file to a new one.
    private func offerRetainedBackup(for libraryID: UUID) {
        guard unlocked, !busy, let archive = retainedBackup else { return }
        retainedBackup = nil
        guard archive.libraryID == libraryID else { archive.discard(); return }
        _ = offerArchive(archive, token: beginOperation())
    }

    /// The operation gate prevents library changes until a ready file is saved,
    /// cancelled, or hidden for the next authenticated session.
    func prepareBackupForFiles(password: String? = nil) async -> PreparedBackup? {
        guard unlocked, !interrupted, !busy, !Task.isCancelled else { return nil }
        // Only an explicit nil selects the normal recovery key. Never silently
        // fall back to it when the requested file password is missing or invalid.
        if let password, !VaultCode.validBackupPassword(password) {
            let guidance = password.utf8.count > 1024
                ? "Choose a shorter file password. The limit is 1,024 UTF-8 bytes."
                : "Use at least 14 characters. Avoid leading or trailing spaces, line breaks and recovery keys."
            backupActivity = BackupActivity(id: UUID(), title: "Backup not created.", running: false, error: guidance)
            return nil
        }
        let run = beginManualBackup()
        do {
            let archive = try await createManualArchive(run, password: password)
            try requireCurrent(run)
            if unlocked {
                endManualBackup(run, success: true, releaseGate: false)
                return offerArchive(archive, token: run.token)
            }
            retainedBackup = archive
            endManualBackup(run, success: true)
        } catch {
            let cancelled = run.cancelled || Task.isCancelled || error is CancellationError
            finishBackupActivity(run.token, title: cancelled ? "Backup preparation cancelled." : "Backup not completed.",
                error: cancelled ? nil : error.localizedDescription)
            endManualBackup(run, success: false)
        }
        return nil
    }

    private func manualFolderBackup() async {
        guard unlocked, !busy else { return }
        let run = beginManualBackup()
        var succeeded = false
        defer { endManualBackup(run, success: succeeded) }
        do {
            let archive = try await createManualArchive(run)
            defer { archive.discard() }
            try requireCurrent(run)
            if unlocked {
                backupActivity?.title = "Saving encrypted copy"
                backupActivity?.progress = nil
            }
            let report = manualProgress(run)
            let work = Task.detached(priority: .utility) {
                try BackupFolder.save(archive.url, library: archive.libraryID, automatic: false, expected: archive.digest, progress: report)
            }
            run.cancelWork = { work.cancel() }
            let saved = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try requireCurrent(run)
            // Gate still owns this unchanged library, even if its UI is locked.
            recordBackup(saved.url, digest: saved.digest.map { String(format: "%02x", $0) }.joined(),
                         libraryID: archive.libraryID, receipt: archive.receipt)
            succeeded = true
            finishBackupActivity(run.token, title: "Backup saved. Check Files for cloud upload status.")
        } catch {
            let cancelled = run.cancelled || Task.isCancelled || error is CancellationError
            finishBackupActivity(run.token, title: cancelled ? "Backup cancelled. Changes still need a backup." : "Backup not completed.",
                error: cancelled ? nil : error.localizedDescription)
        }
    }

    enum FilesOutcome {
        case picked(URL), parts(BackupPartExport), cancelled, dismissed, failed
    }

    func finishBackupExport(_ request: PreparedBackup, destination: URL?) {
        finishBackupExport(request, outcome: destination.map(FilesOutcome.picked) ?? .cancelled)
    }

    func finishBackupExport(_ request: PreparedBackup, outcome: FilesOutcome) {
        guard pendingBackup?.id == request.id else { return }
        pendingBackup = nil
        // Acquire provider access before returning to the picker callback.
        // Both routes keep the same archive and operation gate through readback.
        let operation: (@Sendable (@escaping BackupPartExport.Progress) throws -> [URL])?
        switch outcome {
        case .picked(let url):
            let selection = BackupSelection(url)
            operation = { report in
                defer { withExtendedLifetime(selection) {} }
                try BackupFolder.verifyExport(url, expected: request.digest) { completed, total in
                    report(.init(stage: .checkingSavedCopy, completed: completed, total: total))
                }
                return [url]
            }
        case .parts(let export):
            operation = { report in
                try export.saveAndCheck(request.url, expected: request.digest, progress: report).urls
            }
        case .cancelled, .dismissed, .failed: operation = nil
        }
        let valid = request.generation == generation && unlocked
        if valid {
            switch outcome {
            case .picked, .dismissed:
                lastFilesExportDigest = request.digest.map { String(format: "%02x", $0) }.joined()
            case .parts, .cancelled, .failed:
                lastFilesExportDigest = nil
            }
        }
        let run = valid && operation != nil ? beginManualBackup(token: request.operationToken) : nil
        backupVerification = Task {
            var succeeded = false
            defer {
                request.archive.discard()
                backupVerification = nil
                if let run { endManualBackup(run, success: succeeded) }
                else { endOperation(request.operationToken) }
            }
            guard valid else { return }
            guard let operation, let run else {
                switch outcome {
                case .failed, .picked, .parts:
                    finishBackupActivity(request.operationToken, title: "Files couldn’t save the backup.",
                        error: "No new backup was confirmed. Check the destination or try another folder.")
                case .cancelled:
                    finishBackupActivity(request.operationToken, title: "Save cancelled. No new backup was confirmed.")
                case .dismissed:
                    finishBackupActivity(request.operationToken, title: "Save not confirmed. If you saved a file, use Check a Backup.")
                }
                return
            }
            do {
                try requireCurrent(run)
                let report = manualProgress(run)
                let work = Task.detached(priority: .utility) { try operation(report) }
                run.cancelWork = { work.cancel() }
                let destinations = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                try requireCurrent(run)
                guard let first = destinations.first else { throw VaultError.invalidBackup }
                let digest = request.digest.map { String(format: "%02x", $0) }.joined()
                recordBackup(first, digest: digest, libraryID: request.archive.libraryID,
                             receipt: request.archive.receipt)
                succeeded = true
                if case .parts = outcome {
                    if request.generation == generation && unlocked { lastFilesExportDigest = digest }
                    let key = request.archive.usesFilePassword ? "password" : "recovery key"
                    finishBackupActivity(run.token, title: "All \(destinations.count) parts saved and checked. Keep the \(key) separately.")
                    return
                }
                let title = request.archive.usesFilePassword
                    ? "Backup saved. Use Check a Backup with this file’s password. Keep the password separately."
                    : "Backup saved. Use Check a Backup to test it. Keep the recovery key separately."
                finishBackupActivity(run.token, title: title)
            } catch {
                if case .parts = outcome {
                    let cancelled = run.cancelled || Task.isCancelled || error is CancellationError
                    finishBackupActivity(run.token, title: cancelled
                        ? "Save cancelled. No new backup was confirmed."
                        : "Couldn’t confirm all backup parts. Keep your previous backup.",
                        error: cancelled ? nil : error.localizedDescription)
                    return
                }
                // A provider callback is not proof of read-back. Never delete its copy.
                let guidance = request.archive.usesFilePassword
                    ? "Use Check a Backup with this file’s password to confirm the saved file."
                    : "Use Check a Backup to confirm the saved file."
                finishBackupActivity(run.token, title: "Files reported a save, but this copy still needs checking.",
                    error: guidance
                        + (run.cancelled || Task.isCancelled ? " Verification was cancelled." : "\n\n" + error.localizedDescription))
            }
        }
    }

    func recordRecoveryTest(source: String, snapshot: String, library: String) {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastRecoveryTest")
        UserDefaults.standard.set(source + " · " + snapshot + " · Library " + library, forKey: "lastRecoveryTestIdentity")
    }
    func recordRecoveryEvidence(source: String, snapshotID: String, catalogSHA256: String? = nil, items: Int) {
        var records = RecoveryEvidenceStore.load()
        records.removeAll { $0.source == source && $0.snapshotID == snapshotID && $0.catalogSHA256 == catalogSHA256 }
        records.append(RecoveryCheck(source: source, snapshotID: snapshotID, catalogSHA256: catalogSHA256, items: items))
        RecoveryEvidenceStore.save(Array(records.suffix(40)))
    }
    func verifyBackup(url: URL, recovery: String) async -> Bool {
        await verifyBackup(selection: BackupSelection(url), recovery: recovery)
    }

    func verifyBackup(selection: BackupSelection, recovery: String) async -> Bool {
        guard unlocked, !interrupted, !busy, backupCheck == nil else { return false }
        let ticket = generation
        let work = Task {
            guard ticket == generation else { return false }
            return await performBackupCheck(selection: selection, recovery: recovery)
        }
        backupCheck = work
        defer { backupCheck = nil }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    private func performBackupCheck(selection: BackupSelection, recovery: String) async -> Bool {
        guard unlocked, !interrupted, !busy else { return false }
        let operationToken = beginOperation(); let ticket = generation
        message = nil
        backupActivity = BackupActivity(id: operationToken, title: "Checking backup", cancellable: true)
        defer { endOperation(operationToken) }
        defer { withExtendedLifetime(selection) {} }
        let source = selection.source
        do {
            try Task.checkCancellation()
            // Older passwords remain valid exactly as entered. Only new file
            // creation applies the current password requirements.
            guard !recovery.isEmpty else { throw VaultError.invalidPassword }
            try StoragePreflight.require(bytes: source.size())
            let verification = try await engine.verifyBackupDetails(from: source, password: recovery)
            try Task.checkCancellation()
            let count = verification.itemCount
            guard ticket == generation else { return false }
            let work = Task.detached(priority: .utility) {
                switch source {
                case .single(let file): return try CloudBackup.hash(file)
                case .parts(let set):
                    return try set.verifiedDigest().map { String(format: "%02x", $0) }.joined()
                }
            }
            let digest = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            try Task.checkCancellation()
            guard ticket == generation else { return false }
            recordRecoveryTest(source: "Files", snapshot: selection.displayName + " · SHA-256 " + digest, library: "Contained in the tested archive")
            recordRecoveryEvidence(source: "Files", snapshotID: digest, items: count)
            if verification.metadataRecovered {
                status = "\(count) items verified using the spare recovery catalog. Create a fresh backup to replace this damaged copy."
            } else if digest == lastFilesExportDigest {
                status = "This file matches your latest Files export. Your library is unchanged."
            } else {
                status = "\(count) items verified. Your current library is unchanged."
            }
            finishBackupActivity(operationToken, title: status)
            return true
        } catch {
            if ticket == generation {
                if Task.isCancelled {
                    finishBackupActivity(operationToken, title: "Backup check cancelled.")
                    return false
                }
                if recovery.isEmpty {
                    message = "Enter this backup’s recovery key or file password."
                } else if error as? VaultError == .wrongPasswordOrDamaged {
                    message = "Check this backup’s recovery key or file password. The file may also be damaged."
                } else {
                    message = error.localizedDescription
                }
                finishBackupActivity(operationToken, title: "Backup check not completed.", error: message)
            }
            return false
        }
    }
}
#endif
