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

public enum BackupPartError: Error, LocalizedError, Equatable, Sendable {
    case missing(id: UUID, parts: [Int], expected: Int)
    case duplicate(id: UUID, part: Int, expected: Int)
    case damaged(id: UUID, part: Int, expected: Int)
    case invalidHeader
    case tooManyBackups

    public var errorDescription: String? {
        switch self {
        case let .missing(_, parts, expected):
            let numbers = parts.prefix(8).map(String.init).joined(separator: ", ")
            let more = parts.count > 8 ? " and \(parts.count - 8) more" : ""
            return "Missing \(parts.count == 1 ? "part" : "parts") \(numbers)\(more). Choose all \(expected) parts together."
        case let .duplicate(_, part, expected):
            return "Part \(part) of \(expected) was selected twice. Keep one copy of each part."
        case let .damaged(_, part, expected):
            return "Part \(part) of \(expected) is damaged or changed. Choose a fresh copy of that part."
        case .invalidHeader:
            return "This backup part is incomplete or unreadable. Choose a fresh copy."
        case .tooManyBackups:
            return "Choose up to 32 backups at a time. A complete set of parts counts as one backup."
        }
    }
}

/// A transport for a finished encrypted archive. Checksums identify transfer errors.
/// The archive reader must still authenticate both the catalog and its resources.
public struct BackupPartSet: Sendable {
    public static let filenameExtension = "calc84part"
    public static let magic = Data("C84PART1".utf8)
    public static let headerBytes = 128
    private static let payloadBytes: Int64 = 2_000_000_000
    private static let maximumParts = Int((Int64(VaultLimits.backupBytes) - 1) / payloadBytes + 1)
    public let id: UUID
    public let byteCount: Int64
    public var urls: [URL] { pieces.map(\.url) }
    let pieces: [Piece]

    private init(_ pieces: [Piece]) {
        self.pieces = pieces
        id = pieces[0].header.id
        byteCount = pieces[0].header.total
    }

    public static func partCount(for byteCount: Int64) throws -> Int {
        guard byteCount > 0, byteCount <= Int64(VaultLimits.backupBytes) else { throw VaultError.limit }
        return byteCount <= 2 * payloadBytes ? 1 : Int((byteCount - 1) / payloadBytes + 1)
    }

    // Fixed offsets, big-endian integers. No original filename or credentials.
    // Magic (8), set UUID (16), five UInt64s (40), payload SHA256 (32),
    // then SHA256 of the first 96 bytes. Ordinals start at 1.
    struct Header: Equatable, Sendable {
        let id: UUID
        let number: Int
        let count: Int
        let total: Int64
        let width: Int64
        let length: Int64
        let digest: Data

        var damaged: BackupPartError { .damaged(id: id, part: number, expected: count) }

        func encoded() -> Data {
            var data = magic
            withUnsafeBytes(of: id.uuid) { data.append(contentsOf: $0) }
            for field in [Int64(number), Int64(count), total, width, length] {
                withUnsafeBytes(of: field.bigEndian) { data.append(contentsOf: $0) }
            }
            data.append(digest)
            data.append(contentsOf: SHA256.hash(data: data))
            return data
        }

