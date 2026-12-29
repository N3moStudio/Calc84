import Foundation

public enum BackupArchiveSource: Sendable {
    case single(URL)
    case parts(BackupPartSet)

    public var urls: [URL] {
        switch self {
        case .single(let url): return [url]
        case .parts(let set): return set.urls
        }
    }

    public func size() throws -> Int64 {
        switch self {
        case .single(let url): return try Self.fileSize(url)
        case .parts(let set): return set.byteCount
        }
    }

    static func fileSize(_ url: URL) throws -> Int64 {
        guard url.isFileURL else { throw VaultError.invalidBackup }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size >= 0 else { throw VaultError.invalidBackup }
        return Int64(size)
    }

    func reader() throws -> BackupArchiveReader {
        try BackupArchiveReader(self)
    }
}

/// A logical cursor over ciphertext. No reassembly file is needed. Each newly
/// opened part must match the exact header captured when the selection was grouped.
final class BackupArchiveReader {
    private let source: BackupArchiveSource
    private let size: UInt64
    private let width: UInt64
    private var position: UInt64 = 0
    private var input: FileHandle?
    private var current = -1
    private var closed = false

    fileprivate init(_ source: BackupArchiveSource) throws {
        self.source = source
        size = UInt64(try source.size())
        guard size <= VaultLimits.backupBytes else { throw VaultError.limit }
        switch source {
        case .single: width = max(1, size)
        case .parts(let set): width = UInt64(set.pieces[0].header.width)
        }
    }

    deinit { try? input?.close() }

    func close() throws {
        closed = true
        try input?.close()
        input = nil
    }

    func seek(toOffset offset: UInt64) throws {
        try Task.checkCancellation()
        guard !closed, offset <= size else { throw VaultError.invalidBackup }
        if let input, offset < size, Int(offset / width) == current {
            try input.seek(toOffset: payloadStart + offset % width)
        } else {
            try input?.close()
            input = nil
        }
        position = offset
    }

    private var payloadStart: UInt64 {
        if case .parts = source { return UInt64(BackupPartSet.headerBytes) }
        return 0
    }

    private func handle() throws -> FileHandle {
        let index = Int(position / width)
        if let input, current == index { return input }
        try input?.close()
        input = nil
        let next: FileHandle
        switch source {
        case .single(let url):
            guard try BackupArchiveSource.fileSize(url) == size else { throw VaultError.changed }
            next = try FileHandle(forReadingFrom: url)
        case .parts(let set):
            next = try set.pieces[index].open()
        }
        if position % width != 0 { try next.seek(toOffset: payloadStart + position % width) }
        current = index
        input = next
        return next
    }

    func exact(_ count: Int) throws -> Data {
        try Task.checkCancellation()
        guard !closed, count >= 0, count <= VaultLimits.memoryBytes,
              UInt64(count) <= size - position else { throw VaultError.invalidBackup }
        var result = Data()
        while result.count < count {
            try Task.checkCancellation()
            let length = min(count - result.count, VaultLimits.chunkBytes, Int(width - position % width))
            let input = try handle()
            let bytes = try VaultStream.withChunkPool { try VaultStream.exact(length, from: input) }
            position += UInt64(length)
            if length == count { return bytes }
            result.append(bytes)
        }
        return result
    }
}
