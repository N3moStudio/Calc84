import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// Bounded-memory verification shared by folder backups and the system Save picker.
public enum BackupCopy {
    public static func digest(_ url: URL, progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws -> Data {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hash = SHA256()
        var reachedEnd = false
        let total = Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        var completed: Int64 = 0
        var lastReport = ProcessInfo.processInfo.systemUptime
        progress(0, total)
        while !reachedEnd {
            try Task.checkCancellation()
            try VaultStream.withChunkPool {
                if let bytes = try input.read(upToCount: VaultLimits.chunkBytes), !bytes.isEmpty {
                    hash.update(data: bytes)
                    completed += Int64(bytes.count)
                }
                else { reachedEnd = true }
            }
            let now = ProcessInfo.processInfo.systemUptime
            if reachedEnd || now - lastReport >= 0.1 {
                progress(completed, total)
                lastReport = now
            }
        }
        try Task.checkCancellation()
        return Data(hash.finalize())
    }

    public static func verify(_ url: URL, expected: Data, progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws {
        guard try digest(url, progress: progress) == expected else { throw VaultError.invalidBackup }
    }

    /// Copy and check in one local or already coordinated location.
    public static func copyCancellable(_ source: URL, to destination: URL, expected: Data,
                                       progress: @Sendable (BackupProgress) -> Void = { _ in }) throws {
        let identity = try write(source, to: destination, checkingSource: nil, progress: progress)
        do {
            try checkSavedCopy(destination, expected: expected, progress: progress)
            try identity.requireCurrent()
        } catch {
            identity.removeIfOwned()
            throw error
        }
    }

    /// A Files provider can offer a temporary write location. Check the bytes
    /// it actually publishes in a separate read before recording a receipt.
    public static func copyCoordinated(_ source: URL, to destination: URL, expected: Data,
                                       progress: @escaping @Sendable (BackupProgress) -> Void = { _ in },
                                       coordinate: AutomaticFolderBackups.Coordinate) throws {
        var written = false
        try coordinate(destination, .write) { target in
            guard !written else { throw VaultError.changed }
            _ = try write(source, to: target, checkingSource: expected, progress: progress)
            written = true
        }
        guard written else { throw VaultError.changed }
        try Task.checkCancellation()
        // Once the writer hands the file back, a read failure is never
        // permission to delete whatever now occupies the published path.
        var checked = false
        try coordinate(destination, .read) { target in
            guard !checked else { throw VaultError.changed }
            try checkSavedCopy(target, expected: expected, progress: progress)
            checked = true
        }
        guard checked else { throw VaultError.changed }
        try Task.checkCancellation()
    }

    private static func checkSavedCopy(_ destination: URL, expected: Data,
                                       progress: @Sendable (BackupProgress) -> Void) throws {
        try Task.checkCancellation()
        guard let original = RegularFileVersion(destination) else { throw VaultError.changed }
        try verify(destination, expected: expected) { completed, total in
            progress(.init(stage: .checkingSavedCopy, completed: completed, total: total))
        }
        // The open handle can still yield the right bytes after a provider
        // replaces the directory entry or changes an already-read chunk.
        guard RegularFileVersion(destination) == original else { throw VaultError.changed }
        try Task.checkCancellation()
    }

    /// A failed system copy can leave a partial file at its destination.
    /// Create exclusively so cleanup can identify exactly the file we own.
    private static func write(_ source: URL, to destination: URL, checkingSource expected: Data?,
                              progress: @Sendable (BackupProgress) -> Void) throws -> Calc84BackupArchive.OutputIdentity {
        try Task.checkCancellation()
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let size = try input.seekToEnd()
        guard size <= UInt64(VaultLimits.backupBytes) else { throw VaultError.limit }
        try input.seek(toOffset: 0)
        let (output, identity) = try Calc84BackupArchive.createExclusive(destination)
        var succeeded = false
        defer {
            try? output.close()
            if !succeeded { identity.removeIfOwned() }
        }
        var sourceDigest: SHA256? = expected == nil ? nil : SHA256()
        var copied: Int64 = 0
        let total = Int64(size)
        var lastReport = ProcessInfo.processInfo.systemUptime
        progress(.init(stage: .savingCopy, completed: 0, total: total))
        while copied < total {
            try Task.checkCancellation()
            try VaultStream.withChunkPool {
                let count = min(VaultLimits.chunkBytes, Int(total - copied))
                guard let bytes = try input.read(upToCount: count), !bytes.isEmpty else { throw VaultError.changed }
                try output.write(contentsOf: bytes)
                sourceDigest?.update(data: bytes)
                copied += Int64(bytes.count)
            }
            let now = ProcessInfo.processInfo.systemUptime
            if copied == total || now - lastReport >= 0.1 {
                progress(.init(stage: .savingCopy, completed: copied, total: total)); lastReport = now
            }
        }
        guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw VaultError.changed }
        try Task.checkCancellation()
        if let expected, let sourceDigest, Data(sourceDigest.finalize()) != expected { throw VaultError.changed }
        try output.synchronize(); try output.close()
        try identity.requireCurrent()
        try Task.checkCancellation()
        succeeded = true
        return identity
    }

    public static func copy(_ source: URL, to destination: URL, expected: Data? = nil) throws {
        try copyCancellable(source, to: destination, expected: expected ?? digest(source))
    }
}
