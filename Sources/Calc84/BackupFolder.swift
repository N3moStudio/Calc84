#if os(iOS)
import Foundation
import CalcCore
import SwiftUI
import UniformTypeIdentifiers

/// Controls the lifetime of physical files, including every member of a logical backup.
/// Keep this object alive until the last reader of `source` has finished.
final class BackupSelection: Identifiable, Sendable {
    let id = UUID()
    let source: BackupArchiveSource
    // Compatibility for individual files/folders. For backup IO always consume source.
    let url: URL
    let sourceURL: URL
    let displayName: String
    private let access: Bool
    private let ownedFile: OwnedFile?
    private let retained: [BackupSelection]

    init(_ url: URL, owned: Bool = false, displayName: String? = nil, sourceURL: URL? = nil) {
        self.url = url
        self.sourceURL = sourceURL ?? url
        self.displayName = displayName ?? url.lastPathComponent
        source = .single(url)
        access = url.startAccessingSecurityScopedResource()
        // An asCopy callback alone doesn't authorize deletion of a provider URL.
        ownedFile = owned ? Self.leases.acquire(url, staged: false) : nil
        retained = []
    }

    private init(source: BackupArchiveSource, original: URL, name: String,
                 members: [BackupSelection], staged: OwnedFile? = nil) {
        self.source = source
        url = source.urls[0]  // Both enum cases guarantee at least one URL.
        sourceURL = original
        displayName = name
        access = false
        ownedFile = staged
        retained = members
    }

    deinit {
        if let ownedFile { Self.leases.release(ownedFile, at: url) }
        if access { url.stopAccessingSecurityScopedResource() }
    }

    // Two picker callbacks can describe the same temporary file. A rejected
    // duplicate must not remove a part retained for a later retry. Keep only
    // identity counts in memory, and recheck the path at the last release.
    private static let leases = CopyLeases()
    /// Take the app's private Inbox copy out of the picker's scratch directory
    /// before returning from the delegate. Password entry can take arbitrarily
    /// long. Never move a provider URL or another reader's temporary file.
    static func pickerCopy(_ url: URL, backupOnly: Bool) -> BackupSelection {
        let copy = BackupSelection(url, owned: true)
        let suffix = url.pathExtension.lowercased()
        guard backupOnly || BackupFileProbe.extensions.contains(suffix) || suffix == BackupPartSet.filenameExtension,
              let file = copy.ownedFile, !file.staged,
              let stable = try? TemporaryFiles.fresh(extension: suffix == BackupPartSet.filenameExtension ? suffix : "calc84backup"),
              let lease = leases.adopt(file, from: url, to: stable) else { return copy }
        return BackupSelection(source: .single(stable), original: url, name: copy.displayName,
                               members: [], staged: lease)
    }

    private final class CopyLeases: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [OwnedFile: Int] = [:]

        func adopt(_ file: OwnedFile, from url: URL, to destination: URL) -> OwnedFile? {
            lock.withLock {
                let fm = FileManager.default
                guard counts[file] == 1, file.matches(url) else { return nil }
                do {
                    try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
                    guard file.matches(url) else { return nil }
                    try fm.moveItem(at: url, to: destination)
                } catch { return nil }
                guard let staged = OwnedFile(destination, staged: true) else {
                    try? fm.moveItem(at: destination, to: url)
                    return nil
                }
                counts[staged, default: 0] += 1
                return staged
            }
        }

        func acquire(_ url: URL, staged: Bool) -> OwnedFile? {
            lock.withLock {
                guard let file = OwnedFile(url, staged: staged) else { return nil }
                counts[file, default: 0] += 1
                return file
            }
        }

