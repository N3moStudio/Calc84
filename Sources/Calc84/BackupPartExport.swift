import Foundation
import CalcCore

/// One folder grant for one manual export. Construct in the Files callback,
/// then run save/check on the same utility worker used for single-file saves.
/// This never changes the connected folder, retention journal or backup status.
final class BackupPartExport: Sendable {
    struct Receipt: Sendable {
        let id: UUID
        let urls: [URL]
        let byteCount: Int64
        let digest: Data

        fileprivate init(_ set: BackupPartSet, folder: URL, digest: Data) {
            id = set.id
            // A coordinator may vend a temporary path for the write.
            urls = set.urls.map { folder.appendingPathComponent($0.lastPathComponent) }
            byteCount = set.byteCount
            self.digest = digest
        }
    }

    typealias Progress = @Sendable (BackupProgress) -> Void
    typealias Split = @Sendable (URL, URL, Data, @Sendable (Int64, Int64) -> Void) throws -> BackupPartSet
    private let folder: URL
    private let privateRoot: URL
    private let split: Split
    #if os(iOS)
    private let granted: Bool
    #endif

    convenience init(folder: URL) {
        self.init(folder: folder, privateRoot: URL(fileURLWithPath: NSHomeDirectory())) { source, folder, digest, report in
            try BackupPartSet.split(source, into: folder, expectedDigest: digest, progress: report)
        }
    }

    private init(folder: URL, privateRoot: URL, split: @escaping Split) {
        self.folder = folder
        self.privateRoot = privateRoot
        self.split = split
        #if os(iOS)
        granted = folder.startAccessingSecurityScopedResource()
        #endif
    }

    #if DEBUG
    /// The test host has no external Files grant. Use a synthetic sandbox and
    /// the same core writer with short parts to exercise real multi-part I/O.
    convenience init(testFolder: URL, privateRoot: URL, split: @escaping Split) {
        self.init(folder: testFolder, privateRoot: privateRoot, split: split)
    }
    #endif

    #if os(iOS)
    deinit {
        if granted { folder.stopAccessingSecurityScopedResource() }
    }
    #endif

    /// The split verifies its own writes. After the provider finishes publishing,
    /// reopen from the chosen folder. Show both checks as one forward-only phase.
    func saveAndCheck(_ source: URL, expected: Data, progress: @escaping Progress = { _ in }) throws -> Receipt {
        let receipt = try save(source, expected: expected) { value in
            if value.stage == .checkingSavedCopy {
                progress(.init(stage: value.stage, completed: value.completed / 2, total: value.total))
            } else { progress(value) }
        }
        try Task.checkCancellation()
        try check(receipt) { value in
            progress(.init(stage: .checkingSavedCopy, completed: (value.total + value.completed) / 2, total: value.total))
        }
        try Task.checkCancellation()
        return receipt
    }

    /// The core exclusively creates the parts, closes and reopens each one,
    /// checks each digest and compares the ordered bytes with the prepared
    /// archive's digest. No additional joined file is needed.
    func save(_ source: URL, expected: Data, progress: @escaping Progress = { _ in }) throws -> Receipt {
        try Task.checkCancellation()
        guard expected.count == 32 else { throw VaultError.invalidBackup }
        return try coordinate(writing: true) { target in
            let set = try split(source, target, expected) { done, total in
                let bytes = total / 2
                if done <= bytes {
                    progress(.init(stage: .savingCopy, completed: done, total: bytes))
                }
                if done >= bytes {
                    progress(.init(stage: .checkingSavedCopy, completed: done - bytes, total: bytes))
                }
            }
            return Receipt(set, folder: folder, digest: expected)
        }
    }

    /// Fresh provider read on demand. Reconstruct only this set, even if the
    /// folder also contains older backups or unrelated documents.
    func check(_ receipt: Receipt, progress: @escaping Progress = { _ in }) throws {
        try coordinate(writing: false) { target in
            let members = receipt.urls.map { target.appendingPathComponent($0.lastPathComponent) }
            let groups = try BackupPartSet.group(members)
            guard groups.count == 1, case .parts(let set) = groups[0],
                  set.id == receipt.id, set.byteCount == receipt.byteCount else { throw VaultError.changed }
            let digest = try set.verifiedDigest { done, total in
                progress(.init(stage: .checkingSavedCopy, completed: done, total: total))
            }
            guard digest == receipt.digest else { throw VaultError.changed }
        }
    }

    private func validate(_ url: URL, writing: Bool) throws {
        try Task.checkCancellation()
        let denied = CocoaError(writing ? .fileWriteNoPermission : .fileReadNoPermission)
        guard url.isFileURL else { throw denied }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let root = privateRoot.resolvingSymlinksInPath().standardizedFileURL.path
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              path != root, !path.hasPrefix(root + "/") else { throw denied }
    }

    private func coordinate<T>(writing: Bool, _ operation: (URL) throws -> T) throws -> T {
        defer { withExtendedLifetime(self) {} }
        try validate(folder, writing: writing)
        var result: Result<T, Error>?
        func access(_ target: URL) {
            result = Result {
                try validate(target, writing: writing)
                return try operation(target)
            }
        }
        #if os(iOS)
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var failure: NSError?
        if writing {
            coordinator.coordinate(writingItemAt: folder, options: [], error: &failure) { access($0) }
        } else {
            coordinator.coordinate(readingItemAt: folder, options: [], error: &failure) { access($0) }
        }
        // A provider can fail after the accessor returns. Neither delete its
        // completed files nor issue a receipt for an unconfirmed save.
        if let failure { throw failure }
        #else
        access(folder)
        #endif
        try Task.checkCancellation()
        guard let result else { throw CocoaError(writing ? .fileWriteUnknown : .fileReadUnknown) }
        return try result.get()
    }
}
