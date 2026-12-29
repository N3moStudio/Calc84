#if os(iOS)
import Foundation
import UIKit
import BackgroundTasks
import CalcCore

/// Injected in lifecycle tests; production permission comes only from the OS's
/// launch callback, never merely from a successful submission.
@MainActor
protocol ManualBackupRuntime: AnyObject {
    var canContinue: Bool { get }
    func begin(expiration: @escaping @MainActor () -> Void)
    func report(_ progress: BackupProgress)
    func finish(success: Bool)
}

@MainActor
final class ForegroundBackupRuntime: ManualBackupRuntime {
    var canContinue: Bool { false }
    func begin(expiration: @escaping @MainActor () -> Void) {}
    func report(_ progress: BackupProgress) {}
    func finish(success: Bool) {}
}

@MainActor
func makeManualBackupRuntime() -> any ManualBackupRuntime {
    if #available(iOS 26.0, *) { return ContinuedBackupRuntime() }
    return ForegroundBackupRuntime()
}

@available(iOS 26.0, *)
@MainActor
private final class ContinuedBackupRuntime: ManualBackupRuntime {
    private let identifier = (Bundle.main.bundleIdentifier ?? "studio.n3mo.calc84") + ".file-export." + UUID().uuidString
    private var task: BGContinuedProcessingTask?
    private var ended = false
    private var expired = false
    var canContinue: Bool { task != nil && !ended && !expired }

    func begin(expiration: @escaping @MainActor () -> Void) {
        guard UIApplication.shared.applicationState == .active else { return }
        // Unique registration avoids routing a late OS callback to a newer job.
        // The scheduler retains only a weak reference to this operation.
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] incoming in
            Task { @MainActor in
                guard let self, !self.ended, let job = incoming as? BGContinuedProcessingTask else {
                    incoming.setTaskCompleted(success: false); return
                }
                self.task = job
                job.progress.totalUnitCount = Int64(BackupProgress.Stage.checkingSavedCopy.rawValue + 1) * 1_000
                job.expirationHandler = { [weak self] in
                    Task { @MainActor in
                        guard let self, !self.ended else { return }
                        self.expired = true
                        expiration()
                    }
                }
            }
        }
        guard registered else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier,
            title: "Preparing a file", subtitle: "Processing")
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) }
        catch { ended = true } // Foreground work remains available.
    }

    func report(_ progress: BackupProgress) {
        guard let task, !ended, !expired else { return }
        let fraction = progress.total > 0 ? min(1, max(0, Double(progress.completed) / Double(progress.total))) : 0
        let units = Int64(progress.stage.rawValue) * 1_000 + Int64(fraction * 1_000)
        task.progress.completedUnitCount = max(task.progress.completedUnitCount, min(task.progress.totalUnitCount - 1, units))
    }

    func finish(success: Bool) {
        guard !ended else { return }
        ended = true
        if let task {
            task.expirationHandler = nil
            if success && !expired { task.progress.completedUnitCount = task.progress.totalUnitCount }
            task.setTaskCompleted(success: success && !expired)
        } else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier) }
        task = nil
    }
}

/// Owns only an encrypted archive and its private directory, never a key.
final class OwnedBackupArchive: Sendable {
    let directory: URL
    let url: URL
    let digest: Data
    // Resume and Files coverage belong to the live library, even when the
    // archive was created with its own identity and password.
    let libraryID: UUID
    let receipt: FilesBackupReceipt
    let usesFilePassword: Bool
    init(directory: URL, url: URL, digest: Data, libraryID: UUID, receipt: FilesBackupReceipt, usesFilePassword: Bool) {
        self.directory = directory; self.url = url; self.digest = digest; self.libraryID = libraryID
        self.receipt = receipt
        self.usesFilePassword = usesFilePassword
    }
    func discard() { try? FileManager.default.removeItem(at: directory) }
    deinit { discard() }

    static func create(engine: VaultEngine, password: String? = nil,
                       progress: @escaping @Sendable (BackupProgress) -> Void) async throws -> OwnedBackupArchive {
        try Task.checkCancellation()
        let usesFilePassword = password != nil
        let authority = try await engine.backupExport(password: password)
        try Task.checkCancellation()
        let work = Task.detached(priority: .utility) {
            let directory = try TemporaryFiles.fresh(extension: "export")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                attributes: [.protectionKey: FileProtectionType.complete])
            var succeeded = false
            defer { if !succeeded { try? FileManager.default.removeItem(at: directory) } }
            let url = directory.appendingPathComponent(BackupFolder.filename())
            let digest = try authority.writeWithDigest(to: url, progress: progress)
            try BackupCopy.verify(url, expected: digest) { completed, total in
                progress(.init(stage: .checkingArchive, completed: completed, total: total))
            }
            try Task.checkCancellation()
            let receipt = try authority.filesReceipt()
            succeeded = true
            return OwnedBackupArchive(directory: directory, url: url, digest: digest, libraryID: authority.libraryID,
                                      receipt: receipt, usesFilePassword: usesFilePassword)
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}

@MainActor
final class ManualBackupRun {
    let token: UUID
    let runtime: any ManualBackupRuntime
    var cancelled = false
    var cancelWork: (() -> Void)?
    init(token: UUID, runtime: any ManualBackupRuntime) { self.token = token; self.runtime = runtime }
    func cancel() { cancelled = true; cancelWork?() }
}
#endif