        func release(_ file: OwnedFile, at url: URL) {
            lock.withLock {
                guard let count = counts[file] else { return }
                if count > 1 { counts[file] = count - 1; return }
                counts.removeValue(forKey: file)
                if file.matches(url) { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    /// A path can be reused by the picker. Never protect or unlink its replacement.
    private struct OwnedFile: Hashable, Sendable {
        let staged: Bool
        let device: UInt64
        let inode: UInt64
        let created: Date

        init?(_ url: URL, staged: Bool) {
            guard url.isFileURL else { return nil }
            let fm = FileManager.default
            let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            let folder = staged ? TemporaryFiles.directory : fm.temporaryDirectory
            let base = folder.resolvingSymlinksInPath().standardizedFileURL.path
            guard base.hasPrefix(home.path + "/"), path.hasPrefix(base + "/"),
                  let info = try? fm.attributesOfItem(atPath: url.path),
                  info[.type] as? FileAttributeType == .typeRegular,
                  (info[.referenceCount] as? NSNumber)?.intValue == 1,
                  let device = info[.systemNumber] as? NSNumber, let inode = info[.systemFileNumber] as? NSNumber,
                  let created = info[.creationDate] as? Date else { return nil }
            self.staged = staged
            self.device = device.uint64Value
            self.inode = inode.uint64Value
            self.created = created
        }

        func matches(_ url: URL) -> Bool { self == OwnedFile(url, staged: staged) }
    }

    /// Retain the validated picker copies until the missing numbers arrive or
    /// the user cancels. Nothing is published to the restore engine yet.
    struct MissingParts: LocalizedError, Sendable {
        fileprivate let files: [BackupSelection]
        fileprivate let id: UUID
        let numbers: [Int]
        let total: Int
        fileprivate let needsSetLabel: Bool

        // Grouping already rejected duplicate part numbers. Any additional
        // files must belong to another logical backup.
        var hasOtherBackups: Bool { files.count > total - numbers.count }

        var message: String {
            let list = numbers.prefix(8).map(String.init).formatted(.list(type: .and))
            let more = numbers.count > 8 ? " and \(numbers.count - 8) more" : ""
            if needsSetLabel {
                let code = id.uuidString.prefix(8)
                let prefix = "Library · \(code)\n"
                if numbers.count == 1, let first = numbers.first {
                    let part = String(format: "%03d", first)
                    return prefix + "Part \(first) of \(total) is missing.\nChoose the file with \(part) and \(code) in its name. Your other files are still here."
                }
                return prefix + "Parts \(list)\(more) of \(total) are missing.\nChoose the files with \(code) in their names. Your other files are still here."
            }
            let label = numbers.count == 1 ? "Missing part" : "Missing parts"
            return "\(label) \(list)\(more) of \(total). Your other selections are still here."
        }
        var errorDescription: String? { message }
    }

    static func prepareCopies(_ copies: [BackupSelection], adding previous: MissingParts? = nil) throws -> [BackupSelection] {
        try Task.checkCancellation()
        let additions = try copies.map { try $0.preparedMember() }
        if let previous {
            for member in additions {
                try Task.checkCancellation()
                guard let part = try BackupPartSet.partInfo(member.url), part.id == previous.id,
                      part.count == previous.total, previous.numbers.contains(part.number) else {
                    throw MediaBridge.failure("Choose only the missing parts of this backup.")
                }
            }
        }
        let files = (previous?.files ?? []) + additions
        do { return try group(files) }
        catch BackupPartError.missing(let id, let numbers, let total) {
            // Use the same short code as the filenames when two sets could
            // be confused. The full set identifier still guards every addition.
            let ambiguous = try files.contains { file in
                try Task.checkCancellation()
                if let member = try BackupPartSet.partInfo(file.url) { return member.id != id }
                return (file.displayName as NSString).deletingPathExtension == "Library"
            }
            throw MissingParts(files: files, id: id, numbers: numbers, total: total, needsSetLabel: ambiguous)
        }
    }

    static func groupedCopies(_ copies: [BackupSelection]) throws -> [BackupSelection] {
        try Task.checkCancellation()
        return try group(copies.map { try $0.preparedMember() })
    }

    /// Grouping reads headers only. CalcCore authenticates the full archive
    /// with the entered key before restoring or importing anything.
    private static func group(_ files: [BackupSelection]) throws -> [BackupSelection] {
        for member in files {
            try Task.checkCancellation()
            guard member.ownedFile?.matches(member.url) == true else { throw VaultError.changed }
        }
        let groups = try BackupPartSet.group(files.map(\.url))
        let lookup = Dictionary(grouping: files, by: \.url)
        return try groups.map { source in
            try Task.checkCancellation()
            // If two callbacks describe the same single file, retain both owners.
            let members = try source.urls.flatMap { url -> [BackupSelection] in
                guard let owners = lookup[url] else { throw VaultError.changed }
                return owners
            }
            guard let first = members.first else { throw VaultError.invalidBackup }
            try StoragePreflight.require(bytes: source.size())
            let name = source.urls.count == 1 ? first.displayName : "Library · \(source.urls.count) parts"
            return BackupSelection(source: source, original: first.sourceURL, name: name, members: members)
        }
    }

    /// Generic scoped URLs (including inbox and folder entries) always stage a private copy.
    static func backupFile(_ scope: BackupSelection, displayName: String? = nil) throws -> BackupSelection {
        let selections = try groupedCopies([scope])
        guard let first = selections.first, selections.count == 1 else { throw VaultError.invalidBackup }
        guard let displayName else { return first }
        return BackupSelection(source: first.source, original: first.sourceURL, name: displayName, members: [first])
    }

    private func preparedMember() throws -> BackupSelection {
        try Task.checkCancellation()
        guard case .single(let file) = source else { throw VaultError.invalidBackup }
        try BackupInbox.requireLocalFile(file)
        guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw VaultError.invalidBackup
        }
        if let ownedFile {
            guard ownedFile.matches(file) else { throw VaultError.changed }
            // UIKit already copied this into private temporary storage. No second
            // copy, no move, and no full-size joined file for a multipart selection.
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
            guard ownedFile.matches(file) else { throw VaultError.changed }
            return self
        }
        defer { withExtendedLifetime(self) {} }
        var failure: NSError?
        var result: Result<BackupSelection, Error>?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &failure) { coordinated in
            result = Result {
                try Task.checkCancellation()
                let isPart = try BackupPartSet.hasSignature(coordinated)
                if !isPart { try BackupFileProbe.validate(coordinated) }
                let bytes = try BackupArchiveSource.single(coordinated).size()
                guard bytes > 0, bytes <= Int64(VaultLimits.backupBytes) else { throw VaultError.limit }
                try StoragePreflight.require(bytes: bytes * 2)
                let copy = try TemporaryFiles.fresh(extension: isPart ? BackupPartSet.filenameExtension : "calc84backup")
                // Exclusive creation applies complete protection before the first byte.
                try BackupCopy.copyCancellable(coordinated, to: copy, expected: BackupCopy.digest(coordinated))
                guard let local = Self.leases.acquire(copy, staged: true) else {
                    try? FileManager.default.removeItem(at: copy)
                    throw VaultError.changed
                }
                let member = BackupSelection(source: .single(copy), original: self.sourceURL,
                                             name: self.displayName, members: [self], staged: local)
                try Task.checkCancellation()
                return member
            }
        }
        if let failure { throw failure }
        try Task.checkCancellation()
        guard let result else { throw VaultError.invalidBackup }
        return try result.get()
    }
}

enum BackupFolder {
    static var configured: Bool { UserDefaults.standard.data(forKey: "backupFolderBookmark") != nil }
    static var name: String { UserDefaults.standard.string(forKey: "backupFolderName") ?? "Not connected" }
    static func filename() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "Library-\(formatter.string(from: Date()))-\(UUID().uuidString).calc84backup"
    }
    /// Keep the old bookmark until a real coordinated write/read/delete succeeds.
    static func remember(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try requireExternalLocation(url)
        guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw MediaBridge.failure("Select a folder, then tap Open. To save just one backup, use Create Backup instead.")
        }
        let probe = url.appendingPathComponent(".calc84-write-check-\(UUID().uuidString)")
        try coordinatedWrite(probe) { target in
            let bytes = Data(UUID().uuidString.utf8)
            try bytes.write(to: target, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: target) }
            guard try Data(contentsOf: target) == bytes else { throw VaultError.invalidBackup }
            try FileManager.default.removeItem(at: target)
        }
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        // Validate the saved grant too, before replacing the last working folder.
        var stale = false
        let resolved = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw MediaBridge.failure("The folder permission expired. Choose the folder again.") }
        let resolvedAccess = resolved.startAccessingSecurityScopedResource()
        defer { if resolvedAccess { resolved.stopAccessingSecurityScopedResource() } }
        try requireExternalLocation(resolved)
        guard try resolved.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw MediaBridge.failure("The provider did not return a folder permission. Choose another location.")
        }
        let restoredProbe = resolved.appendingPathComponent(".calc84-bookmark-check-\(UUID().uuidString)")
        try coordinatedWrite(restoredProbe) { target in
            let bytes = Data(UUID().uuidString.utf8)
            try bytes.write(to: target, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: target) }
            guard try Data(contentsOf: target) == bytes else { throw VaultError.invalidBackup }
            try FileManager.default.removeItem(at: target)
        }
        UserDefaults.standard.set(bookmark, forKey: "backupFolderBookmark")
        UserDefaults.standard.set(url.lastPathComponent, forKey: "backupFolderName")
    }
    private static func requireExternalLocation(_ url: URL) throws {
        let root = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard path != root, !path.hasPrefix(root + "/") else {
            throw MediaBridge.failure("Choose a folder outside this app or its LiveContainer data. Copies inside the app can disappear when it is deleted.")
        }
    }
    static func resolve() throws -> URL {
        guard let data = UserDefaults.standard.data(forKey: "backupFolderBookmark") else {
            throw MediaBridge.failure("Connect a folder first, or use Create Backup without connecting one.")
        }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale { try remember(url) }
        return url
    }
    static func forget() {
        UserDefaults.standard.removeObject(forKey: "backupFolderBookmark")
        UserDefaults.standard.removeObject(forKey: "backupFolderName")
        UserDefaults.standard.set(false, forKey: "automaticFolderBackup")
    }
    struct SaveResult: Sendable {
        let url: URL
        let digest: Data
        let cleanupDeferred: Bool
    }
    private static func managedBackups(folder: URL, library: UUID) throws -> AutomaticFolderBackups {
        var history = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AutomaticBackupHistory", isDirectory: true)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try history.setResourceValues(values)
        return AutomaticFolderBackups(folder: folder, historyDirectory: history, library: library)
    }
    static func automaticDelay(library: UUID) throws -> TimeInterval {
        let folder = try resolve()
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        return try managedBackups(folder: folder, library: library).delay()
    }
    static func save(_ source: URL, library: UUID, automatic: Bool, expected: Data,
                     progress: @escaping @Sendable (BackupProgress) -> Void = { _ in }) throws -> SaveResult {
        let folder = try resolve()
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        try requireExternalLocation(folder)
        if automatic {
            let saved = try managedBackups(folder: folder, library: library).save(source, expected: expected, coordinate: coordinate)
            return SaveResult(url: saved.url, digest: saved.digest, cleanupDeferred: saved.cleanupDeferred)
        }
        // Explicit saves remain outside the automatic retention journal.
        let destination = folder.appendingPathComponent(filename())
        try BackupCopy.copyCoordinated(source, to: destination, expected: expected, progress: progress, coordinate: coordinate)
        return SaveResult(url: destination, digest: expected, cleanupDeferred: false)
    }
    /// One-time folder access. Never replace a prior archive or the user's
    /// connected folder. No bookmark is persisted for a recovery-key change.
    static func saveReplacement(_ source: URL, in folder: URL, expected: Data) throws -> URL {
        try requireExternalLocation(folder)
        let destination = folder.appendingPathComponent(filename())
        try coordinatedWrite(destination) {
            try BackupCopy.copyCancellable(source, to: $0, expected: expected)
        }
        try verifyExport(destination, expected: expected)
        return destination
    }
    static func verifyExport(_ destination: URL, expected: Data, progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws {
        try requireExternalLocation(destination)
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: destination, options: [], error: &coordinationError) { url in
            result = Result { try BackupCopy.verify(url, expected: expected, progress: progress) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw MediaBridge.failure("The provider did not allow the saved copy to be read. Use Check a Backup to check it.") }
        try result.get()
    }
    private static func coordinatedWrite(_ destination: URL, body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: destination, options: [], error: &coordinationError) { url in
            result = Result { try body(url) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw MediaBridge.failure("The Files provider did not complete the request. Try Create Backup or another location.") }
        try result.get()
    }
    private static func coordinate(_ url: URL, operation: AutomaticFolderBackups.Operation,
                                   body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        switch operation {
        case .read:
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { target in
                result = Result { try body(target) }
            }
        case .write, .delete:
            coordinator.coordinate(writingItemAt: url, options: operation == .delete ? .forDeleting : [], error: &coordinationError) { target in
                result = Result { try body(target) }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw MediaBridge.failure("The Files provider did not finish checking the backup. Older copies were kept.") }
        try result.get()
    }
}

/// Cancel and interactive dismissal never count as a successful save.
struct BackupDocumentPicker: UIViewControllerRepresentable {
    enum Purpose { case folder, connectFolder }
    let purpose: Purpose
    let finished: (URL?) -> Void
    var failure: ((String) -> Void)? = nil
    init(purpose: Purpose, failure: ((String) -> Void)? = nil, finished: @escaping (URL?) -> Void) {
        self.purpose = purpose; self.failure = failure; self.finished = finished
    }
    func makeCoordinator() -> Coordinator { Coordinator(finished, failure: failure) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker: UIDocumentPickerViewController
        switch purpose {
        case .folder, .connectFolder:
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.title = "Choose Folder, Then Tap Open"
            // Do not force Files to reopen a stale provider URL.
        }
        picker.allowsMultipleSelection = false
        // A saved bookmark belongs to exactly one directory. Multiple selection
        // changes Files' Open semantics and is not a workaround for signing hosts.
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: UIDocumentPickerViewController, coordinator: Coordinator) {
        // SwiftUI can dismantle an obsolete controller while replacing its presentation.
        // Teardown is cleanup, not a user cancellation; never mutate sheet state here.
        controller.delegate = nil
        coordinator.invalidate()
    }
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private var finished: ((URL?) -> Void)?
        private var completed = false
        private let failure: ((String) -> Void)?
        init(_ finished: @escaping (URL?) -> Void, failure: ((String) -> Void)?) {
            self.finished = finished; self.failure = failure
        }
        func finish(_ url: URL?) {
            guard !completed else { return }
            completed = true
            let callback = finished; finished = nil
            callback?(url)
        }
        func invalidate() { completed = true; finished = nil }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard urls.count == 1 else {
                guard !completed else { return }
                if let failure { completed = true; finished = nil; failure("Select one folder, then tap Open.") }
                else { finish(nil) }
                return
            }
            finish(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }
    }
}
#endif