        static func read(_ input: FileHandle) throws -> Header {
            let size = try input.seekToEnd()
            try input.seek(toOffset: 0)
            guard size >= headerBytes else { throw BackupPartError.invalidHeader }
            let data = try VaultStream.exact(headerBytes, from: input)
            guard data.starts(with: magic) else { throw BackupPartError.invalidHeader }
            let id = UUID(uuid: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: uuid_t.self) })
            func field(_ offset: Int) -> Int64 {
                Int64(bigEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Int64.self) })
            }
            let number = field(24), count = field(32), total = field(40), width = field(48), length = field(56)
            guard count >= 3, count <= maximumParts, number > 0, number <= count else {
                throw BackupPartError.invalidHeader
            }
            let header = Header(id: id, number: Int(number), count: Int(count), total: total, width: width,
                                length: length, digest: data.subdata(in: 64..<96))
            // Bound all untrusted operands before multiplication or conversion.
            guard total >= 32, total <= VaultLimits.backupBytes, width > 0, width <= payloadBytes,
                  total <= 2 * payloadBytes || width == payloadBytes,
                  count == 1 + (total - 1) / width,
                  length == min(width, total - (number - 1) * width),
                  size == UInt64(headerBytes) + UInt64(length),
                  data.suffix(32).elementsEqual(SHA256.hash(data: data.prefix(96))) else {
                throw header.damaged
            }
            return header
        }
    }

    struct Piece: Sendable {
        let url: URL
        let header: Header

        func open() throws -> FileHandle {
            try Task.checkCancellation()
            do {
                _ = try BackupArchiveSource.fileSize(url)
                let input = try FileHandle(forReadingFrom: url)
                do {
                    guard try Header.read(input) == header else { throw header.damaged }
                    return input
                } catch {
                    try? input.close()
                    throw error
                }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                throw BackupPartError.missing(id: header.id, parts: [header.number], expected: header.count)
            } catch is BackupPartError { throw header.damaged }
        }
    }

    private static func partFile(_ url: URL) throws -> FileHandle? {
        guard try BackupArchiveSource.fileSize(url) >= magic.count else { return nil }
        let input = try FileHandle(forReadingFrom: url)
        guard try VaultStream.exact(magic.count, from: input) == magic else {
            try input.close()
            return nil
        }
        return input
    }

    public static func hasSignature(_ url: URL) throws -> Bool {
        guard let input = try partFile(url) else { return false }
        try input.close()
        return true
    }

    /// Check the transport header before adding a picker retry to a retained
    /// selection. This identifies a piece, it does not authenticate its payload.
    public static func partInfo(_ url: URL) throws -> (id: UUID, number: Int, count: Int)? {
        guard let input = try partFile(url) else { return nil }
        defer { try? input.close() }
        let header = try Header.read(input)
        return (header.id, header.number, header.count)
    }

    /// Read only the headers. Preserve the first selection order across backups,
    /// and order the parts of each backup by ordinal regardless of filenames.
    public static func group(_ urls: [URL]) throws -> [BackupArchiveSource] {
        guard urls.count <= 32 * maximumParts else { throw BackupPartError.tooManyBackups }
        enum Entry { case single(URL), parts(UUID) }
        var order = [Entry]()
        var sets = [UUID: [Int: Piece]]()
        var first = [UUID: Header]()
        for url in urls {
            try Task.checkCancellation()
            if let input = try partFile(url) {
                defer { try? input.close() }
                let header = try Header.read(input)
                if let reference = first[header.id] {
                    guard reference.count == header.count, reference.total == header.total,
                          reference.width == header.width else { throw header.damaged }
                } else {
                    first[header.id] = header
                    order.append(.parts(header.id))
                }
                guard sets[header.id]?[header.number] == nil else {
                    throw BackupPartError.duplicate(id: header.id, part: header.number, expected: header.count)
                }
                sets[header.id, default: [:]][header.number] = Piece(url: url, header: header)
            } else {
                try BackupFileProbe.validate(url)
                order.append(.single(url))
            }
            guard order.count <= 32 else { throw BackupPartError.tooManyBackups }
        }
        return try order.map { entry in
            switch entry {
            case .single(let url): return .single(url)
            case .parts(let id):
                guard let pieces = sets[id], let header = first[id] else { throw BackupPartError.invalidHeader }
                let missing = (1...header.count).filter { pieces[$0] == nil }
                guard missing.isEmpty else {
                    throw BackupPartError.missing(id: id, parts: missing, expected: header.count)
                }
                return .parts(BackupPartSet(pieces.values.sorted { $0.header.number < $1.header.number }))
            }
        }
    }

    // A provider can replace a closed part before readback or cancellation.
    // Capture identity from our exclusive handle. Cleanup must never follow
    // a link or recursively remove a replacement directory.
    private struct CreatedPart {
        let url: URL
        #if canImport(Darwin)
        let identity: stat
        #else
        // Linux Foundation may report mutable inode change time as the
        // creation date. Keep the inode alive for the lifetime of this split.
        let retained: FileHandle
        #endif

        init(_ url: URL, output: FileHandle) throws {
            var info = stat()
            guard fstat(output.fileDescriptor, &info) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            self.url = url
            #if canImport(Darwin)
            identity = info
            #else
            let descriptor = fcntl(output.fileDescriptor, F_DUPFD_CLOEXEC, 0)
            guard descriptor >= 0 else {
                let error = errno
                Self.remove(url, matching: info)
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
            }
            retained = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            #endif
        }

        func removeIfOwned() {
            #if canImport(Darwin)
            Self.remove(url, matching: identity)
            #else
            var current = stat()
            guard fstat(retained.fileDescriptor, &current) == 0 else { return }
            Self.remove(url, matching: current)
            #endif
        }

        private static func remove(_ url: URL, matching identity: stat) {
            url.path.withCString { path in
                var current = stat()
                guard lstat(path, &current) == 0, current.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                      current.st_dev == identity.st_dev, current.st_ino == identity.st_ino else { return }
                #if canImport(Darwin)
                guard current.st_birthtimespec.tv_sec == identity.st_birthtimespec.tv_sec,
                      current.st_birthtimespec.tv_nsec == identity.st_birthtimespec.tv_nsec else { return }
                #endif
                _ = unlink(path)
            }
        }
    }

    public static func split(_ archive: URL, into directory: URL, expectedDigest: Data? = nil,
                             progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws -> BackupPartSet {
        try split(archive, into: directory, partBytes: payloadBytes, expectedDigest: expectedDigest, progress: progress)
    }

    /// Small widths allow the real transport to be exercised with disposable fixtures.
    static func split(_ archive: URL, into directory: URL, partBytes: Int64, id: UUID = UUID(),
                      expectedDigest: Data? = nil, progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws -> BackupPartSet {
        try Task.checkCancellation()
        let total = try BackupArchiveSource.fileSize(archive)
        guard partBytes > 0, partBytes <= payloadBytes, total > 2 * partBytes,
              total >= 32, total <= VaultLimits.backupBytes else { throw VaultError.invalidBackup }
        let count = Int((total - 1) / partBytes + 1)
        guard count <= maximumParts else { throw VaultError.limit }
        let folder = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard folder.isDirectory == true, folder.isSymbolicLink != true else { throw VaultError.invalidBackup }
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        guard try VaultStream.exact(8, from: input) == Calc84BackupArchive.magic else { throw VaultError.invalidBackup }
        let envelope = try VaultStream.number(from: input)
        try input.seek(toOffset: UInt64(total - 16))
        guard envelope > 0, envelope <= Calc84BackupArchive.envelopeLimit,
              envelope <= UInt64((total - 32) / 2), try VaultStream.number(from: input) == envelope,
              try VaultStream.exact(8, from: input) == Calc84BackupArchive.footerMagic else {
            throw VaultError.invalidBackup
        }
        try input.seek(toOffset: 0)
        var created = [CreatedPart](), pieces = [Piece]()
        var complete = false
        defer { if !complete { for part in created { part.removeIfOwned() } } }
        // Recognizable but deliberately invalid until the payload is complete.
        // A force-quit leaves a part that Files import can identify as incomplete.
        let unfinished = magic + Data(count: headerBytes - magic.count)
        var lastReport = ProcessInfo.processInfo.systemUptime
        var completed: Int64 = 0
        progress(0, 2 * total)
        func advance(_ bytes: Int64) {
            completed += bytes
            let now = ProcessInfo.processInfo.systemUptime
            if completed != total, completed < total * 2, now - lastReport >= 0.1 {
                progress(completed, 2 * total)
                lastReport = now
            }
        }
        for number in 1...count {
            try Task.checkCancellation()
            // The ordinal should remain visible in Files even in narrow columns.
            let name = "Library \(String(format: "%03d", number)) of \(count) - \(id.uuidString.prefix(8))"
            let url = directory.appendingPathComponent(name).appendingPathExtension(filenameExtension)
            let output = try Calc84BackupArchive.createExclusive(url)
            var closed = false
            defer { if !closed { try? output.close() } }
            created.append(try CreatedPart(url, output: output))
            try output.write(contentsOf: unfinished)
            let length = min(partBytes, total - Int64(number - 1) * partBytes)
            let digest = try transfer(input, count: length, into: output, advance: advance)
            let header = Header(id: id, number: number, count: count, total: total, width: partBytes,
                                length: length, digest: digest)
            try output.seek(toOffset: 0)
            try output.write(contentsOf: header.encoded())
            try output.synchronize()
            try output.close()
            closed = true
            pieces.append(Piece(url: url, header: header))
        }
        guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw VaultError.changed }
        // Reaching the last payload byte still leaves the last header unwritten.
        // Announce readback only after every header is final and every file closed.
        try Task.checkCancellation()
        progress(total, 2 * total)
        lastReport = ProcessInfo.processInfo.systemUptime
        try Task.checkCancellation()
        let set = BackupPartSet(pieces)
        let actual = try set.check(includeDigest: expectedDigest != nil, advance: advance)
        if let expectedDigest, expectedDigest != actual { throw VaultError.changed }
        try Task.checkCancellation()
        progress(2 * total, 2 * total)
        try Task.checkCancellation()
        complete = true
        return set
    }

    public func verify() throws {
        _ = try check(includeDigest: false) { _ in }
    }

    /// A receipt describes the encrypted archive and is identical whether the
    /// user saved one file or a numbered set. Transport headers are excluded.
    public func verifiedDigest(progress: @Sendable (Int64, Int64) -> Void = { _, _ in }) throws -> Data {
        var completed: Int64 = 0
        var last = ProcessInfo.processInfo.systemUptime
        progress(0, byteCount)
        let digest = try check(includeDigest: true) { amount in
            completed += amount
            let now = ProcessInfo.processInfo.systemUptime
            if now - last >= 0.1 && completed < byteCount {
                progress(completed, byteCount)
                last = now
            }
        }
        progress(byteCount, byteCount)
        try Task.checkCancellation()
        return digest
    }

    private func check(includeDigest: Bool, advance: (Int64) -> Void) throws -> Data {
        var whole = SHA256()
        for piece in pieces {
            let input = try piece.open()
            defer { try? input.close() }
            do {
                let digest = try Self.transfer(input, count: piece.header.length, into: nil, advance: advance) { data in
                    if includeDigest { whole.update(data: data) }
                }
                guard digest == piece.header.digest, (try input.read(upToCount: 1) ?? Data()).isEmpty else {
                    throw piece.header.damaged
                }
            } catch is VaultError { throw piece.header.damaged }
        }
        try Task.checkCancellation()
        return includeDigest ? Data(whole.finalize()) : Data()
    }

    private static func transfer(_ input: FileHandle, count: Int64, into output: FileHandle?,
                                 advance: (Int64) -> Void, observe: (Data) -> Void = { _ in }) throws -> Data {
        var hash = SHA256(), remaining = count
        while remaining > 0 {
            try Task.checkCancellation()
            try VaultStream.withChunkPool {
                let data = try VaultStream.exact(min(Int(remaining), VaultLimits.chunkBytes), from: input)
                hash.update(data: data)
                observe(data)
                try output?.write(contentsOf: data)
                remaining -= Int64(data.count)
                advance(Int64(data.count))
            }
        }
        return Data(hash.finalize())
    }
}
