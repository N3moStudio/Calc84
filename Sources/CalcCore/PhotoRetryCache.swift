import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Compare one regular file on either side of a read. A matching length
/// alone cannot tell us if the original file is still at the same path.
struct RegularFileVersion: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified, changed: (Int64, Int64)

    init?(_ file: URL) {
        var info = stat()
        guard file.path.withCString({ lstat($0, &info) }) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        #if canImport(Darwin)
        let m = info.st_mtimespec, c = info.st_ctimespec
        #else
        let m = info.st_mtim, c = info.st_ctim
        #endif
        modified = (Int64(m.tv_sec), Int64(m.tv_nsec))
        changed = (Int64(c.tv_sec), Int64(c.tv_nsec))
    }
    static func == (a: Self, b: Self) -> Bool {
        a.device == b.device && a.inode == b.inode && a.size == b.size &&
            a.modified == b.modified && a.changed == b.changed
    }
}

/// An anonymous retry can compare each pick to every earlier copy with the
/// same length. Remember only verified nonmatches, never a reason to drop a
/// pick. A possible duplicate always gets a fresh, authenticated read.
struct PhotoRetryCache {
    private var verified: [UUID: (version: RegularFileVersion, digest: Data)] = [:]

    mutating func matches(_ incoming: Data, id: UUID, file: URL, read: () throws -> Data) throws -> Bool {
        try Task.checkCancellation()
        let version = RegularFileVersion(file)
        if let prior = verified[id], prior.version == version, prior.digest != incoming { return false }
        verified[id] = nil
        let digest = try read()
        if let version {
            guard version == RegularFileVersion(file) else { throw VaultError.changed }
            verified[id] = (version, digest)
        }
        return digest == incoming
    }
}
