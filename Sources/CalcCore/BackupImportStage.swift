import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Private, same-volume scratch space for *this* destination. A later launch
/// can finish an interrupted import rollback or permanent removal without
/// sweeping arbitrary .enc files.
struct BackupImportStage {
    private static let launch = UUID()
    private static let manager = FileManager.default

    // Two repository instances can open the same library. Don't reclaim a
    // live operation. Once it ends, retry failed cleanup on the next unlock
    // even if the phone never terminated this instance of Calc84.
    private final class PendingCleanup: @unchecked Sendable {
        private let lock = NSLock()
        private var ids = Set<UUID>()
        func add(_ id: UUID) { lock.withLock { _ = ids.insert(id) } }
        func contains(_ id: UUID) -> Bool { lock.withLock { ids.contains(id) } }
        func remove(_ id: UUID) { lock.withLock { _ = ids.remove(id) } }
    }
    private static let retry = PendingCleanup()

    /// A rename preserves these fields. An unrelated replacement, a directory
    /// or a symbolic link must never become the target of a cleanup.
    private struct Identity: Codable, Equatable {
        let volume: UInt64
        let inode: UInt64
        let size: Int64
        let seconds: Int64
        let nanoseconds: Int64

        init(_ url: URL, directory: Bool) throws {
            var info = stat()
            guard url.path.withCString({ lstat($0, &info) }) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            let kind = info.st_mode & mode_t(S_IFMT)
            guard directory ? kind == mode_t(S_IFDIR) : kind == mode_t(S_IFREG) && info.st_nlink == 1 else {
                throw VaultError.changed
            }
            volume = UInt64(truncatingIfNeeded: info.st_dev)
            inode = UInt64(info.st_ino)
            size = directory ? 0 : Int64(info.st_size)
            #if canImport(Darwin)
            seconds = Int64(info.st_birthtimespec.tv_sec)
            nanoseconds = Int64(info.st_birthtimespec.tv_nsec)
            #else
            seconds = directory ? 0 : Int64(info.st_mtim.tv_sec)
            nanoseconds = directory ? 0 : Int64(info.st_mtim.tv_nsec)
            #endif
        }
    }

    private struct Resource: Codable {
        let id: UUID
        let file: Identity
        var name: String { id.uuidString + ".enc" }
    }

    private struct Receipt: Codable {
        let version: Int
        let transaction: UUID
        let owner: UUID
        let folder: Identity
        let work: Identity
        let destination: Identity
        // Retain the existing receipt encoding. Only this exact encrypted
        // index permits cleanup: before an import or after a permanent delete.
        var previousIndex: Data?
        var resources = [Resource]()
    }

    private let base: URL
    private let job: URL
    private let root: URL
    private var receipt: Receipt
    var directory: URL { job.appendingPathComponent("work", isDirectory: true) }

    private static func container(_ root: URL, setup: Bool) -> URL {
        if !setup { return root.appendingPathComponent(".calc84-imports", isDirectory: true) }
        // Do not create the destination before the final atomic rename.
        let scope = SHA256.hash(data: Data(root.lastPathComponent.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.deletingLastPathComponent().appendingPathComponent(".calc84-setup-" + scope, isDirectory: true)
    }

    private static func context(_ header: VaultHeader, _ transaction: UUID) -> String {
        VaultRepository.context(header, "backup-import-v1/" + transaction.uuidString)
    }

    /// Only fresh setup has no destination key. Its marker contains no
    /// filenames or resource IDs and never authorizes removal outside its job.
    init(root: URL, library: (VaultHeader, SymmetricKey)? = nil, owner: UUID = launch) throws {
        let fm = Self.manager
        self.root = root
        base = Self.container(root, setup: library == nil)
        let parent = base.deletingLastPathComponent()
        if library == nil { try fm.createDirectory(at: parent, withIntermediateDirectories: true) }
        let destination = try Identity(parent, directory: true)
        if !fm.fileExists(atPath: base.path) {
            try fm.createDirectory(at: base, withIntermediateDirectories: false)
        }
        _ = try Identity(base, directory: true)
        #if os(iOS)
        var excluded = base, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: base.path)
        #endif
        let id = UUID()
        job = base.appendingPathComponent(id.uuidString, isDirectory: true)
        try fm.createDirectory(at: job, withIntermediateDirectories: false)
        do {
            let work = job.appendingPathComponent("work", isDirectory: true)
            try fm.createDirectory(at: work, withIntermediateDirectories: false)
            receipt = Receipt(version: 1, transaction: id, owner: owner, folder: try Identity(job, directory: true),
                              work: try Identity(work, directory: true), destination: destination)
            try save(library)
        } catch {
            try? fm.removeItem(at: job)
            throw error
        }
    }

    private func save(_ library: (VaultHeader, SymmetricKey)?) throws {
        var bytes = try JSONEncoder().encode(receipt)
        if let (header, key) = library {
            bytes = try VaultCrypto.seal(bytes, key: key, context: Self.context(header, receipt.transaction))
        }
        guard bytes.count <= VaultLimits.manifestBytes else { throw VaultError.limit }
        try VaultRepository.write(bytes, to: job.appendingPathComponent("receipt"))
    }

    private func validateLocation() throws {
        guard try Identity(root, directory: true) == receipt.destination,
              try Identity(job, directory: true) == receipt.folder,
              try Identity(directory, directory: true) == receipt.work else { throw VaultError.changed }
    }

    /// Publish only new reserved IDs. The existing index remains byte-for-byte
    /// unchanged until all moves and the final review checks have succeeded.
    mutating func publish(ids: [UUID], index: Data, header: VaultHeader, key: SymmetricKey) throws {
        guard !ids.isEmpty else { return }
        try validateLocation()
        receipt.resources = try ids.map { id in
            try Task.checkCancellation()
            let file = directory.appendingPathComponent(id.uuidString + ".enc")
            return Resource(id: id, file: try Identity(file, directory: false))
        }
        receipt.previousIndex = Data(SHA256.hash(data: index))
        try save((header, key))
        for resource in receipt.resources {
            try Task.checkCancellation()
            let url = directory.appendingPathComponent(resource.name)
            guard try Identity(url, directory: false) == resource.file else { throw VaultError.changed }
            try Self.manager.moveItem(at: url, to: root.appendingPathComponent(resource.name))
        }
    }

    /// The caller has already checked ownership and Photo Lock. Bind each
    /// existing file to the index which will no longer reference it. A crash
    /// before that index is committed must leave every original in place.
    mutating func recordRemoval(ids: Set<UUID>, after index: Data, header: VaultHeader, key: SymmetricKey) throws {
        try validateLocation()
        receipt.resources = try ids.compactMap { id in
            try Task.checkCancellation()
            let file = root.appendingPathComponent(id.uuidString + ".enc")
            do { return Resource(id: id, file: try Identity(file, directory: false)) }
            catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
                return nil // No file to reclaim and no authority to remove a later replacement.
            }
        }
        receipt.previousIndex = Data(SHA256.hash(data: index))
        try save((header, key))
    }

