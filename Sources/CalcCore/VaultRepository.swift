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

/// Access only through the serial VaultEngine actor.
public final class VaultRepository {
    public let root: URL
    private let fm = FileManager.default
    private var key: SymmetricKey?
    private var header: VaultHeader?
    private var photoComparison = PhotoRetryCache()
    private var photoImportSession = UUID() {
        didSet { photoComparison = PhotoRetryCache() }
    }
    private var manifest: VaultManifest? {
        didSet { cachedPositions = nil }
    }
    // A read session may request thousands of thumbnails. Keep only their positions,
    // never the payloads. Replacing the manifest (including lock) clears the index.
    private var cachedPositions: [UUID: Int]?
    private var positions: [UUID: Int] {
        if let cachedPositions { return cachedPositions }
        guard let manifest else { return [:] }
        let lookup = Self.positions(in: manifest.items)
        cachedPositions = lookup
        return lookup
    }
    private static func positions(in items: [VaultItem]) -> [UUID: Int] {
        Dictionary(uniqueKeysWithValues: items.indices.lazy.map { (items[$0].id, $0) })
    }
    private func item(for id: UUID) -> VaultItem? {
        positions[id].map { items[$0] }
    }
    public private(set) var restorationRecoveredMetadata = false
    public private(set) var restoredBackupCreatedAt: Date?
    public var exists: Bool { fm.fileExists(atPath: root.path) }
    public var isUnlocked: Bool { key != nil }
    public var items: [VaultItem] { manifest?.items ?? [] }
    public init(root: URL) { self.root = root }

    public func create(password: String) throws {
        guard !exists else { throw VaultError.exists }
        guard password.count >= 14, password.utf8.count <= 1024 else { throw VaultError.invalidPassword }
        var header = VaultHeader(version: 2, id: UUID(), salt: VaultCrypto.random(32), rounds: VaultCrypto.rounds)
        let key = SymmetricKey(data: VaultCrypto.random(32))
        let wrapping = try VaultCrypto.derive(password: VaultCode.normalizeRecovery(password), salt: header.salt, rounds: header.rounds)
        header.wrappedKey = try VaultCrypto.seal(key.withUnsafeBytes { Data($0) }, key: wrapping,
            context: Self.context(header, "key"))
        let next = VaultManifest()
        let stage = try stagingDirectory()
        defer { try? fm.removeItem(at: stage) }
        try Self.write(JSONEncoder().encode(header), to: stage.appendingPathComponent("header.json"))
        try Self.write(VaultCrypto.seal(JSONEncoder().encode(next), key: key,
            context: Self.context(header, "manifest")), to: stage.appendingPathComponent("index.enc"))
        try fm.moveItem(at: stage, to: root)
        self.header = header; self.key = key; manifest = next
    }

