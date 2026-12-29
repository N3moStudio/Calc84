import Foundation

extension CloudTransfer {
    /// Fixed for v3 catalogs. Part names are derived locally, never supplied
    /// by a server. The complete encrypted object's SHA-256 is in every name.
    public static let partBytes = 16 * 1024 * 1024

    static func uploadParts(_ record: CloudRecord, source: URL, path: String,
                            store: any CloudStore, scratch: URL, trusted: Bool,
                            progress: @Sendable (Int) async -> Void) async throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var sourceChecked = false
        for offset in stride(from: 0, to: record.bytes, by: partBytes) {
            try Task.checkCancellation()
            let length = min(partBytes, record.bytes - offset)
            let remote = path + ".part-\(offset / partBytes)"
            let size = try await store.size(path: remote)
            try Task.checkCancellation()
            // A receipt is valid only after every part of this object was
            // verified. For interrupted objects compare existing bytes too.
            if size == length, trusted {
                await progress(offset + length)
                continue
            }
            if !sourceChecked {
                guard try CloudBackup.hash(source) == record.sha256 else { throw VaultError.changed }
                sourceChecked = true
            }
            try input.seek(toOffset: UInt64(offset))
            let chunk = try VaultStream.exact(length, from: input)
            let check = scratch.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: check) }
            if size == length {
                try await readPublished(remote, store: store, to: check, maximum: length)
                if try Data(contentsOf: check) == chunk {
                    await progress(offset + length)
                    continue
                }
                try FileManager.default.removeItem(at: check)
            }
            try Task.checkCancellation()
            let part = scratch.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: part) }
            try chunk.write(to: part, options: .withoutOverwriting)
            try Task.checkCancellation()
            try await store.upload(file: part, path: remote)
            try await readPublished(remote, store: store, to: check, maximum: length)
            guard try Data(contentsOf: check) == chunk else { throw VaultError.invalidBackup }
            await progress(offset + length)
        }
        try Task.checkCancellation()
        if sourceChecked, try CloudBackup.hash(source) != record.sha256 { throw VaultError.changed }
    }

    /// Both selective import and full recovery use the same validation.
    /// Leave no partial object at the caller's destination on cancellation.
    public static func downloadObject(_ record: CloudRecord, snapshot: CloudSnapshot,
                                      store: any CloudStore, to url: URL) async throws {
        try Task.checkCancellation()
        guard snapshot.records.contains(record), !FileManager.default.fileExists(atPath: url.path)
        else { throw VaultError.invalidBackup }
        let path = snapshot.objectPath(record)
        let folder = url.deletingLastPathComponent()
        let staging = folder.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        if snapshot.segmentedIDs?.contains(record.id) == true {
            let output = try VaultStream.newFile(staging)
            do {
                for offset in stride(from: 0, to: record.bytes, by: partBytes) {
                    try Task.checkCancellation()
                    let length = min(partBytes, record.bytes - offset)
                    let part = folder.appendingPathComponent(UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: part) }
                    try await store.download(path: path + ".part-\(offset / partBytes)", to: part, maximum: length)
                    guard try part.resourceValues(forKeys: [.fileSizeKey]).fileSize == length else {
                        throw VaultError.invalidBackup
                    }
                    let input = try FileHandle(forReadingFrom: part)
                    defer { try? input.close() }
                    try VaultStream.copy(input, to: output, count: length)
                }
                try output.close()
            } catch { try? output.close(); throw error }
        } else {
            try await store.download(path: path, to: staging, maximum: record.bytes)
        }
        try Task.checkCancellation()
        guard try staging.resourceValues(forKeys: [.fileSizeKey]).fileSize == record.bytes,
              try CloudBackup.hash(staging) == record.sha256 else { throw VaultError.invalidBackup }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: staging, to: url)
    }
}