    static func remove(ids: Set<UUID>, from root: URL, header: VaultHeader, key: SymmetricKey,
                       after index: Data, commit: () throws -> Void) throws {
        var stage = try Self(root: root, library: (header, key))
        var committed = false
        defer { stage.finish(removingFiles: committed) }
        try stage.recordRemoval(ids: ids, after: index, header: header, key: key)
        try Task.checkCancellation()
        try commit()
        committed = true
    }

    /// Cleanup is repeatable even after a second interruption. A replaced or
    /// inaccessible path is left alone. Keep the receipt on an I/O failure.
    private static func removeTrackedFiles(_ receipt: Receipt, in root: URL) throws {
        for resource in receipt.resources {
            let file = root.appendingPathComponent(resource.name)
            do {
                guard try Identity(file, directory: false) == resource.file else { continue }
                try file.path.withCString { path in
                    if unlink(path) != 0 && errno != ENOENT { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                }
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
                continue
            }
        }
    }

    func finish(committed: Bool) {
        finish(removingFiles: !committed)
    }

    private func finish(removingFiles: Bool) {
        do {
            _ = try Identity(base, directory: true)
            guard try Identity(job, directory: true) == receipt.folder,
                  try Identity(base.deletingLastPathComponent(), directory: true) == receipt.destination
            else { throw VaultError.changed }
            if removingFiles { try Self.removeTrackedFiles(receipt, in: root) }
            try Self.discard(job, in: base, receipt: receipt)
        } catch { Self.retry.add(receipt.transaction) }
    }

    private static func discard(_ job: URL, in base: URL, receipt: Receipt) throws {
        // Keep the marker until the potentially large work directory is gone.
        let work = job.appendingPathComponent("work", isDirectory: true)
        do {
            guard try Identity(work, directory: true) == receipt.work else { throw VaultError.changed }
            try manager.removeItem(at: work)
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            // An earlier cleanup removed the payload before being interrupted.
        }
        _ = try Identity(job.appendingPathComponent("receipt"), directory: false)
        try manager.removeItem(at: job.appendingPathComponent("receipt"))
        retry.remove(receipt.transaction)
        _ = job.path.withCString { rmdir($0) }
        _ = base.path.withCString { rmdir($0) } // only if empty
    }

    static func cleanSetup(at root: URL) {
        clean(root, library: nil, live: [], index: Data())
    }

    static func recover(at root: URL, header: VaultHeader, key: SymmetricKey, items: [VaultItem], index: Data) {
        clean(root, library: (header, key), live: items, index: index)
    }

    private static func clean(_ root: URL, library: (VaultHeader, SymmetricKey)?, live: [VaultItem], index: Data) {
        let base = container(root, setup: library == nil)
        guard let destination = try? Identity(base.deletingLastPathComponent(), directory: true),
              (try? Identity(base, directory: true)) != nil,
              let jobs = try? manager.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) else { return }
        let keep = Set(live.map(\.id))
        for job in jobs {
            guard let id = UUID(uuidString: job.lastPathComponent), id.uuidString == job.lastPathComponent else { continue }
            do {
                let folder = try Identity(job, directory: true)
                let marker = job.appendingPathComponent("receipt")
                _ = try Identity(marker, directory: false)
                var bytes = try VaultRepository.read(marker, limit: library == nil ? 4096 : VaultLimits.manifestBytes)
                if let (header, key) = library {
                    bytes = try VaultCrypto.open(bytes, key: key, context: context(header, id))
                }
                let receipt = try JSONDecoder().decode(Receipt.self, from: bytes)
                guard receipt.version == 1, receipt.transaction == id, receipt.owner != launch || retry.contains(id),
                      receipt.folder == folder, receipt.destination == destination,
                      receipt.resources.count <= VaultLimits.itemCount else { continue }
                if !receipt.resources.isEmpty {
                    guard library != nil, let previous = receipt.previousIndex else { continue }
                    let reserved = Set(receipt.resources.map(\.id))
                    if !reserved.isSubset(of: keep) {
                        guard keep.isDisjoint(with: reserved), Data(SHA256.hash(data: index)) == previous else { continue }
                        try removeTrackedFiles(receipt, in: root)
                    }
                }
                try discard(job, in: base, receipt: receipt)
            } catch { continue } // Unknown, damaged or inaccessible work is never an unlock failure.
        }
    }
}