    public func unlock(password: String) throws {
        lock()
        let candidate = try readHeader()
        try finishUnlock(candidate, key: Self.recoveryKey(password, header: candidate))
    }
    public func unlock(credential: VaultCredential) throws {
        lock()
        let candidate = try readHeader()
        guard credential.id == candidate.id, credential.key.count == 32 else { throw VaultError.locked }
        try finishUnlock(candidate, key: SymmetricKey(data: credential.key))
    }
    public func credential() throws -> VaultCredential {
        guard let key, let header else { throw VaultError.locked }
        return VaultCredential(id: header.id, key: key.withUnsafeBytes { Data($0) })
    }
    public func identifier() throws -> UUID { try readHeader().id }
    /// Explicit destructive reset only. Bind confirmation to the library identity
    /// so a stale request cannot erase a replacement library or external backups.
    public func erase(expectedID: UUID) throws {
        guard try identifier() == expectedID else { throw VaultError.changed }
        guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw VaultError.changed
        }
        lock()
        try fm.removeItem(at: root)
    }
    private func readHeader() throws -> VaultHeader {
        let h = try JSONDecoder().decode(VaultHeader.self, from: Self.read(root.appendingPathComponent("header.json"), limit: 4096))
        try h.validate(); return h
    }
    private func finishUnlock(_ candidate: VaultHeader, key: SymmetricKey) throws {
        let encrypted = try Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes)
        let decoded = try Self.decodeManifest(encrypted, header: candidate, key: key)
        self.key = key; header = candidate; manifest = decoded
        // Only this authenticated index knows which published resources
        // belong to the library, including protected and deleted copies.
        BackupImportStage.recover(at: root, header: candidate, key: key, items: decoded.items, index: encrypted)
        let unfinished = decoded.items.filter { $0.pendingImport == true }
        do { if !unfinished.isEmpty {
            var cleaned = decoded; cleaned.items.removeAll { $0.pendingImport == true }
            // Keep the reservations until their partial files are gone. A second
            // interruption can repeat cleanup, even if the disk was nearly full.
            for item in unfinished {
                do { try fm.removeItem(at: assetURL(item.id)) }
                catch CocoaError.fileNoSuchFile { }
            }
            try persist(cleaned, key: key, header: candidate); manifest = cleaned
        } } catch { lock(); throw error }
    }
    private static func recoveryKey(_ password: String, header: VaultHeader) throws -> SymmetricKey {
        let derived = try VaultCrypto.derive(password: header.version == 2 ? VaultCode.normalizeRecovery(password) : password,
            salt: header.salt, rounds: header.rounds)
        guard header.version == 2, let wrapped = header.wrappedKey else { return derived }
        let bytes = try VaultCrypto.open(wrapped, key: derived, context: context(header, "key"))
        guard bytes.count == 32 else { throw VaultError.invalidBackup }
        return SymmetricKey(data: bytes)
    }
    public func lock() {
        key = nil; header = nil; manifest = nil
        restoredBackupCreatedAt = nil
        photoImportSession = UUID()
    }

    @discardableResult
    public func add(data: Data, name: String, contentType: String, details: MediaDetails = .init(), pending: Bool = false) throws -> VaultItem {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        guard data.count <= VaultLimits.memoryBytes, next.items.count < VaultLimits.itemCount,
              next.items.reduce(0, { $0 + $1.byteCount }) + data.count < VaultLimits.libraryBytes else { throw VaultError.limit }
        var item = VaultItem(id: UUID(), name: String(name.prefix(180)), contentType: String(contentType.prefix(120)), byteCount: data.count, added: Date())
        item.isScreenshot = details.isScreenshot
        item.captured = details.captured; item.duration = details.duration
        item.latitude = details.latitude; item.longitude = details.longitude; item.storageVersion = 2; item.pendingImport = pending
        let path = assetURL(item.id)
        do {
            try VaultStream.encrypt(data, to: path, key: key, context: Self.context(header, item.id.uuidString))
            let checked = try VaultStream.read(path, size: data.count, key: key, context: Self.context(header, item.id.uuidString))
            guard checked == data else { throw VaultError.wrongPasswordOrDamaged }
            next.items.insert(item, at: 0)
            try persist(next, key: key, header: header); manifest = next
        } catch { try? fm.removeItem(at: path); throw error }
        return item
    }

    @discardableResult
    public func add(file: URL, name: String, contentType: String, details: MediaDetails = .init(), pending: Bool = false) throws -> VaultItem {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size >= 0, size <= VaultLimits.fileBytes, next.items.count < VaultLimits.itemCount,
              next.items.reduce(0, { $0 + $1.byteCount }) + size < VaultLimits.libraryBytes else { throw VaultError.limit }
        var item = VaultItem(id: UUID(), name: String(name.prefix(180)), contentType: String(contentType.prefix(120)), byteCount: size, added: Date())
        item.isScreenshot = details.isScreenshot
        item.captured = details.captured; item.duration = details.duration
        item.latitude = details.latitude; item.longitude = details.longitude; item.storageVersion = 2; item.pendingImport = pending
        let path = assetURL(item.id)
        do {
            try VaultStream.encrypt(file, to: path, size: size, key: key, context: Self.context(header, item.id.uuidString))
            // Read back/authenticate before publishing the index entry.
            try VaultStream.decrypt(path, to: nil, size: size, key: key, context: Self.context(header, item.id.uuidString))
            next.items.insert(item, at: 0)
            try persist(next, key: key, header: header); manifest = next
        } catch { try? fm.removeItem(at: path); throw error }
        return item
    }
    // This file is local to the vault. It is deliberately separate from index.enc,
    // so no Photos identifiers travel in a manual backup or a cloud snapshot.
    private var photoQueueURL: URL { root.appendingPathComponent("photo-import.enc") }

    func matchesSavedPhoto(_ ids: Set<UUID>, file: URL, companion: URL?, sourceDigests: PhotoSourceDigests?) throws -> Bool {
        guard let key, let header else { throw VaultError.locked }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
        let candidates = ids.compactMap { item(for: $0) }.filter {
            $0.byteCount == size && ($0.companionID != nil) == (companion != nil)
        }
        guard !candidates.isEmpty else { return false }
        let digest = try BackupCopy.digest(file)
        // A damaged staging copy could coincide with an earlier photo. Never
        // drop its reservation as a repeat unless the delivered bytes agree.
        if let sourceDigests {
            guard sourceDigests.primary == digest, (sourceDigests.motion != nil) == (companion != nil)
            else { throw CocoaError(.fileReadCorruptFile) }
        }
        var motionDigest: Data?
        func matches(_ item: VaultItem, _ incoming: Data) throws -> Bool {
            let path = assetURL(item.id)
            return try photoComparison.matches(incoming, id: item.id, file: path) {
                try VaultStream.digest(path, size: item.byteCount, key: key,
                                       context: Self.context(header, item.id.uuidString))
            }
        }
        for copy in candidates where try matches(copy, digest) {
            guard let companion else { return true }
            guard let id = copy.companionID, let motion = item(for: id) else { throw VaultError.missing }
            if motionDigest == nil {
                motionDigest = try BackupCopy.digest(companion)
                if let expected = sourceDigests?.motion, motionDigest != expected { throw CocoaError(.fileReadCorruptFile) }
            }
            if let motionDigest, try matches(motion, motionDigest) { return true }
        }
        return false
    }

    // Read one bounded, private regular file. A dangling link is not an empty
    // selection, and a transient file protection error is not a damaged record.
    private func photoRecord() throws -> (bytes: Data, fileID: UInt64)? {
        let descriptor = photoQueueURL.path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT { return nil }
            if code == ELOOP { throw VaultError.limit }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        let input = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1,
              info.st_size >= 0, info.st_size <= PhotoImportQueue.maximumBytes else { throw VaultError.limit }
        let data = try VaultStream.exact(Int(info.st_size), from: input)
        guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw VaultError.changed }
        return (data, UInt64(info.st_ino))
    }

    func loadPhotoQueue() throws -> PhotoImportQueue? {
        guard let key, let header, manifest != nil else { throw VaultError.locked }
        guard let record = try photoRecord() else { return nil }
        let data = try VaultCrypto.open(record.bytes, key: key, context: Self.context(header, "photo-import-v1"))
        let queue = try JSONDecoder().decode(PhotoImportQueue.self, from: data)
        try queue.validate()
        return queue
    }

    func unreadablePhotoImport() throws -> PhotoImportRecovery? {
        guard let key, let header, manifest != nil else { throw VaultError.locked }
        let directory = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard directory.isDirectory == true, directory.isSymbolicLink != true else { return nil }
        let current = try readHeader()
        guard current.id == header.id, current.salt == header.salt, current.wrappedKey == header.wrappedKey
        else { throw VaultError.changed }
        let record: (bytes: Data, fileID: UInt64)
        do {
            guard let file = try photoRecord() else { return nil }
            record = file
        } catch VaultError.limit { return nil }
        // If authentication succeeds, leave even an unrecognized schema alone.
        // A future app may understand data that this build cannot decode.
        do {
            _ = try VaultCrypto.open(record.bytes, key: key, context: Self.context(header, "photo-import-v1"))
            return nil
        } catch VaultError.wrongPasswordOrDamaged {
            return PhotoImportRecovery(libraryID: header.id, sessionID: photoImportSession,
                                       fileID: record.fileID, fingerprint: Data(SHA256.hash(data: record.bytes)))
        }
    }

    func setAsidePhotoImport(_ recovery: PhotoImportRecovery) throws {
        guard try unreadablePhotoImport() == recovery else { throw VaultError.changed }
        try Task.checkCancellation()
        // Rename within the library so the original bytes survive even a crash.
        // Local records never enter the manifest, backup list or cloud catalog.
        var source = photoQueueURL
        let destination = root.appendingPathComponent("photo-import-" + UUID().uuidString + ".saved")
        #if os(iOS)
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: source.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try source.setResourceValues(values)
        #else
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path)
        #endif
        guard try unreadablePhotoImport() == recovery else { throw VaultError.changed }
        try Task.checkCancellation()
        try fm.moveItem(at: source, to: destination)
        photoImportSession = UUID()
    }

    func savePhotoQueue(_ queue: PhotoImportQueue?) throws {
        guard let key, let header, manifest != nil else { throw VaultError.locked }
        guard let queue else {
            try fm.removeItem(at: photoQueueURL)
            photoImportSession = UUID()
            return
        }
        try queue.validate()
        let data = try JSONEncoder().encode(queue)
        let encrypted = try VaultCrypto.seal(data, key: key, context: Self.context(header, "photo-import-v1"))
        // Make room now for every outstanding UUID and its JSON punctuation.
        // A successful reservation must still fit when all copies are saved.
        guard encrypted.count + (queue.total - queue.completed) * 39 <= PhotoImportQueue.maximumBytes
        else { throw VaultError.limit }
        try Self.write(encrypted, to: photoQueueURL)
        #if os(iOS)
        var url = photoQueueURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #endif
    }

    func needsCaptureThumbnail(_ receipt: CaptureReceipt) throws -> Bool {
        guard let header, let manifest, key != nil, header.id == receipt.libraryID,
              try identifier() == receipt.libraryID else { throw VaultError.locked }
        return item(for: receipt.id) == nil && manifest.items.count + 2 <= VaultLimits.itemCount
    }

    func acceptCapture(_ receipt: CaptureReceipt, file: URL, thumbnail: Data? = nil) throws -> CaptureAcceptance {
        // Check the unlocked session and its current destination before touching the source.
        guard let key, let header, let manifest else { throw VaultError.locked }
        try Task.checkCancellation()
        let isVideo = receipt.format == .movie || receipt.format == .mp4
        guard header.id == receipt.libraryID, try identifier() == receipt.libraryID,
              receipt.captured.timeIntervalSince1970.isFinite, receipt.digest.count == 32,
              receipt.duration.map({ isVideo && $0.isFinite && $0 >= 0 }) ?? true,
              file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost" else {
            throw VaultError.changed
        }
        // Do not overwrite a newer index or acknowledge a missing or damaged commit.
        let index = try Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes)
        let current = try Self.decodeManifest(index, header: header, key: key)
        guard current.items == manifest.items, current.cloudPreferences == manifest.cloudPreferences,
              current.albumPreferences == manifest.albumPreferences, current.albumDirectory == manifest.albumDirectory else {
            throw VaultError.changed
        }

        var incoming = file
        incoming.removeAllCachedResourceValues()
        let library = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        guard !incoming.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: library) else {
            throw VaultError.changed
        }
        let source = try incoming.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard source.isRegularFile == true, source.isSymbolicLink != true,
              let size = source.fileSize, size > 0, size <= VaultLimits.fileBytes else { throw VaultError.changed }

        let path = assetURL(receipt.id)
        if let existing = item(for: receipt.id) {
            // A crash may have followed the commit but preceded acknowledgement.
            // Match the bytes on both sides. Never reapply defaults over user edits.
            guard existing.visible, existing.storageVersion == 2, existing.byteCount == size,
                  existing.contentType == receipt.format.rawValue, existing.companionID == nil,
                  try BackupCopy.digest(incoming) == receipt.digest,
                  try VaultStream.digest(path, size: size, key: key,
                                         context: Self.context(header, receipt.id.uuidString)) == receipt.digest else {
                throw VaultError.changed
            }
            // Never regenerate or overwrite a committed preview on replay.
            // The existing association must still reference a checked resource.
            for preview in try importResources(for: existing).dropFirst() {
                try Self.authenticateResource(preview, at: assetURL(preview.id), key: key, header: header)
            }
            return .alreadyPresent
        }
        // Never let transaction rollback delete a pre-existing orphan or link.
        do {
            _ = try fm.attributesOfItem(atPath: path.path)
            throw VaultError.exists
        } catch CocoaError.fileReadNoSuchFile { }

        // Preview generation is optional. Never spend the final resource
        // slot or remaining library capacity on a derivative over its original.
        let preview = thumbnail.flatMap { data -> Data? in
            guard !data.isEmpty, data.count <= VaultLimits.memoryBytes,
                  current.items.count + 2 <= VaultLimits.itemCount,
                  current.items.reduce(0, { $0 + $1.byteCount }) + size + data.count < VaultLimits.libraryBytes
            else { return nil }
            return data
        }
        try addMedia(file: incoming, name: receipt.format.name, contentType: receipt.format.rawValue,
                     details: MediaDetails(captured: receipt.captured, duration: receipt.duration),
                     companion: nil, companionType: nil, thumbnail: preview, capture: receipt)
        return .imported
    }

    func addMedia(file: URL, name: String, contentType: String, details: MediaDetails,
                  companion: URL?, companionType: String?, thumbnail: Data?, photoID: UUID? = nil,
                  sourceDigests: PhotoSourceDigests? = nil) throws {
        if let photoID {
            guard item(for: photoID) == nil else { throw VaultError.changed }
            do {
                _ = try fm.attributesOfItem(atPath: assetURL(photoID).path)
                throw VaultError.exists
            } catch CocoaError.fileReadNoSuchFile { }
        }
        try addMedia(file: file, name: name, contentType: contentType, details: details,
                     companion: companion, companionType: companionType, thumbnail: thumbnail, capture: nil, photoID: photoID,
                     sourceDigests: sourceDigests)
    }

    /// Reserve the entire asset in one index update. Unlock cleans these reservations
    /// after interruption. Only the final index update makes the photo visible.
    private func addMedia(file: URL, name: String, contentType: String, details: MediaDetails,
                          companion: URL?, companionType: String?, thumbnail: Data?, capture: CaptureReceipt?, photoID: UUID? = nil,
                          sourceDigests: PhotoSourceDigests? = nil) throws {
        guard let key, let header, let previous = manifest else { throw VaultError.locked }
        if let sourceDigests {
            guard photoID != nil, (sourceDigests.motion != nil) == (companion != nil)
            else { throw CocoaError(.fileReadCorruptFile) }
        }
        func record(_ name: String, _ type: String, _ size: Int, id: UUID = UUID()) throws -> VaultItem {
            guard size >= 0, size <= VaultLimits.fileBytes else { throw VaultError.limit }
            var item = VaultItem(id: id, name: String(name.prefix(180)), contentType: String(type.prefix(120)),
                                 byteCount: size, added: Date())
            item.storageVersion = 2
            item.pendingImport = true
            return item
        }
        func fileRecord(_ url: URL, _ name: String, _ type: String, id: UUID = UUID()) throws -> VaultItem {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            if photoID != nil {
                // Empty documents are valid in Files. An empty Photos resource
                // is never a recoverable still, video, or Live Photo companion.
                guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) > 0
                else { throw CocoaError(.fileReadCorruptFile) }
            }
            var item = try record(name, type, info.fileSize ?? Int.max, id: id)
            item.captured = details.captured
            item.duration = details.duration
            item.latitude = details.latitude
            item.longitude = details.longitude
            return item
        }

        var main = try fileRecord(file, name, contentType, id: capture?.id ?? photoID ?? UUID())
        if capture != nil {
            main.previewHidden = true
            main.capturedByMe = true
        }
        main.isScreenshot = details.isScreenshot
        let motion = try companion.map { url -> VaultItem in
            var item = try fileRecord(url, "Live Photo video.mov", companionType ?? "com.apple.quicktime-movie")
            item.isCompanion = true
            return item
        }
        let preview = try thumbnail.map { data -> VaultItem in
            guard data.count <= VaultLimits.memoryBytes else { throw VaultError.limit }
            var item = try record("thumbnail.jpg", "public.jpeg", data.count)
            item.isThumbnail = true
            return item
        }
        main.companionID = motion?.id
        main.companionType = motion?.contentType
        main.thumbnailID = preview?.id
        let records = [preview, motion, main].compactMap { $0 }
        guard previous.items.count + records.count <= VaultLimits.itemCount,
              previous.items.reduce(0, { $0 + $1.byteCount }) + records.reduce(0, { $0 + $1.byteCount })
                < VaultLimits.libraryBytes else { throw VaultError.limit }

        var next = previous
        next.items.insert(contentsOf: records, at: 0)
        try persist(next, key: key, header: header)
        manifest = next
        func writeFile(_ url: URL, item: VaultItem) throws {
            let path = assetURL(item.id)
            let context = Self.context(header, item.id.uuidString)
            try VaultStream.encrypt(url, to: path, size: item.byteCount, key: key, context: context)
            // Compare against the bytes delivered by Photos in the existing
            // verification pass. No second provider read or whole-video buffer.
            let expected = item.isCompanion == true ? sourceDigests?.motion : (sourceDigests?.primary ?? capture?.digest)
            if let expected {
                guard try VaultStream.digest(path, size: item.byteCount, key: key, context: context) == expected else {
                    if capture != nil { throw VaultError.changed }
                    throw CocoaError(.fileReadCorruptFile)
                }
            } else {
                try VaultStream.decrypt(path, to: nil, size: item.byteCount, key: key, context: context)
            }
        }
        do {
            try writeFile(file, item: main)
            if let companion, let motion { try writeFile(companion, item: motion) }
            if let thumbnail, let preview {
                let path = assetURL(preview.id)
                let context = Self.context(header, preview.id.uuidString)
                try VaultStream.encrypt(thumbnail, to: path, key: key, context: context)
                guard try VaultStream.read(path, size: preview.byteCount, key: key, context: context) == thumbnail else {
                    throw VaultError.wrongPasswordOrDamaged
                }
            }
            try Task.checkCancellation()
            for index in records.indices { next.items[index].pendingImport = false }
            if capture != nil {
                // Exclude before the first visible commit, preserving providers' existing choices.
                var preferences = next.cloudPreferences ?? .init()
                for provider in CloudProvider.backupProviders {
                    preferences[provider].blocked.insert(main.id)
                }
                try preferences.validate(items: next.items)
                next.cloudPreferences = preferences
            }
            try persist(next, key: key, header: header)
            manifest = next
        } catch {
            for item in records { try? fm.removeItem(at: assetURL(item.id)) }
            // A failed rollback leaves the persisted reservations for unlock to clean.
            try persist(previous, key: key, header: header)
            manifest = previous
            throw error
        }
    }
    public func associate(primary: UUID, companion: UUID?, thumbnail: UUID?) throws {
        guard let key, let header, var next = manifest,
              let p = next.items.firstIndex(where: { $0.id == primary }) else { throw VaultError.locked }
        next.items[p].pendingImport = false
        if let companion, let c = next.items.firstIndex(where: { $0.id == companion }) {
            next.items[p].companionID = companion; next.items[p].companionType = next.items[c].contentType
            next.items[c].isCompanion = true
            next.items[c].pendingImport = false
        }
        if let thumbnail, let t = next.items.firstIndex(where: { $0.id == thumbnail }) {
            next.items[p].thumbnailID = thumbnail; next.items[t].isThumbnail = true
            next.items[t].pendingImport = false
        }
        try persist(next, key: key, header: header); manifest = next
    }
    public func contents(of id: UUID) throws -> Data {
        guard let item = item(for: id) else { throw isUnlocked ? VaultError.missing : VaultError.locked }
        guard item.byteCount <= VaultLimits.memoryBytes else { throw VaultError.limit }
        guard let key, let header else { throw VaultError.locked }
        if item.storageVersion == 2 {
            return try VaultStream.read(assetURL(id), size: item.byteCount, key: key, context: Self.context(header, id.uuidString))
        }
        let data = try VaultCrypto.open(Self.read(assetURL(id), limit: VaultLimits.memoryBytes + 28), key: key, context: Self.context(header, id.uuidString))
        guard data.count == item.byteCount else { throw VaultError.wrongPasswordOrDamaged }
        return data
    }
    public func materialize(id: UUID, to url: URL) throws {
        guard let key, let header else { throw VaultError.locked }
        guard let item = item(for: id) else { throw VaultError.missing }
        guard !fm.fileExists(atPath: url.path) else { throw VaultError.exists }
        if item.storageVersion == 2 {
            try VaultStream.decrypt(assetURL(id), to: url, size: item.byteCount, key: key, context: Self.context(header, id.uuidString))
        } else { try Self.write(contents(of: id), to: url) }
    }
    /// Re-read the committed index and authenticate every resource before allowing
    /// a caller to request deletion of a photo-library original. No plaintext export.
    public func verifyImportedCopies(_ ids: [UUID], allowEmptyDocuments: Bool = false) throws {
        guard let key, let header else { throw VaultError.locked }
        guard !ids.isEmpty else { throw VaultError.missing }
        let committed = try Self.decodeManifest(Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes), header: header, key: key)
        // Build from the authenticated on-disk index, independent of the in-memory view.
        let lookup = Self.positions(in: committed.items)
        for id in Set(ids) {
            try Task.checkCancellation()
            guard let index = lookup[id] else { throw VaultError.missing }
            let item = committed.items[index]
            guard item.visible, item.deletedAt == nil else { throw VaultError.missing }
            for resourceID in [item.id, item.companionID, item.thumbnailID].compactMap({ $0 }) {
                guard let slot = lookup[resourceID], committed.items[slot].pendingImport != true else { throw VaultError.missing }
                if resourceID == item.companionID || (resourceID == item.id && !allowEmptyDocuments) {
                    guard committed.items[slot].byteCount > 0 else { throw CocoaError(.fileReadCorruptFile) }
                }
                try Self.authenticateResource(committed.items[slot], at: assetURL(resourceID), key: key, header: header,
                                              sizeError: .wrongPasswordOrDamaged)
            }
        }
    }
    public func update(id: UUID, favorite: Bool? = nil, album: String? = nil, deleted: Bool? = nil) throws {
        try updateMany(ids: [id], favorite: favorite, album: album, deleted: deleted)
    }
    /// Write one manifest transaction for a snap and any paired video. Original bytes stay intact.
    public func updateCaptureMetadata(id: UUID, captured: Date?, latitude: Double?, longitude: Double?) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        guard let root = next.items.first(where: { $0.id == id && $0.visible && $0.deletedAt == nil }) else {
            throw VaultError.missing
        }
        guard captured?.timeIntervalSince1970.isFinite ?? true,
              (latitude == nil && longitude == nil) ||
              (latitude.map { (-90.0...90.0).contains($0) } == true &&
               longitude.map { (-180.0...180.0).contains($0) } == true) else { throw VaultError.invalidBackup }
        for i in next.items.indices where next.items[i].id == id || next.items[i].id == root.companionID {
            next.items[i].captured = captured
            next.items[i].latitude = latitude
            next.items[i].longitude = longitude
        }
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next
    }
    private func selectedIndices(_ ids: Set<UUID>, visibleOnly: Bool = true) throws -> [Int] {
        guard !ids.isEmpty else { throw VaultError.missing }
        let lookup = positions
        return try ids.map { id in
            guard let i = lookup[id], !visibleOnly || items[i].visible else { throw VaultError.missing }
            return i
        }
    }
    public func setPreviewHidden(ids: Set<UUID>, enabled: Bool) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        let indices = try selectedIndices(ids)
        for i in indices { next.items[i].previewHidden = enabled ? true : nil }
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next
    }

    public func setDeletionProtection(ids: Set<UUID>, enabled: Bool) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        let indices = try selectedIndices(ids)
        for i in indices {
            guard !enabled || next.items[i].deletedAt == nil else { throw VaultError.changed }
            next.items[i].deletionProtected = enabled ? true : nil
        }
        try persist(next, key: key, header: header)
        manifest = next
    }
    // A stale UI or a direct request for a Live Photo companion must not bypass
    // protection. Reject the entire transaction before any manifest/file changes.
    private func checkDeletion(_ ids: Set<UUID>, in items: [VaultItem]) throws {
        for item in items where item.isDeletionProtected {
            if ids.contains(item.id) || item.companionID.map(ids.contains) == true ||
                item.thumbnailID.map(ids.contains) == true { throw DeletionProtectionError.protectedItem }
        }
    }
    public func updateMany(ids: Set<UUID>, favorite: Bool? = nil, album: String? = nil, deleted: Bool? = nil) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        let indices = try selectedIndices(ids, visibleOnly: false)
        if deleted == true { try checkDeletion(ids, in: next.items) }
        let date = Date()
        let names = album.map { LibraryOrganization.names([$0]) }
        let order = names == nil ? 0 : next.nextAlbumOrder
        var changedAlbums = Set<String>()
        for i in indices {
            if names != nil || deleted != nil { changedAlbums.formUnion(next.items[i].albumNames) }
            if let favorite { next.items[i].favorite = favorite }
            if let names {
                next.items[i].setAlbums(names) { _ in order }
                changedAlbums.formUnion(names)
            }
            if let deleted { next.items[i].deletedAt = deleted ? date : nil }
        }
        next.touchAlbums(changedAlbums)
        cleanAlbumCovers(&next)
        // Another open instance may have applied Photo Lock after the review.
        if deleted != nil { _ = try committedIndex() }
        try persist(next, key: key, header: header); manifest = next
    }
    public func albumPreferences() throws -> [String: AlbumPreference] {
        guard let manifest else { throw VaultError.locked }
        return manifest.albumPreferences ?? [:]
    }
    /// One editor save is a single index write, even when it removes and adds
    /// names together. Never overwrite a more recent edit from a stale sheet.
    @discardableResult
    public func replaceTags(id: UUID, expected: [String], tags: [String]) throws -> Bool {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        guard let index = positions[id], next.items[index].visible else { throw VaultError.missing }
        let item = next.items[index]
        guard item.deletedAt == nil, !item.isPreviewHidden, (item.tags ?? []) == expected else {
            throw VaultError.changed
        }
        let clean = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard clean.allSatisfy({ !$0.isEmpty && $0.count <= 64 }) else { throw VaultError.limit }
        let names = LibraryOrganization.names(clean, limit: 64)
        guard names.count <= 32 else { throw VaultError.limit }
        guard names != expected else { return false }
        next.items[index].tags = names
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next
        return true
    }
    @discardableResult
    public func organize(ids: Set<UUID>, albums: [String], tags: [String], mode: OrganizationMode) throws -> Bool {
        try organize(ids: ids, changes: OrganizationChanges(albums: albums, tags: tags, mode: mode),
                     requireUncovered: false)
    }

    /// Check every item before publishing a single manifest. A full snap
    /// can exchange tags or albums without a temporary limit violation.
    @discardableResult
    public func organize(ids: Set<UUID>, changes: OrganizationChanges, requireUncovered: Bool) throws -> Bool {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        let order = changes.addAlbums.isEmpty ? 0 : next.nextAlbumOrder
        let removeAlbums = Set(LibraryOrganization.names(changes.removeAlbums))
        let removeTags = Set(LibraryOrganization.names(changes.removeTags, limit: 64))
        let albums = LibraryOrganization.names(changes.addAlbums)
        let tags = LibraryOrganization.names(changes.addTags, limit: 64)
        guard removeAlbums.isDisjoint(with: albums), removeTags.isDisjoint(with: tags) else { throw VaultError.changed }
        var changed = false
        var changedAlbums = Set<String>()
        for i in try selectedIndices(ids) {
            try Task.checkCancellation()
            let item = next.items[i]
            guard !requireUncovered || TagDraft.editable(item) else { throw VaultError.changed }
            let keptAlbums = item.albumNames.filter { !removeAlbums.contains($0) }
            let keptTags = (item.tags ?? []).filter { !removeTags.contains($0) }
            let names = albums.isEmpty ? keptAlbums : LibraryOrganization.names(keptAlbums + albums)
            let labels = tags.isEmpty ? keptTags : LibraryOrganization.names(keptTags + tags, limit: 64)
            guard names.count <= 24, labels.count <= 32 else { throw VaultError.limit }
            guard names != next.items[i].albumNames || labels != (next.items[i].tags ?? []) else { continue }
            changed = true
            changedAlbums.formUnion(Set(next.items[i].albumNames).symmetricDifference(names))
            next.items[i].setAlbums(names) { _ in order }
            next.items[i].tags = labels
        }
        guard changed else { return false }
        next.touchAlbums(changedAlbums)
        cleanAlbumCovers(&next)
        try Task.checkCancellation()
        try persist(next, key: key, header: header); manifest = next
        return true
    }
    private enum NewAlbumError: LocalizedError {
        case duplicate, invalidName, full
        var errorDescription: String? {
            switch self {
            case .duplicate: return "This album already exists. Choose another name."
            case .invalidName: return "Use an album name of 1 to 100 characters."
            case .full: return "A library can have up to 500 saved album preferences."
            }
        }
    }
    public func setAlbumPreference(_ value: AlbumPreference, name: String, createOnly: Bool = false) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        if createOnly {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...100).contains(trimmed.count) else { throw NewAlbumError.invalidName }
            // Check inside the same write as creation. An album may already
            // exist through membership alone, before it has any preferences.
            guard next.albumPreferences?[trimmed] == nil,
                  !next.items.contains(where: { $0.visible && $0.albumNames.contains(trimmed) }) else {
                throw NewAlbumError.duplicate
            }
            guard (next.albumPreferences?.count ?? 0) < 500 else { throw NewAlbumError.full }
        }
        guard let clean = LibraryOrganization.names([name]).first else { throw VaultError.missing }
        var preferences = next.albumPreferences ?? [:]
        var updated = value
        updated.rank = preferences[clean]?.rank
        preferences[clean] = updated
        next.albumPreferences = preferences
        next.touchAlbums([clean])
        try persist(next, key: key, header: header); manifest = next
    }
    /// Commit the complete order at once. Reject a stale sheet without changing
    /// memberships, covers or pins, including albums awaiting their first item.
    public func setAlbumOrder(_ names: [String]) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        guard names.count <= 500 else { throw NewAlbumError.full }
        var preferences = next.albumPreferences ?? [:]
        var existing = Set(preferences.keys)
        for item in next.items where item.visible && item.deletedAt == nil { existing.formUnion(item.albumNames) }
        guard !names.isEmpty, names.count == existing.count, Set(names) == existing else { throw VaultError.changed }
        for (rank, name) in names.enumerated() {
            preferences[name, default: .init()].rank = rank
        }
        next.albumPreferences = preferences
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next
    }
    public func albumDirectory() throws -> AlbumDirectory {
        guard let manifest else { throw VaultError.locked }
        return manifest.albumDirectory ?? .init()
    }
    public func changeFolder(_ change: AlbumFolderChange) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        var directory = next.albumDirectory ?? .init()
        try directory.apply(change, albums: next.albumNames)
        next.albumDirectory = directory
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next
    }
    private func cleanAlbumCovers(_ next: inout VaultManifest) {
        next.pruneAlbums()
        guard let preferences = next.albumPreferences, preferences.values.contains(where: { !$0.chosenIDs.isEmpty }) else { return }
        let lookup = Self.positions(in: next.items)
        for (name, preference) in preferences where !preference.chosenIDs.isEmpty {
            let cleaned = preference.remappingCovers { id in
                guard let i = lookup[id], next.items[i].visible, next.items[i].albumNames.contains(name) else { return nil }
                return id
            }
            if cleaned != preference { next.albumPreferences?[name] = cleaned }
        }
    }
    // These per-device display preferences belong to neither the manifest nor the
    // backup resource list. Keep the files inside the vault so erase removes them.
    private func orderFile(_ collection: UtilityCollection, header: VaultHeader, writing: Bool) throws -> URL {
        let current = try readHeader()
        guard current.id == header.id, current.salt == header.salt, current.wrappedKey == header.wrappedKey,
              try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw VaultError.changed
        }
        var directory = root.appendingPathComponent("local-orders", isDirectory: true)
        if writing && !fm.fileExists(atPath: directory.path) {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        if writing || fm.fileExists(atPath: directory.path) {
            let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else { throw VaultError.changed }
        }
        #if os(iOS)
        if writing {
            // Exclude the directory before the first atomic write, including temporary files.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
        }
        #endif
        let url = directory.appendingPathComponent(collection == .hidden ? "1.enc" : "2.enc")
        if fm.fileExists(atPath: url.path) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw VaultError.changed }
        }
        return url
    }

    // A quoted UUID and its separator use 39 UTF-8 bytes. Allow for the array and sealed envelope.
    private static let orderLimit = 40 * VaultLimits.itemCount + 32
    func savedOrder(for collection: UtilityCollection) throws -> [UUID] {
        guard let key, let header, let manifest else { throw VaultError.locked }
        try Task.checkCancellation()
        let url = try orderFile(collection, header: header, writing: false)
        guard fm.fileExists(atPath: url.path) else { return [] }
        let bytes = try Self.read(url, limit: Self.orderLimit)
        let context = Self.context(header, "private-order-v1/" + collection.rawValue)
        let ids = try JSONDecoder().decode([UUID].self, from: VaultCrypto.open(bytes, key: key, context: context))
        guard ids.count <= VaultLimits.itemCount, Set(ids).count == ids.count else { throw VaultError.changed }
        try Task.checkCancellation()
        let eligible = Set(manifest.items.lazy.filter(collection.includes).map(\.id))
        return ids.filter(eligible.contains)
    }

    func saveOrder(_ ids: [UUID], for collection: UtilityCollection) throws {
        guard let key, let header, let manifest else { throw VaultError.locked }
        try Task.checkCancellation()
        let eligible = Set(manifest.items.lazy.filter(collection.includes).map(\.id))
        guard ids.count == eligible.count, Set(ids) == eligible else { throw VaultError.changed }
        let context = Self.context(header, "private-order-v1/" + collection.rawValue)
        let bytes = try VaultCrypto.seal(JSONEncoder().encode(ids), key: key, context: context)
        guard bytes.count <= Self.orderLimit else { throw VaultError.limit }
        let url = try orderFile(collection, header: header, writing: true)
        try Task.checkCancellation()
        try Self.write(bytes, to: url)
    }

    public func searchIndex() throws -> PrivateSearchIndex {
        guard let key, let header, let manifest else { throw VaultError.locked }
        let url = root.appendingPathComponent("search.enc")
        guard fm.fileExists(atPath: url.path) else { return .init() }
        let data = try Self.read(url, limit: PrivateSearchIndex.fileBytes)
        var result = try JSONDecoder().decode(PrivateSearchIndex.self, from: VaultCrypto.open(data, key: key, context: Self.context(header, "private-search-v1")))
        try result.validate(); result.prune(items: manifest.items)
        return result
    }
    public func saveSearchIndex(_ value: PrivateSearchIndex) throws {
        guard let key, let header, let manifest else { throw VaultError.locked }
        try Task.checkCancellation()
        var value = value; value.prune(items: manifest.items); try value.validate()
        let url = root.appendingPathComponent("search.enc")
        if !value.enabled {
            if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
            return
        }
        let data = try JSONEncoder().encode(value)
        guard data.count + 28 <= PrivateSearchIndex.fileBytes else { throw VaultError.limit }
        try Self.write(VaultCrypto.seal(data, key: key, context: Self.context(header, "private-search-v1")), to: url)
    }
    public func storageReport() throws -> LibraryStorageReport {
        guard manifest != nil else { throw VaultError.locked }
        var resources: [UUID: Int64] = [:]
        var total: Int64 = 0, search: Int64 = 0
        for url in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            try Task.checkCancellation()
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true else { continue }
            let bytes = Int64(values.fileSize ?? 0); total += bytes
            if url.lastPathComponent == "search.enc" { search = bytes }
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), url.pathExtension == "enc" { resources[id] = bytes }
        }
        return .init(encryptedBytes: total, searchBytes: search, resourceBytes: resources)
    }
    public func remove(id: UUID) throws {
        try removeMany(ids: [id])
    }
    public func removeMany(ids requested: Set<UUID>) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        guard !requested.isEmpty else { return }
        var ids = requested
        for item in next.items where requested.contains(item.id) {
            if let companion = item.companionID {
                guard self.item(for: companion)?.isCompanion == true else { throw VaultError.changed }
                ids.insert(companion)
            }
            if let thumbnail = item.thumbnailID {
                guard self.item(for: thumbnail)?.isThumbnail == true else { throw VaultError.changed }
                ids.insert(thumbnail)
            }
        }
        try checkDeletion(ids, in: next.items)
        // Only primary items can be selected. Fail the entire operation if a
        // stale selection includes an unknown ID or a surviving owner would
        // lose its thumbnail or paired video.
        _ = try selectedIndices(requested)
        next.items.removeAll { ids.contains($0.id) }
        guard next.items.allSatisfy({ item in
            item.companionID.map(ids.contains) != true && item.thumbnailID.map(ids.contains) != true
        }) else { throw VaultError.changed }
        next.cloudPreferences?.remove(ids)
        cleanAlbumCovers(&next)
        // Prepare the exact index once. An authenticated unlock can then
        // finish deleting only these files if iOS stops the app after commit.
        let index = try encryptedIndex(next, key: key, header: header)
        try BackupImportStage.remove(ids: ids, from: root, header: header, key: key, after: index) {
            _ = try committedIndex()
            try Task.checkCancellation()
            try Self.write(index, to: root.appendingPathComponent("index.enc"))
            manifest = next
        }
    }

    public func cloudPreferences() throws -> CloudPreferences {
        guard let manifest else { throw VaultError.locked }
        return manifest.cloudPreferences ?? .init()
    }
    public func setCloudPolicy(_ policy: CloudBackupPolicy, provider: CloudProvider) throws {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        var preferences = next.cloudPreferences ?? .init()
        preferences[provider] = policy
        try preferences.validate(items: next.items)
        next.cloudPreferences = preferences
        try persist(next, key: key, header: header); manifest = next
    }

    /// Update both provider exclusions in one encrypted manifest commit. The
    /// user's manual selections, account modes and Photo Lock are independent.
    @discardableResult
    public func setCloudLock(ids: Set<UUID>, enabled: Bool) throws -> CloudPreferences {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        let active = Set(next.items.lazy.filter { $0.visible && $0.deletedAt == nil }.map(\.id))
        guard !ids.isEmpty, ids.isSubset(of: active) else { throw VaultError.missing }
        var preferences = next.cloudPreferences ?? .init()
        for provider in CloudProvider.backupProviders {
            if enabled {
                preferences[provider].blocked.formUnion(ids)
            } else {
                // Clearing a mixed selection could undo a service-specific exclusion.
                guard ids.isSubset(of: preferences[provider].blocked) else { throw VaultError.changed }
                preferences[provider].blocked.subtract(ids)
            }
        }
        try preferences.validate(items: next.items)
        next.cloudPreferences = preferences
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next
        return preferences
    }

    public func cloudPlan(provider: CloudProvider) throws -> CloudPlan {
        try prepareCloudPlan(cloudProjection(provider: provider))
    }

    public func automaticCloudPlan(provider: CloudProvider, receipt: CloudReceipt?) throws -> CloudPlan? {
        let projection = try cloudProjection(provider: provider)
        if receipt?.covers(revision: projection.revision, libraryID: projection.header.id) == true {
            return nil
        }
        return try prepareCloudPlan(projection)
    }

    private struct CloudProjection {
        let header: VaultHeader
        let headerBytes: Data
        let index: Data
        let items: [VaultItem]
        let selected: Set<UUID>
        let revision: Data
    }

    private func cloudProjection(provider: CloudProvider) throws -> CloudProjection {
        guard let header, let key, let manifest else { throw VaultError.locked }
        guard !manifest.items.contains(where: { $0.pendingImport == true }) else { throw VaultError.changed }
        let committedIndex = try Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes)
        let committed = try Self.decodeManifest(committedIndex, header: header, key: key)
        let policy = (committed.cloudPreferences ?? .init())[provider]
        let selected = policy.itemIDs(in: committed.items)
        let roots = committed.items.filter { selected.contains($0.id) }
        let deniedResources = Set(committed.items.filter { $0.visible && !selected.contains($0.id) }
            .flatMap { [$0.id, $0.companionID, $0.thumbnailID].compactMap { $0 } })
        let resourceIDs = Set(roots.flatMap { [$0.id, $0.companionID, $0.thumbnailID].compactMap { $0 } })
        // Fail closed on malformed/shared relationships that could leak an excluded resource.
        guard resourceIDs.isDisjoint(with: deniedResources) else { throw VaultError.invalidBackup }
        var subset = VaultManifest()
        subset.version = committed.version
        subset.items = committed.items.filter { resourceIDs.contains($0.id) }
        let names = Set(roots.flatMap(\.albumNames))
        subset.albumDirectory = committed.albumDirectory?.subset(names)
        subset.albumPreferences = (committed.albumPreferences ?? [:]).filter { names.contains($0.key) }
            .mapValues { $0.remappingCovers { selected.contains($0) ? $0 : nil } }
        guard subset.items.count == resourceIDs.count,
              subset.items.allSatisfy({ item in
                  item.pendingImport != true && (selected.contains(item.id) || !item.visible)
                    && (item.companionID == nil || resourceIDs.contains(item.companionID!))
                    && (item.thumbnailID == nil || resourceIDs.contains(item.thumbnailID!))
              }) else { throw VaultError.invalidBackup }
        // Never copy the full index: even names and other providers' choices stay local.
        // Cloud recovery starts with manual/empty preferences; Files backups retain them.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let headerBytes = try encoder.encode(header)
        let index = try encoder.encode(subset)
        // Resource contents are immutable for each ID. Hash the committed selection
        // and its metadata before opening any media files or generating a catalog.
        var fingerprint = HMAC<SHA256>(key: key)
        fingerprint.update(data: Data("cloud-projection-v1:\(provider.rawValue)\n".utf8))
        fingerprint.update(data: headerBytes)
        fingerprint.update(data: Data([0x0A]))
        fingerprint.update(data: index)
        return CloudProjection(header: header, headerBytes: headerBytes, index: index, items: subset.items,
            selected: selected, revision: Data(fingerprint.finalize()))
    }

    private func prepareCloudPlan(_ projection: CloudProjection) throws -> CloudPlan {
        guard let key else { throw VaultError.locked }
        let header = projection.header
        let filteredIndex = try VaultCrypto.seal(projection.index, key: key, context: Self.context(header, "manifest"))
        var records: [CloudRecord] = []
        var sources: [UUID: URL] = [:]
        for item in projection.items {
            try Task.checkCancellation()
            if item.storageVersion == 2 {
                try VaultStream.decrypt(assetURL(item.id), to: nil, size: item.byteCount, key: key, context: Self.context(header, item.id.uuidString))
            } else { _ = try contents(of: item.id) }
            let url = assetURL(item.id)
            let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            records.append(CloudRecord(id: item.id, bytes: length, sha256: try CloudBackup.hash(url)))
            sources[item.id] = url
        }
        let created = Date()
        let prepared = try Calc84BackupArchive.prepare(header: projection.headerBytes, index: filteredIndex,
            records: records.map { .init(id: $0.id, bytes: $0.bytes, sha256: $0.sha256) }, key: key,
            createdAtUnixSeconds: Int64(created.timeIntervalSince1970))
        var snapshot = CloudSnapshot(id: UUID(), vaultID: header.id, created: created,
            header: projection.headerBytes, index: filteredIndex, records: records)
        snapshot.version = 2; snapshot.archiveEnvelope = prepared.envelope
        return CloudPlan(snapshot: snapshot, sources: sources, itemIDs: projection.selected, revision: projection.revision)
    }

    /// Authenticate the small catalog before trusting its download inventory.
    public static func validateCloudRecovery(_ snapshot: CloudSnapshot, password: String) throws -> Int {
        try authenticatedCloudInventory(snapshot, password: password).items.filter(\.visible).count
    }

    static func authenticatedCloudInventory(_ snapshot: CloudSnapshot, password: String) throws
        -> (header: VaultHeader, credential: VaultCredential, items: [VaultItem]) {
        try snapshot.validate()
        let header = try JSONDecoder().decode(VaultHeader.self, from: snapshot.header)
        let key = try recoveryKey(password, header: header)
        if let envelope = snapshot.archiveEnvelope {
            let authenticated = try Calc84BackupArchive.authenticateEnvelope(envelope) { _ in key }
            guard authenticated.header == snapshot.header, authenticated.index == snapshot.index,
                  authenticated.records == snapshot.records.map({ .init(id: $0.id, bytes: $0.bytes, sha256: $0.sha256) })
            else { throw VaultError.invalidBackup }
        }
        let manifest = try decodeManifest(snapshot.index, header: header, key: key)
        let records = Dictionary(uniqueKeysWithValues: snapshot.records.map { ($0.id, $0) })
        guard records.count == manifest.items.count, manifest.items.allSatisfy({ item in
            records[item.id]?.bytes == (item.storageVersion == 2 ? VaultStream.encryptedSize(item.byteCount) : item.byteCount + 28)
        }) else { throw VaultError.invalidBackup }
        return (header, VaultCredential(id: header.id, key: key.withUnsafeBytes { Data($0) }), manifest.items)
    }


    /// Only the key envelope changes. The library ID, media key, encrypted
    /// resources, index and local device credential remain identical.
    func prepareReplacement(recovery: String, archive: URL) throws -> RecoveryReplacement {
        guard let header, let key, let manifest else { throw VaultError.locked }
        guard header.version == 2 else { throw ReplacementError.legacy }
        guard VaultCode.validRecovery(recovery) else { throw VaultError.invalidRecovery }
        let original = try Self.read(root.appendingPathComponent("header.json"), limit: 4096)
        let disk = try readHeader()
        guard disk.id == header.id, disk.salt == header.salt, disk.wrappedKey == header.wrappedKey,
              !manifest.items.contains(where: { $0.pendingImport == true }) else { throw VaultError.changed }
        let index = try Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes)
        let committed = try Self.decodeManifest(index, header: header, key: key)
        guard committed.items == manifest.items, committed.version == manifest.version,
              committed.albumDirectory == manifest.albumDirectory,
              committed.albumPreferences == manifest.albumPreferences,
              committed.cloudPreferences == manifest.cloudPreferences else { throw VaultError.changed }
        var candidate = VaultHeader(version: 2, id: header.id, salt: VaultCrypto.random(32), rounds: VaultCrypto.rounds)
        let wrapper = try VaultCrypto.derive(password: VaultCode.normalizeRecovery(recovery),
            salt: candidate.salt, rounds: candidate.rounds)
        candidate.wrappedKey = try VaultCrypto.seal(key.withUnsafeBytes { Data($0) }, key: wrapper,
                                                     context: Self.context(candidate, "key"))
        try candidate.validate()
        let replacement = try JSONEncoder().encode(candidate)
        try Task.checkCancellation()
        let resources = Dictionary(uniqueKeysWithValues: items.map { ($0.id, assetURL($0.id)) })
        try VaultBackupExport(header: candidate, key: key, index: index, items: items,
                              resources: resources).write(to: archive)
        // Restore into a separate temporary library, authenticating every byte.
        let test = VaultRepository(root: archive.deletingLastPathComponent()
            .appendingPathComponent("check-" + UUID().uuidString, isDirectory: true))
        defer { test.lock(); try? fm.removeItem(at: test.root) }
        try test.restore(from: archive, password: recovery)
        guard !test.restorationRecoveredMetadata, test.items == items,
              test.header?.wrappedKey == candidate.wrappedKey,
              test.manifest?.albumDirectory == manifest.albumDirectory,
              test.manifest?.albumPreferences == manifest.albumPreferences,
              test.manifest?.cloudPreferences == manifest.cloudPreferences else { throw VaultError.invalidBackup }
        let indexDigest = Data(SHA256.hash(data: index))
        let receipt = try FilesBackupReceipt(header: candidate, key: key,
            revision: VaultBackupExport.revision(header: candidate, indexDigest: indexDigest), items: items)
        return RecoveryReplacement(libraryID: header.id, digest: try BackupCopy.digest(archive),
            filesReceipt: receipt,
            original: original, indexDigest: indexDigest, replacement: replacement)
    }

    func finishReplacement(_ proposal: RecoveryReplacement, saved: URL) throws {
        guard let header, key != nil, header.id == proposal.libraryID else { throw VaultError.locked }
        try BackupCopy.verify(saved, expected: proposal.digest)
        let target = root.appendingPathComponent("header.json")
        let index = try Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes)
        guard try Self.read(target, limit: 4096) == proposal.original,
              Data(SHA256.hash(data: index)) == proposal.indexDigest else { throw VaultError.changed }
        let updated = try JSONDecoder().decode(VaultHeader.self, from: proposal.replacement)
        try updated.validate()
        guard updated.id == header.id else { throw VaultError.changed }
        try Task.checkCancellation()
        // The only publication point. An interruption before this atomic write
        // leaves the original envelope valid. No fallible work follows it.
        try Self.write(proposal.replacement, to: target)
        self.header = updated
    }

    /// Compare the authenticated index on disk to the unlocked library. A
    /// stale reader must never authenticate a different snapshot for review.
    private func committedIndex() throws -> Data {
        guard let header, let key, let manifest else { throw VaultError.locked }
        let persisted = try readHeader()
        guard persisted.version == header.version, persisted.id == header.id, persisted.salt == header.salt,
              persisted.wrappedKey == header.wrappedKey else { throw VaultError.changed }
        let index = try Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes)
        let committed = try Self.decodeManifest(index, header: header, key: key)
        guard committed.version == manifest.version, committed.items == manifest.items,
              committed.cloudPreferences == manifest.cloudPreferences,
              committed.albumDirectory == manifest.albumDirectory,
              committed.albumPreferences == manifest.albumPreferences else { throw VaultError.changed }
        return index
    }

    public func exportBackup(to url: URL, progress: @Sendable (BackupProgress) -> Void = { _ in }) throws {
        _ = try exportWithReceipt(to: url, progress: progress)
    }

    func backupRevision() throws -> Data {
        guard let header, key != nil, manifest != nil else { throw VaultError.locked }
        return try VaultBackupExport.revision(header: header, indexDigest: reviewRevision())
    }

    func filesBackupMembers(_ data: Data, revision: Data) throws -> Set<UUID> {
        guard let header, let key, manifest != nil else { throw VaultError.locked }
        return try FilesBackupReceipt.members(data, revision: revision, header: header, key: key)
    }

    /// Capture the expected bytes during assembly. A later change to the
    /// temporary archive must not become the reference for the folder copy.
    func exportForFolder(to url: URL, progress: @Sendable (BackupProgress) -> Void) throws
        -> (receipt: FilesBackupReceipt, digest: Data) {
        var hash = SHA256()
        let receipt = try exportWithReceipt(to: url, written: { hash.update(data: $0) }, progress: progress)
        return (receipt, Data(hash.finalize()))
    }

    func exportWithReceipt(to url: URL, written: (Data) -> Void = { _ in },
                           progress: @Sendable (BackupProgress) -> Void) throws -> FilesBackupReceipt {
        guard let header, let key, manifest != nil else { throw VaultError.locked }
        let index = try committedIndex()
        var resources: [UUID: URL] = [:]
        progress(.init(stage: .checkingItems, completed: 0, total: Int64(items.count)))
        for (offset, item) in items.enumerated() {
            try Task.checkCancellation()
            try Self.authenticateResource(item, at: assetURL(item.id), key: key, header: header)
            resources[item.id] = assetURL(item.id)
            progress(.init(stage: .checkingItems, completed: Int64(offset + 1), total: Int64(items.count)))
        }
        let prepared = try Calc84BackupArchive.prepare(header: JSONEncoder().encode(header),
            index: index, resources: resources, orderedIDs: items.map(\.id), key: key, progress: progress)
        let receipt = try FilesBackupReceipt(header: header, key: key,
            revision: VaultBackupExport.revision(header: header, indexDigest: Data(SHA256.hash(data: index))),
            items: items)
        try Calc84BackupArchive.assemble(prepared, sources: resources, to: url, progress: progress,
                                         written: written, consumed: { _ in })
        return receipt
    }

    /// Capture authenticated metadata and read-only export authority without
    /// keeping this repository unlocked while the background worker runs.
    public func backupExport(password: String? = nil) throws -> VaultBackupExport {
        guard let header, let key, let manifest else { throw VaultError.locked }
        try Task.checkCancellation()
        if let password, !VaultCode.validBackupPassword(password) { throw VaultError.invalidPassword }
        let index = try committedIndex()
        let resources = Dictionary(uniqueKeysWithValues: manifest.items.map { ($0.id, assetURL($0.id)) })
        let wrapper = try password.map { password in
            let salt = VaultCrypto.random(32)
            return (salt: salt, key: try VaultCrypto.derive(password: password, salt: salt, rounds: VaultCrypto.rounds))
        }
        try Task.checkCancellation()
        return VaultBackupExport(header: header, key: key, index: index, items: manifest.items,
                                 resources: resources, passwordWrapper: wrapper)
    }

    // Kept for interoperability fixtures; all app exports use the new container.
    func exportLegacyBackup(to url: URL) throws {
        guard let header, let key, manifest != nil else { throw VaultError.locked }
        let handle = try VaultStream.newFile(url)
        var completed = false
        defer { try? handle.close(); if !completed { try? fm.removeItem(at: url) } }
        try handle.write(contentsOf: Data("C84B0002".utf8))
        try VaultStream.block(JSONEncoder().encode(header), to: handle)
        try VaultStream.block(Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes), to: handle)
        try VaultStream.number(UInt64(items.count), to: handle)
        for item in items {
            if item.storageVersion == 2 {
                try VaultStream.decrypt(assetURL(item.id), to: nil, size: item.byteCount, key: key, context: Self.context(header, item.id.uuidString))
            } else { _ = try contents(of: item.id) }
            let input = try FileHandle(forReadingFrom: assetURL(item.id))
            defer { try? input.close() }
            let length = try input.seekToEnd(); try input.seek(toOffset: 0)
            try handle.write(contentsOf: Data(item.id.uuidString.utf8))
            try VaultStream.number(length, to: handle)
            try VaultStream.copy(input, to: handle, count: Int(length))
        }
        try handle.synchronize(); completed = true
    }

    /// All authentication completes in staging, then one rename commits. Existing libraries are never replaced.
    public func restore(from backup: URL, password: String) throws {
        try restore(from: .single(backup), password: password)
    }

    public func restore(from source: BackupArchiveSource, password: String) throws {
        restoredBackupCreatedAt = nil
        guard !exists else { throw VaultError.exists }
        restorationRecoveredMetadata = false
        guard case .single(let backup) = source, try !Calc84BackupArchive.hasSignature(backup) else {
            _ = try restoreIndexedBackup(from: source, password: password, allowDamagedResources: false)
            return
        }
        let size = try backup.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= VaultLimits.backupBytes else { throw VaultError.limit }
        let input = try FileHandle(forReadingFrom: backup)
        defer { try? input.close() }
        let magic = try VaultStream.exact(8, from: input)
        guard [Data("C84B0001".utf8), Data("C84B0002".utf8)].contains(magic) else { throw VaultError.invalidBackup }
        let headerData = try VaultStream.block(from: input, limit: 4096)
        let candidate = try JSONDecoder().decode(VaultHeader.self, from: headerData); try candidate.validate()
        let candidateKey = try Self.recoveryKey(password, header: candidate)
        let indexData = try VaultStream.block(from: input, limit: VaultLimits.manifestBytes)
        let index = try Self.decodeManifest(indexData, header: candidate, key: candidateKey)
        let count = try VaultStream.number(from: input)
        guard count == UInt64(index.items.count) else { throw VaultError.invalidBackup }
        let lookup = Dictionary(uniqueKeysWithValues: index.items.map { ($0.id, $0) })
        var seen = Set<UUID>()
        let stage = try stagingDirectory()
        defer { try? fm.removeItem(at: stage) }
        try Self.write(headerData, to: stage.appendingPathComponent("header.json"))
        try Self.write(indexData, to: stage.appendingPathComponent("index.enc"))
        for _ in 0..<count {
            let idData = try VaultStream.exact(36, from: input)
            guard let text = String(data: idData, encoding: .utf8), let id = UUID(uuidString: text),
                  let item = lookup[id], seen.insert(id).inserted else { throw VaultError.invalidBackup }
            let length = try VaultStream.number(from: input)
            let expected = item.storageVersion == 2 ? VaultStream.encryptedSize(item.byteCount) : item.byteCount + 28
            guard length == UInt64(expected) else { throw VaultError.invalidBackup }
            let destination = stage.appendingPathComponent(id.uuidString + ".enc")
            let output = try VaultStream.newFile(destination)
            do { try VaultStream.copy(input, to: output, count: Int(length)); try output.close() }
            catch { try? output.close(); throw error }
            if item.storageVersion == 2 {
                try VaultStream.decrypt(destination, to: nil, size: item.byteCount, key: candidateKey, context: Self.context(candidate, id.uuidString))
            } else {
                let plain = try VaultCrypto.open(Self.read(destination, limit: VaultLimits.memoryBytes + 28), key: candidateKey, context: Self.context(candidate, id.uuidString))
                guard plain.count == item.byteCount else { throw VaultError.invalidBackup }
            }
        }
        guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw VaultError.invalidBackup }
        try fm.moveItem(at: stage, to: root)
        key = candidateKey; header = candidate; manifest = index
    }

    /// Explicit salvage is separate from ordinary restoration; callers must show
    /// the omissions and obtain confirmation before merging this temporary vault.
    public func restoreRecoverable(from backup: URL, password: String) throws -> BackupRecoveryReport {
        restoredBackupCreatedAt = nil
        guard !exists else { throw VaultError.exists }
        restorationRecoveredMetadata = false
        return try restoreIndexedBackup(from: .single(backup), password: password, allowDamagedResources: true)
    }

    private func restoreIndexedBackup(from backup: BackupArchiveSource, password: String,
                                      allowDamagedResources: Bool) throws -> BackupRecoveryReport {
        let opened = try Calc84BackupArchive.read(backup, allowIncompletePayload: allowDamagedResources) { bytes in
            let candidate = try JSONDecoder().decode(VaultHeader.self, from: bytes)
            try candidate.validate()
            return try Self.recoveryKey(password, header: candidate)
        }
        if case .parts(let set) = backup {
            // Validate a set as a single unit before any staging. A wrong
            // password fails above without reading gigabytes of media.
            try set.verify()
            guard !opened.metadataRecovered else { throw VaultError.invalidBackup }
        }
        let candidate = try JSONDecoder().decode(VaultHeader.self, from: opened.header)
        var index = try Self.decodeManifest(opened.index, header: candidate, key: opened.key)
        let originalItems = index.items
        let lookup = Dictionary(uniqueKeysWithValues: index.items.map { ($0.id, $0) })
        guard opened.records.count == lookup.count, opened.records.allSatisfy({ record in
            guard let item = lookup[record.id] else { return false }
            return record.bytes == (item.storageVersion == 2 ? VaultStream.encryptedSize(item.byteCount) : item.byteCount + 28)
        }) else { throw VaultError.invalidBackup }
        let stage = try stagingDirectory()
        defer { try? fm.removeItem(at: stage) }
        var intact = Set<UUID>()
        for record in opened.records {
            try Task.checkCancellation()
            let destination = stage.appendingPathComponent(record.id.uuidString + ".enc")
            do {
                try Calc84BackupArchive.copyResource(from: backup, opened: opened, record: record, to: destination)
                try Self.authenticateResource(lookup[record.id]!, at: destination, key: opened.key, header: candidate)
                intact.insert(record.id)
            } catch let error as VaultError where allowDamagedResources &&
                (error == .invalidBackup || error == .wrongPasswordOrDamaged) {
                // Only authenticated-data damage is recoverable. Cancellation,
                // destination permissions and out-of-space errors still abort.
                if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
            }
        }
        let damaged = originalItems.count - intact.count
        if allowDamagedResources && damaged > 0 {
            var retained = Set<UUID>()
            var replacements: [UUID: VaultItem] = [:]
            for var item in originalItems where item.visible && intact.contains(item.id) {
                // A Live Photo remains a pair; a missing preview can be rebuilt.
                guard item.companionID.map({ intact.contains($0) }) ?? true else { continue }
                retained.insert(item.id)
                if let companion = item.companionID { retained.insert(companion) }
                if let thumbnail = item.thumbnailID {
                    if intact.contains(thumbnail) { retained.insert(thumbnail) }
                    else { item.thumbnailID = nil }
                }
                replacements[item.id] = item
            }
            index.items = originalItems.filter { retained.contains($0.id) }.map { replacements[$0.id] ?? $0 }
            let removed = Set(originalItems.map(\.id)).subtracting(retained)
            index.cloudPreferences?.remove(removed)
            index.albumPreferences = index.albumPreferences?.mapValues { preference in
                preference.remappingCovers { retained.contains($0) ? $0 : nil }
            }
            index.pruneAlbums()
            for id in intact.subtracting(retained) { try fm.removeItem(at: stage.appendingPathComponent(id.uuidString + ".enc")) }
            guard !index.items.isEmpty else { throw VaultError.invalidBackup }
        }
        try LibraryOrganization.validate(index)
        try index.cloudPreferences?.validate(items: index.items)
        let encodedIndex = damaged == 0 ? opened.index : try VaultCrypto.seal(JSONEncoder().encode(index),
            key: opened.key, context: Self.context(candidate, "manifest"))
        try Self.write(opened.header, to: stage.appendingPathComponent("header.json"))
        try Self.write(encodedIndex, to: stage.appendingPathComponent("index.enc"))
        try Task.checkCancellation()
        try fm.moveItem(at: stage, to: root)
        key = opened.key; header = candidate; manifest = index
        restorationRecoveredMetadata = opened.metadataRecovered
        restoredBackupCreatedAt = opened.backupCreatedAt
        let originalActive = originalItems.filter { $0.visible && $0.deletedAt == nil }.count
        let restoredActive = index.items.filter { $0.visible && $0.deletedAt == nil }.count
        return BackupRecoveryReport(items: index.items, skippedItemCount: originalActive - restoredActive,
            damagedResourceCount: damaged, metadataRecovered: opened.metadataRecovered,
            backupCreatedAt: opened.backupCreatedAt)
    }

    static func authenticateResource(_ item: VaultItem, at url: URL, key: SymmetricKey, header: VaultHeader,
                                     sizeError: VaultError = .invalidBackup) throws {
        if item.storageVersion == 2 {
            try VaultStream.decrypt(url, to: nil, size: item.byteCount, key: key,
                                    context: Self.context(header, item.id.uuidString))
        } else {
            let plain = try VaultCrypto.open(Self.read(url, limit: VaultLimits.memoryBytes + 28), key: key,
                                             context: Self.context(header, item.id.uuidString))
            guard plain.count == item.byteCount else { throw sizeError }
        }
    }
    /// New-install setup always creates independent keys. Source restore remains
    /// unchanged for archive verification, preview and legacy interoperability.
    /// Nothing is published at root until every source has authenticated and copied.
    public func initializeFromBackups(_ sources: [SetupBackupSource], recovery: String,
                                      progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws {
        try initializeFromSources(sources.map(SetupInput.file), recovery: recovery, progress: progress)
    }

    /// Open each selected backup once. After this succeeds the Files copy can
    /// be released. Reuse only this exact encrypted catalog during setup.
    func stageForSetup(from source: BackupArchiveSource, password: String) throws -> StagedSetupBackup {
        let bytes = try source.size()
        try restore(from: source, password: password)
        defer { lock() }
        return try StagedSetupBackup(root: root, credential: credential(),
                                     indexDigest: reviewRevision(validatingIndex: true),
                                     headerDigest: storedHeaderDigest(), byteCount: bytes,
                                     backupCreatedAt: restoredBackupCreatedAt)
    }

    private func storedHeaderDigest() throws -> Data {
        Data(SHA256.hash(data: try Self.read(root.appendingPathComponent("header.json"), limit: 4096)))
    }

    private func checkSetupStage(_ stage: StagedSetupBackup) throws {
        guard try storedHeaderDigest() == stage.headerDigest,
              try reviewRevision() == stage.indexDigest else { throw VaultError.changed }
    }

    func initializeFromSources(_ sources: [SetupInput], recovery: String,
                               progress: @Sendable (Int, Int) -> Void = { _, _ in }) throws {
        guard !exists else { throw VaultError.exists }
        guard !sources.isEmpty, sources.count <= 32 else { throw VaultError.invalidBackup }
        guard VaultCode.validRecovery(recovery), sources.allSatisfy({ entry in
            if case .file(let file) = entry {
                return VaultCode.normalizeRecovery(file.recovery) != VaultCode.normalizeRecovery(recovery)
            }
            return true
        }) else { throw VaultError.invalidRecovery }
        try Task.checkCancellation()
        BackupImportStage.cleanSetup(at: root)
        let setup = try BackupImportStage(root: root)
        let transaction = setup.directory
        defer { setup.finish(committed: true) }
        let destination = VaultRepository(root: transaction.appendingPathComponent("destination"))
        defer { destination.lock() }
        try destination.create(password: recovery)
        var emptyAlbums: [String: AlbumPreference] = [:]
        var folders = AlbumDirectory()
        var copies = SetupCopyIndex()
        for (index, input) in sources.enumerated() {
            try Task.checkCancellation()
            let source: VaultRepository
            switch input {
            case .file(let file):
                source = VaultRepository(root: transaction.appendingPathComponent("source-\(index)"))
                try source.restore(from: file.archive, password: file.recovery)
            case .staged(let stage):
                guard stage.root.standardizedFileURL != root.standardizedFileURL else { throw VaultError.invalidBackup }
                source = VaultRepository(root: stage.root)
                try source.checkSetupStage(stage)
                try source.unlock(credential: stage.credential)
                // Preserve the original rule that setup must issue a new key.
                // This uses the existing vault unlock path even for old headers.
                let header = try source.readHeader()
                if let old = try? Self.recoveryKey(recovery, header: header),
                   old.withUnsafeBytes({ Data($0) }) == stage.credential.key { throw VaultError.invalidRecovery }
            }
            defer {
                source.lock()
                // The setup session owns a staged library and may retry after
                // low space or a later failure. Never remove a caller's file.
                if case .file = input { try? fm.removeItem(at: source.root) }
            }
            let eligible = source.items.filter { $0.pendingImport != true }
            let roots = eligible.filter(\.visible)
            let covered = try Set(roots.flatMap { try source.importResources(for: $0).map(\.id) })
            guard covered == Set(eligible.map(\.id)) else { throw VaultError.invalidBackup }
            if !roots.isEmpty {
                let assignments = try copies.assign(roots) { try source.importSignature($0) }
                let part = ImportPart(repository: source, selection: Set(roots.map(\.id)))
                _ = try destination.importParts([part], restoring: assignments)
            }
            // Only full setup can restore independent empty albums. Determine
            // emptiness from the authenticated source, never an item selection.
            let occupied = Set(source.items.flatMap(\.albumNames))
            for (name, preference) in try source.albumPreferences()
                where preference.chosenIDs.isEmpty && !occupied.contains(name) && emptyAlbums[name] == nil {
                emptyAlbums[name] = preference
            }
            try folders.merge(source.albumDirectory())
            if case .staged(let stage) = input { try source.checkSetupStage(stage) }
            progress(index + 1, sources.count)
        }
        try Task.checkCancellation()
        try destination.restoreEmptyAlbums(emptyAlbums, folders: folders)
        try Task.checkCancellation()
        // Rename on the same volume publishes the complete new library at once.
        // A competing/existing destination makes this fail without overwriting it.
        try fm.moveItem(at: destination.root, to: root)
        header = destination.header; key = destination.key; manifest = destination.manifest
    }

    private func restoreEmptyAlbums(_ emptyAlbums: [String: AlbumPreference], folders: AlbumDirectory) throws {
        guard !emptyAlbums.isEmpty || !folders.folders.isEmpty else { return }
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        // A populated album or an already remapped cover from any source wins.
        let occupied = Set(next.items.flatMap(\.albumNames))
        var preferences = next.albumPreferences ?? [:]
        for (name, preference) in emptyAlbums where !occupied.contains(name) && preferences[name] == nil {
            preferences[name] = preference
        }
        guard preferences.count <= 500 else { throw NewAlbumError.full }
        next.albumPreferences = preferences
        var directory = next.albumDirectory ?? .init()
        try directory.merge(folders.subset(next.albumNames, includeEmpty: true))
        next.albumDirectory = directory
        try persist(next, key: key, header: header)
        manifest = next
    }


    private func reviewRevision(validatingIndex: Bool = false) throws -> Data {
        let bytes = try validatingIndex ? committedIndex()
            : Self.read(root.appendingPathComponent("index.enc"), limit: VaultLimits.manifestBytes)
        return Data(SHA256.hash(data: bytes))
    }

    /// Every exact copy contributes restrictions, even if only one is shown
    /// or imported. A backup can never grant permission to upload an item.
    private struct ImportRestrictions {
        var concealed = false
        var locked = false
        var blocked = Set<CloudProvider>()

        mutating func include(_ item: VaultItem, blocked providers: Set<CloudProvider>) {
            concealed = concealed || item.isPreviewHidden
            locked = locked || item.isDeletionProtected
            blocked.formUnion(providers)
        }

        func apply(to item: inout VaultItem) {
            if concealed { item.previewHidden = true }
            if locked { item.deletionProtected = true }
        }

        func recordExclusions(for id: UUID, in exclusions: inout [CloudProvider: Set<UUID>]) {
            for provider in blocked { exclusions[provider, default: []].insert(id) }
        }
    }

    func review(_ sources: [ReviewSource]) throws -> ImportReview {
        guard let header, let manifest, key != nil else { throw VaultError.locked }
        guard !sources.isEmpty, sources.count <= 32, Set(sources.map(\.id)).count == sources.count else {
            throw VaultError.invalidBackup
        }
        let revision = try reviewRevision(validatingIndex: true)
        var matches: [String: [ReviewCopy]] = [:]
        var sourceRevisions: [UUID: Data] = [:]
        var sourceDirectories: [UUID: AlbumDirectory] = [:]
        var incomingSizes = Set<Int>()
        for input in sources {
            try Task.checkCancellation()
            let source = VaultRepository(root: input.root)
            defer { source.lock() }
            try source.unlock(credential: input.credential)
            sourceRevisions[input.id] = try source.reviewRevision()
            sourceDirectories[input.id] = try source.albumDirectory()
            let policy = try source.cloudPreferences()
            for item in source.items where item.visible && item.deletedAt == nil {
                try Task.checkCancellation()
                let resources = try source.importResources(for: item)
                let signature = try source.importSignature(resources)
                let bytes = resources.reduce(Int64(0)) { $0 + Int64(VaultStream.encryptedSize($1.byteCount)) }
                incomingSizes.insert(item.byteCount)
                matches[signature, default: []].append(ReviewCopy(
                    id: ReviewItemID(source: input.id, item: item.id), item: item,
                    blocked: Set(CloudProvider.allCases.filter { policy[$0].blocked.contains(item.id) }),
                    encryptedBytes: bytes))
            }
        }
        // Prefer an active local copy over a deleted one. A match in Recently
        // Deleted stays there until the user explicitly restores it.
        let local = try cloudPreferences()
        for item in items where item.visible && incomingSizes.contains(item.byteCount) {
            try Task.checkCancellation()
            let signature = try importSignature(item)
            guard var copies = matches[signature] else { continue }
            var representative = item
            var restrictions = ImportRestrictions()
            restrictions.include(item, blocked: Set(CloudProvider.allCases.filter { local[$0].blocked.contains(item.id) }))
            if let current = copies.first, current.local {
                if current.item.deletedAt == nil || item.deletedAt != nil { representative = current.item }
                restrictions.include(current.item, blocked: current.blocked)
                copies.removeFirst()
            }
            restrictions.apply(to: &representative)
            copies.insert(ReviewCopy(id: ReviewItemID(source: nil, item: representative.id),
                item: representative, blocked: restrictions.blocked, encryptedBytes: 0), at: 0)
            matches[signature] = copies
        }
        let sorted = matches.map { ReviewMatch(id: $0.key, copies: $0.value) }
            .sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
        var plan = ImportReview(matches: sorted, sources: sources, sourceRevisions: sourceRevisions,
                                sourceDirectories: sourceDirectories, localDirectory: manifest.albumDirectory ?? .init(),
                                localAlbums: manifest.albumNames, destination: header.id, revision: revision)
        if sorted.first?.hasLocal == true {
            plan.missingDetails = try BackupMissingDetails.changes(in: plan, manifest: manifest, positions: positions)
        }
        return plan
    }

    private struct ImportPart {
        let repository: VaultRepository
        let selection: Set<UUID>
        var reviewID: UUID?
        var explicitCopies = false
        var mergeOnly = false
    }

    func applyReview(_ review: ImportReview, selected: Set<ReviewItemID>, skipDuplicates: Bool) throws -> BackupImportResult {
        let (total, skipped) = try review.importSelection(selected, skipDuplicates: skipDuplicates)
        return try applyReviewedParts(review, selected: selected, skipped: skipped, total: total,
                                      explicitCopies: !skipDuplicates, detailsOnly: false)
    }

    /// An explicit confirmation can restore missing details when every active
    /// original already exists. Ordinary imports still require a selection.
    func applyMissingDetails(_ review: ImportReview) throws -> BackupImportResult {
        try Task.checkCancellation()
        guard let manifest, let details = review.missingDetails,
              try BackupMissingDetails.changes(in: review, manifest: manifest, positions: positions) == details
        else { throw VaultError.changed }
        let incoming = review.incoming
        return try applyReviewedParts(review, selected: [], skipped: incoming, total: incoming.count,
                                      explicitCopies: false, detailsOnly: true)
    }

    private func applyReviewedParts(_ review: ImportReview, selected: Set<ReviewItemID>, skipped: Set<ReviewItemID>,
                                    total: Int, explicitCopies: Bool, detailsOnly: Bool) throws -> BackupImportResult {
        guard let header, key != nil, header.id == review.destination,
              try reviewRevision() == review.revision else { throw VaultError.changed }
        var additions = [ImportPart](), merges = [ImportPart]()
        defer { for part in additions + merges { part.repository.lock() } }
        for input in review.sources {
            let ids = Set(selected.filter { $0.source == input.id }.map(\.item))
            let merge = Set(skipped.filter { $0.source == input.id }.map(\.item))
            guard !ids.isEmpty || !merge.isEmpty else { continue }
            let source = VaultRepository(root: input.root)
            try source.unlock(credential: input.credential)
            // Equal media bytes do not imply equal memberships, tags or locks.
            // Apply only a catalog that was actually presented for review.
            guard try source.reviewRevision() == review.sourceRevisions[input.id] else {
                source.lock()
                throw VaultError.changed
            }
            if !ids.isEmpty { additions.append(ImportPart(repository: source, selection: ids, reviewID: input.id, explicitCopies: explicitCopies)) }
            if !merge.isEmpty { merges.append(ImportPart(repository: source, selection: merge, reviewID: input.id, mergeOnly: true)) }
        }
        let applied = try importParts(additions + merges, review: review, detailsOnly: detailsOnly)
        return BackupImportResult(items: applied.items, added: applied.added, skipped: total - applied.added)
    }

    /// Resources commit before one atomic index write. After interruption,
    /// authenticated receipts distinguish unfinished work from existing files.
    public func importBackup(_ source: VaultRepository, selected: Set<UUID>) throws -> BackupImportResult {
        try importParts([ImportPart(repository: source, selection: selected)])
    }
    private func importParts(_ parts: [ImportPart], restoring: [UUID: SetupCopyIndex.Assignment]? = nil,
                             review: ImportReview? = nil, detailsOnly: Bool = false) throws -> BackupImportResult {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        guard !parts.isEmpty else { throw VaultError.invalidBackup }
        let includingDeleted = restoring != nil
        let expected = Dictionary(uniqueKeysWithValues: (review?.matches ?? []).flatMap { group in
            group.copies.filter { !$0.local }.map { ($0.id, group.id) }
        })
        var targets = [String: UUID]()
        if detailsOnly {
            guard let review, parts.allSatisfy(\.mergeOnly) else { throw VaultError.invalidBackup }
            for match in review.matches {
                guard let first = match.copies.first, first.local, first.item.deletedAt == nil else { throw VaultError.changed }
                targets[match.id] = first.item.id
            }
        }
        var transaction = try BackupImportStage(root: root, library: (header, key))
        let stage = transaction.directory
        let priorCount = next.items.count
        var committed = false
        defer { transaction.finish(committed: committed) }
        // Only appends can change the destination layout during this transaction.
        // Track each staged resource once, including paired motion and thumbnails.
        var destinationSlots = positions
        // Fresh setup includes deleted items and builds an entirely new library.
        // Items from its earlier archives are still incoming, not local choices.
        let localItemCount = includingDeleted ? 0 : next.items.count
        var totalBytes = next.items.reduce(0) { $0 + $1.byteCount }
        let candidates = includingDeleted ? [:] : Dictionary(grouping: next.items.lazy.filter(\.visible), by: \.byteCount)
        let deleted = Set(next.items.lazy.filter { $0.deletedAt != nil }.map(\.id))
        var known: [String: UUID] = [:]
        var scanned = Set<String>()
        var added = 0, skipped = 0
        var restrictions = [String: ImportRestrictions]()
        // A reviewed archive can contribute new items first and matched copies
        // later. Both parts share one membership sequence and one cover ID map.
        var nextOrder = next.items.isEmpty ? 0 : next.nextAlbumOrder
        var orderOffsets = [ObjectIdentifier: UInt32]()
        var importedIDs = [ObjectIdentifier: [UUID: UUID]]()
        var incomingPreferences = [String: (source: ObjectIdentifier, preference: AlbumPreference)]()
        if let review {
            for match in review.matches {
                for copy in match.copies {
                    restrictions[match.id, default: .init()].include(copy.item, blocked: copy.blocked)
                }
            }
        }
        for part in parts {
            let source = part.repository, selected = part.selection
            guard let sourceKey = source.key, let sourceHeader = source.header else { throw VaultError.locked }
            guard !selected.isEmpty, root.standardizedFileURL != source.root.standardizedFileURL else { throw VaultError.invalidBackup }
            let roots = source.items.filter { selected.contains($0.id) && $0.visible && (includingDeleted || $0.deletedAt == nil) }
            guard roots.count == selected.count else { throw VaultError.invalidBackup }
            var mapping: [UUID: UUID] = [:]
            var claimed = Set<UUID>()
            var exclusions: [CloudProvider: Set<UUID>] = [:]
            let origin = ObjectIdentifier(source)
            let orderOffset = orderOffsets[origin] ?? nextOrder
            if parts.count > 1, orderOffsets[origin] == nil {
                orderOffsets[origin] = orderOffset
                // Reserve only the orders this source actually contributes.
                let ids = parts.lazy.filter { $0.repository === source }.flatMap(\.selection)
                let last = ids.compactMap { source.item(for: $0)?.albumOrder?.max() }.max() ?? 0
                nextOrder = UInt32(clamping: UInt64(orderOffset) + UInt64(last) + 1)
            }
            func importedOrder(_ item: VaultItem, _ name: String) -> UInt32 {
                UInt32(clamping: UInt64(orderOffset) + UInt64(item.order(in: name)))
            }
            for item in roots {
                try Task.checkCancellation()
                let resources = try source.importResources(for: item)
                for resource in resources {
                    guard claimed.insert(resource.id).inserted else { throw VaultError.invalidBackup }
                }
                let signature: String
                let assignment = restoring?[item.id]
                if includingDeleted {
                    guard let assignment else { throw VaultError.changed }
                    signature = assignment.signature
                    if assignment.existing {
                        guard let prior = self.item(for: assignment.destination), prior.visible,
                              (prior.deletedAt != nil) == (item.deletedAt != nil),
                              try importSignature(prior) == signature else { throw VaultError.changed }
                    }
                } else if let reviewID = part.reviewID {
                    // Use the reviewed signature to choose a path. Both paths
                    // verify the actual bytes before accepting that decision.
                    guard let value = expected[ReviewItemID(source: reviewID, item: item.id)] else { throw VaultError.changed }
                    signature = value
                } else {
                    signature = try source.importSignature(resources)
                }
                let group = "\(item.contentType)|\(item.byteCount)|\(item.companionID != nil)"
                if !includingDeleted, scanned.insert(group).inserted {
                    for candidate in candidates[item.byteCount] ?? [] where candidate.contentType == item.contentType && (candidate.companionID == nil) == (item.companionID == nil) {
                        let candidateSignature = try importSignature(candidate)
                        if review == nil {
                            let policy = next.cloudPreferences ?? .init()
                            let blocked = Set(CloudProvider.allCases.filter { policy[$0].blocked.contains(candidate.id) })
                            restrictions[candidateSignature, default: .init()].include(candidate, blocked: blocked)
                        }
                        // Match review's first active copy, falling back to the first deleted one.
                        if let current = known[candidateSignature], !deleted.contains(current) || candidate.deletedAt != nil { continue }
                        known[candidateSignature] = candidate.id
                    }
                }
                if part.mergeOnly && known[signature] == nil { throw VaultError.changed }
                if detailsOnly && targets[signature] != known[signature] { throw VaultError.changed }
                let match = assignment?.existing == true ? assignment?.destination : known[signature]
                if !part.explicitCopies, let existing = match {
                    // Merges have no destination readback. Recheck this source
                    // before any memberships or protections can be combined.
                    if part.reviewID != nil, try source.importSignature(resources) != signature { throw VaultError.changed }
                    mapping[item.id] = existing; skipped += 1
                    if let index = destinationSlots[existing] {
                        let names = LibraryOrganization.names(next.items[index].albumNames + item.albumNames)
                        let tags = LibraryOrganization.names((next.items[index].tags ?? []) + (item.tags ?? []), limit: 64)
                        guard names.count <= 24, tags.count <= 32 else { throw VaultError.limit }
                        if names != next.items[index].albumNames {
                            next.items[index].setAlbums(names) { importedOrder(item, $0) }
                        }
                        if tags != (next.items[index].tags ?? []) { next.items[index].tags = tags }
                        if index >= localItemCount, item.favorite == true { next.items[index].favorite = true }
                        // The signature covers the original and any paired motion.
                        // Fill missing capture dates only. Keep local adjustments,
                        // import times and location choices, including removed GPS.
                        if !detailsOnly && next.items[index].captured == nil { next.items[index].captured = item.captured }
                        if !detailsOnly && next.items[index].isScreenshot == nil { next.items[index].isScreenshot = item.isScreenshot }
                        if !detailsOnly && item.capturedByMe == true { next.items[index].capturedByMe = true }
                        if item.isDeletionProtected { next.items[index].deletionProtected = true }
                        if item.isPreviewHidden { next.items[index].previewHidden = true }
                        restrictions[signature]?.apply(to: &next.items[index])
                        restrictions[signature]?.recordExclusions(for: existing, in: &exclusions)
                        if !detailsOnly, let sourceID = item.companionID,
                           let date = resources.first(where: { $0.id == sourceID })?.captured,
                           let localID = next.items[index].companionID,
                           let motion = destinationSlots[localID],
                           next.items[motion].captured == nil {
                            next.items[motion].captured = date
                        }
                    }
                    continue
                }
                guard !detailsOnly else { throw VaultError.changed }
                totalBytes += resources.reduce(0) { $0 + $1.byteCount }
                guard next.items.count + resources.count <= VaultLimits.itemCount,
                      totalBytes < VaultLimits.libraryBytes else { throw VaultError.limit }
                let ids = Dictionary(uniqueKeysWithValues: resources.map {
                    ($0.id, $0.id == item.id ? assignment?.destination ?? UUID() : UUID())
                })
                let verifySignature = part.reviewID != nil || assignment != nil
                var readback = ImportSignature()
                for resource in resources {
                    try Task.checkCancellation()
                    let id = ids[resource.id]!
                    let url = stage.appendingPathComponent(id.uuidString + ".enc")
                    let context = Self.context(header, id.uuidString)
                    if resource.storageVersion == 2 {
                        try VaultStream.reencrypt(source.assetURL(resource.id), to: url, size: resource.byteCount,
                            sourceKey: sourceKey, sourceContext: Self.context(sourceHeader, resource.id.uuidString), key: key, context: context)
                    } else { try VaultStream.encrypt(source.contents(of: resource.id), to: url, key: key, context: context) }
                    // Verify the authenticated destination against the review.
                    // This also avoids a second full read of each original.
                    if verifySignature, resource.isThumbnail != true {
                        let digest = try VaultStream.digest(url, size: resource.byteCount, key: key, context: context)
                        readback.append(resource, digest: digest)
                    } else {
                        try VaultStream.decrypt(url, to: nil, size: resource.byteCount, key: key, context: context)
                    }
                    var copy = VaultItem(id: id, name: resource.name, contentType: resource.contentType, byteCount: resource.byteCount, added: resource.added)
                    copy.captured = resource.captured; copy.duration = resource.duration
                    copy.isScreenshot = resource.isScreenshot
                    copy.capturedByMe = resource.capturedByMe
                    copy.deletionProtected = resource.deletionProtected
                    copy.previewHidden = resource.previewHidden
                    if resource.id == item.id { restrictions[signature]?.apply(to: &copy) }
                    copy.latitude = resource.latitude; copy.longitude = resource.longitude
                    copy.favorite = resource.favorite; copy.album = resource.album; copy.storageVersion = 2
                    copy.albums = resource.albums; copy.tags = resource.tags
                    copy.albumOrder = orderOffset == 0 || resource.albumNames.isEmpty ? resource.albumOrder :
                        resource.albumNames.map { importedOrder(resource, $0) }
                    copy.deletedAt = includingDeleted ? resource.deletedAt : nil
                    copy.companionID = resource.companionID.flatMap { ids[$0] }; copy.companionType = resource.companionType
                    copy.thumbnailID = resource.thumbnailID.flatMap { ids[$0] }
                    copy.isCompanion = resource.isCompanion; copy.isThumbnail = resource.isThumbnail
                    destinationSlots[id] = next.items.endIndex
                    next.items.append(copy)
                }
                if verifySignature, readback.finish() != signature { throw VaultError.changed }
                mapping[item.id] = ids[item.id]!
                // Respect exclusions even when the user deliberately adds another copy.
                restrictions[signature]?.recordExclusions(for: ids[item.id]!, in: &exclusions)
                if !includingDeleted { known[signature] = ids[item.id]! }
                added += 1
            }
            // Source permissions never opt items in. Source exclusions remain exclusions,
            // including when an exact duplicate is already in the destination library.
            var policies = next.cloudPreferences ?? .init()
            let originalPolicies = try source.cloudPreferences()
            for provider in CloudProvider.allCases {
                let blocked = originalPolicies[provider].blocked
                var ids = exclusions[provider] ?? []
                for (old, new) in mapping where blocked.contains(old) { ids.insert(new) }
                // Cloud Lock retains a previous manual selection while it
                // blocks uploads. A repeat merge must respect that choice.
                ids.subtract(policies[provider].blocked)
                guard !ids.isEmpty else { continue }
                policies[provider].blocked.formUnion(ids)
                policies[provider].selected.subtract(ids)
            }
            next.cloudPreferences = policies
            var selectedNames = Set(roots.flatMap(\.albumNames))
            if detailsOnly, let review { selectedNames.subtract(review.localAlbums) }
            importedIDs[origin, default: [:]].merge(mapping) { existing, _ in existing }
            for (name, preference) in source.manifest?.albumPreferences ?? [:] where selectedNames.contains(name) {
                if next.albumPreferences?[name] == nil, incomingPreferences[name] == nil {
                    incomingPreferences[name] = (origin, preference)
                }
            }
            if let incoming = source.manifest?.albumDirectory {
                var directory = next.albumDirectory ?? .init()
                try directory.merge(incoming, selectedAlbums: selectedNames)
                next.albumDirectory = directory
            }
        }
        // Resolve only selected or matched originals from the winning archive.
        // Other archives may reuse the same original UUID with different bytes.
        var albumPreferences = next.albumPreferences ?? [:]
        for (name, incoming) in incomingPreferences {
            albumPreferences[name] = incoming.preference.remappingCovers { importedIDs[incoming.source]?[$0] }
        }
        next.albumPreferences = albumPreferences
        cleanAlbumCovers(&next)
        try next.cloudPreferences?.validate(items: next.items)
        try Task.checkCancellation()
        try transaction.publish(ids: next.items.dropFirst(priorCount).map(\.id), index: committedIndex(),
                                header: header, key: key)
        try Task.checkCancellation()
        if let review {
            guard try reviewRevision() == review.revision else { throw VaultError.changed }
            var checked = Set<UUID>()
            for part in parts {
                guard let id = part.reviewID else { throw VaultError.changed }
                guard checked.insert(id).inserted else { continue }
                guard try part.repository.reviewRevision() == review.sourceRevisions[id] else { throw VaultError.changed }
            }
        }
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next; committed = true
        return BackupImportResult(items: next.items, added: added, skipped: skipped)
    }
    /// Duplicate a single visible original and its dependent resources. This
    /// uses the same recoverable publication as an import, without scanning
    /// unrelated originals or publishing an intermediate unprotected item.
    @discardableResult
    public func duplicate(_ expected: VaultItem) throws -> UUID {
        guard let key, let header, var next = manifest else { throw VaultError.locked }
        guard let original = item(for: expected.id), original == expected,
              original.visible, original.deletedAt == nil else { throw VaultError.changed }
        let resources = try importResources(for: original)
        guard next.items.count + resources.count <= VaultLimits.itemCount,
              next.items.reduce(0, { $0 + $1.byteCount }) + resources.reduce(0, { $0 + $1.byteCount })
                < VaultLimits.libraryBytes else { throw VaultError.limit }
        try Task.checkCancellation()
        let ids = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, UUID()) })
        guard let duplicateID = ids[original.id] else { throw VaultError.changed }
        let now = Date()
        let ordinal = next.nextAlbumOrder
        var copies = [VaultItem]()
        var transaction = try BackupImportStage(root: root, library: (header, key))
        var committed = false
        defer { transaction.finish(committed: committed) }
        for resource in resources {
            try Task.checkCancellation()
            guard let id = ids[resource.id] else { throw VaultError.changed }
            let url = transaction.directory.appendingPathComponent(id.uuidString + ".enc")
            let context = Self.context(header, id.uuidString)
            if resource.storageVersion == 2 {
                try VaultStream.reencrypt(assetURL(resource.id), to: url, size: resource.byteCount, sourceKey: key,
                    sourceContext: Self.context(header, resource.id.uuidString), key: key, context: context)
            } else {
                try VaultStream.encrypt(contents(of: resource.id), to: url, key: key, context: context)
            }
            try VaultStream.decrypt(url, to: nil, size: resource.byteCount, key: key, context: context)
            var copy = VaultItem(id: id, name: resource.name, contentType: resource.contentType,
                                 byteCount: resource.byteCount, added: now)
            copy.storageVersion = 2
            copy.captured = resource.captured; copy.duration = resource.duration
            copy.latitude = resource.latitude; copy.longitude = resource.longitude
            copy.isScreenshot = resource.isScreenshot; copy.favorite = resource.favorite
            copy.capturedByMe = resource.capturedByMe
            copy.previewHidden = resource.previewHidden; copy.deletionProtected = resource.deletionProtected
            copy.tags = resource.tags
            if !resource.albumNames.isEmpty { copy.setAlbums(resource.albumNames) { _ in ordinal } }
            copy.companionID = resource.companionID.flatMap { ids[$0] }
            copy.thumbnailID = resource.thumbnailID.flatMap { ids[$0] }
            copy.companionType = resource.companionType
            copy.isThumbnail = resource.isThumbnail; copy.isCompanion = resource.isCompanion
            copies.append(copy)
        }
        next.items.insert(contentsOf: copies, at: 0)
        next.touchAlbums(Set(original.albumNames))
        if var policy = next.cloudPreferences {
            // A manual selection grants permission for the old UUID alone.
            for provider in CloudProvider.backupProviders where policy[provider].blocked.contains(original.id) {
                policy[provider].blocked.insert(duplicateID)
            }
            try policy.validate(items: next.items)
            next.cloudPreferences = policy
        }
        try Task.checkCancellation()
        try transaction.publish(ids: copies.map(\.id), index: committedIndex(), header: header, key: key)
        try Task.checkCancellation()
        try persist(next, key: key, header: header)
        manifest = next; committed = true
        return duplicateID
    }

    private func importResources(for item: VaultItem) throws -> [VaultItem] {
        var result = [item]
        for (id, companion) in [(item.companionID, true), (item.thumbnailID, false)] {
            if let id {
                guard let resource = self.item(for: id), !resource.visible, resource.pendingImport != true,
                      resource.companionID == nil, resource.thumbnailID == nil,
                      companion ? resource.isCompanion == true : resource.isThumbnail == true,
                      !result.contains(where: { $0.id == id }) else { throw VaultError.invalidBackup }
                result.append(resource)
            }
        }
        return result
    }
    private struct ImportSignature {
        private var hash = SHA256()

        mutating func append(_ item: VaultItem, digest: Data) {
            hash.update(data: Data("\(item.contentType.utf8.count):\(item.contentType):\(item.byteCount):".utf8))
            hash.update(data: digest)
        }

        mutating func finish() -> String { Data(hash.finalize()).base64EncodedString() }
    }

    private func importSignature(_ item: VaultItem) throws -> String {
        try importSignature(importResources(for: item))
    }
    private func importSignature(_ resources: [VaultItem]) throws -> String {
        guard let key, let header else { throw VaultError.locked }
        var signature = ImportSignature()
        // Thumbnails are derived previews, not original content. Live Photo motion
        // participates so two stills with different motion are never collapsed.
        for resource in resources where resource.isThumbnail != true {
            let digest = resource.storageVersion == 2
                ? try VaultStream.digest(assetURL(resource.id), size: resource.byteCount, key: key, context: Self.context(header, resource.id.uuidString))
                : Data(SHA256.hash(data: try contents(of: resource.id)))
            signature.append(resource, digest: digest)
        }
        return signature.finish()
    }
    private func assetURL(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".enc") }
    static func context(_ header: VaultHeader, _ item: String) -> String { "Calc84/v\(header.version)/\(header.id.uuidString)/\(item)" }
    private func encryptedIndex(_ next: VaultManifest, key: SymmetricKey, header: VaultHeader) throws -> Data {
        try LibraryOrganization.validate(next)
        let encoded = try JSONEncoder().encode(next)
        guard encoded.count + 28 <= VaultLimits.manifestBytes else { throw VaultError.limit }
        return try VaultCrypto.seal(encoded, key: key, context: Self.context(header, "manifest"))
    }
    private func persist(_ next: VaultManifest, key: SymmetricKey, header: VaultHeader) throws {
        try Self.write(encryptedIndex(next, key: key, header: header), to: root.appendingPathComponent("index.enc"))
    }
    private static func decodeManifest(_ encrypted: Data, header: VaultHeader, key: SymmetricKey) throws -> VaultManifest {
        let data = try VaultCrypto.open(encrypted, key: key, context: context(header, "manifest"))
        let result = try JSONDecoder().decode(VaultManifest.self, from: data)
        let ids = Set(result.items.map(\.id))
        guard [1, 2].contains(result.version), result.items.count <= VaultLimits.itemCount, ids.count == result.items.count,
              result.items.allSatisfy({ item in
                  item.byteCount >= 0 && item.byteCount <= (item.storageVersion == 2 ? VaultLimits.fileBytes : VaultLimits.memoryBytes)
                  && item.name.count <= 180 && item.contentType.count <= 120 && (item.album?.count ?? 0) <= 100
                  && (item.storageVersion == nil || item.storageVersion == 2)
                  && (item.companionID == nil || (ids.contains(item.companionID!) && item.companionID != item.id))
                  && (item.thumbnailID == nil || (ids.contains(item.thumbnailID!) && item.thumbnailID != item.id))
                  && (item.captured?.timeIntervalSince1970.isFinite ?? true)
                  && (item.duration.map { $0.isFinite && $0 >= 0 } ?? true)
              }) else { throw VaultError.invalidBackup }
        try result.cloudPreferences?.validate(items: result.items)
        try LibraryOrganization.validate(result)
        guard result.items.reduce(0, { $0 + $1.byteCount }) < VaultLimits.backupBytes else { throw VaultError.limit }
        return result
    }
    private func stagingDirectory() throws -> URL {
        let parent = root.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let directory = parent.appendingPathComponent("stage-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
    static func write(_ data: Data, to url: URL) throws {
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
    static func read(_ url: URL, limit: Int) throws -> Data {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
        guard size <= limit else { throw VaultError.limit }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let data = try VaultStream.exact(size, from: input)
        guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw VaultError.limit }
        return data
    }
}
