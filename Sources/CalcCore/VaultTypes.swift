import Foundation

public enum VaultError: Error, LocalizedError {
    case invalidPassword, invalidRecovery, wrongPasswordOrDamaged, invalidBackup, limit, exists, locked, missing, changed, invalidCode
    public var errorDescription: String? {
        switch self {
        case .invalidPassword: return "Use at least 14 characters. A few unrelated words work well."
        case .invalidRecovery: return "Save the new generated recovery key. It must be different from every source backup’s key."
        case .wrongPasswordOrDamaged: return "The password is incorrect, or the encrypted data is damaged."
        case .invalidBackup: return "This backup is incomplete or unsupported. Your current files have not changed."
        case .limit: return "This version supports files up to 64 GiB, libraries up to about 1 TiB, and 5,000 stored resources including thumbnails and Live Photo videos. Check available storage too."
        case .exists: return "A library already exists. Restore is available only in an empty installation."
        case .locked: return "Unlock your library again."
        case .missing: return "The encrypted file could not be found."
        case .changed: return "The library changed. Create a fresh backup."
        case .invalidCode: return "Choose a personal code with 6–12 digits. The shared code is retired."
        }
    }
}

public enum DeletionProtectionError: LocalizedError, Sendable {
    case protectedItem
    public var errorDescription: String? {
        "Nothing was deleted. Turn off Photo Lock in Details first."
    }
}

public struct VaultItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public let contentType: String
    public let byteCount: Int
    public let added: Date
    public var captured: Date? = nil
    public var duration: Double? = nil
    public var latitude: Double? = nil
    public var longitude: Double? = nil
    /// Older imports without PhotoKit classification can use filename hints.
    public var isScreenshot: Bool? = nil
    /// Only a verified Calc84 camera receipt supplies this flag. Older
    /// libraries have no reliable provenance, so don't infer it from a name.
    public internal(set) var capturedByMe: Bool? = nil
    public var favorite: Bool? = nil
    // Absence preserves the original encoding for unprotected and older items.
    public internal(set) var deletionProtected: Bool? = nil
    // Optional for manifests written before preview concealment.
    public internal(set) var previewHidden: Bool? = nil
    public var isPreviewHidden: Bool { previewHidden == true }
    public var isDeletionProtected: Bool { deletionProtected == true }
    public var album: String? = nil
    // Optional additions keep pre-0.10 archives readable. `album` mirrors the first membership.
    public var albums: [String]? = nil
    /// Parallel to albumNames. Older vaults have no membership order.
    var albumOrder: [UInt32]? = nil
    public var tags: [String]? = nil
    public var deletedAt: Date? = nil
    public var storageVersion: Int? = nil
    public var companionID: UUID? = nil
    public var companionType: String? = nil
    public var isCompanion: Bool? = nil
    public var thumbnailID: UUID? = nil
    public var isThumbnail: Bool? = nil
    public var pendingImport: Bool? = nil
    public var chronologicalDate: Date { captured ?? added }
    public var visible: Bool { isCompanion != true && isThumbnail != true && pendingImport != true }
    public var albumNames: [String] { albums ?? album.map { $0.isEmpty ? [] : [$0] } ?? [] }
}

public enum UtilityCollection: String, Sendable, CaseIterable {
    case hidden, recentlyDeleted

    public func includes(_ item: VaultItem) -> Bool {
        guard item.visible else { return false }
        switch self {
        case .hidden: return item.deletedAt == nil && item.isPreviewHidden
        case .recentlyDeleted: return item.deletedAt != nil
        }
    }
}

public struct MediaDetails: Sendable {
    public var captured: Date?
    public var duration: Double?
    public var latitude: Double?
    public var longitude: Double?
    public var isScreenshot: Bool?
    public init(captured: Date? = nil, duration: Double? = nil, latitude: Double? = nil, longitude: Double? = nil,
                isScreenshot: Bool? = nil) {
        self.captured = captured; self.duration = duration; self.latitude = latitude; self.longitude = longitude
        self.isScreenshot = isScreenshot
    }
}

public struct VaultCredential: Codable, Sendable {
    public let id: UUID
    public let key: Data
}

public struct BackupImportResult: Sendable {
    public let items: [VaultItem]
    public let added: Int
    public let skipped: Int
}

public struct BackupRecoveryReport: Sendable {
    public let items: [VaultItem]
    public let skippedItemCount: Int
    public let damagedResourceCount: Int
    public let metadataRecovered: Bool
    public let backupCreatedAt: Date?
}
public struct BackupVerification: Sendable {
    public let itemCount: Int
    public let metadataRecovered: Bool
    public let backupCreatedAt: Date?
}

/// In-memory setup input only. Never persist or log source recovery secrets.
public struct SetupBackupSource: Sendable {
    public let archive: BackupArchiveSource
    public let recovery: String
    /// Compatibility for existing single-file callers. Consume archive when reading.
    public var url: URL { archive.urls[0] }
    public init(url: URL, recovery: String) { self.init(archive: .single(url), recovery: recovery) }
    public init(archive: BackupArchiveSource, recovery: String) { self.archive = archive; self.recovery = recovery }
}

/// Private, authenticated scratch library retained by the setup screen.
/// No file password, unencrypted content or persistent bookmark is kept here.
public struct StagedSetupBackup: Sendable {
    let root: URL
    let credential: VaultCredential
    let indexDigest: Data
    let headerDigest: Data
    public let byteCount: Int64
    public let backupCreatedAt: Date?
}

public enum SetupInput: Sendable {
    case file(SetupBackupSource)
    case staged(StagedSetupBackup)
}

public enum VaultCode {
    public static let starter = "160160"
    public static func valid(_ code: String) -> Bool {
        (6...12).contains(code.count) && code.utf8.allSatisfy { (48...57).contains($0) } && code != starter
    }
    public static func isDirectEntry(_ expression: String, evaluated: Bool) -> Bool {
        !evaluated && (6...12).contains(expression.count) && expression.utf8.allSatisfy { (48...57).contains($0) }
    }
    public static func generateRecovery() -> String {
        VaultCrypto.random(32).map { String(format: "%02X", $0) }.enumerated().map {
            ($0.offset > 0 && $0.offset % 4 == 0 ? "-" : "") + $0.element
        }.joined()
    }
    public static func validRecovery(_ value: String) -> Bool {
        let key = normalizeRecovery(value)
        return key.utf8.count == 64 && key.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0)
        }
    }
    /// File passwords are used byte-for-byte. Exclude every value the existing
    /// v2 reader would interpret as a formatted recovery key.
    public static func validBackupPassword(_ password: String) -> Bool {
        guard password.utf8.count <= 1024, password.count >= 14,
              password.unicodeScalars.first?.properties.isWhitespace == false,
              password.unicodeScalars.last?.properties.isWhitespace == false,
              password.rangeOfCharacter(from: .newlines) == nil else { return false }
        return compactRecovery(password) == nil
    }
    private static func compactRecovery(_ text: String) -> String? {
        let compact = text.filter { !$0.isWhitespace && $0 != "-" }
        guard compact.count == 64 && compact.allSatisfy(\.isHexDigit) else { return nil }
        return compact
    }
    public static func normalizeRecovery(_ text: String) -> String {
        compactRecovery(text)?.uppercased() ?? text // Keep legacy passwords byte-for-byte compatible.
    }
    public static func verifier(_ code: String, salt: Data) throws -> Data {
        try VaultCrypto.derive(password: code, salt: salt, rounds: VaultCrypto.rounds).withUnsafeBytes { Data($0) }
    }
    public static func equal(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    public static func salt() -> Data { VaultCrypto.random(32) }
}

struct VaultManifest: Codable {
    var version = 2
    var items: [VaultItem] = []
    var cloudPreferences: CloudPreferences? = nil
    var albumPreferences: [String: AlbumPreference]? = nil
    var albumDirectory: AlbumDirectory? = nil
}

struct VaultHeader: Codable, Sendable {
    var version = 1
    var id: UUID
    var salt: Data
    var rounds: Int
    var wrappedKey: Data? = nil

    func validate() throws {
        guard (version == 1 || version == 2), salt.count == 32, rounds == VaultCrypto.rounds,
              (version == 1 || wrappedKey?.count == 60) else {
            throw VaultError.invalidBackup
        }
    }
}

public enum VaultLimits {
    public static let fileBytes = 64 * 1024 * 1024 * 1024
    public static let backupBytes = 1024 * 1024 * 1024 * 1024
    // Covers two 12 MiB envelopes and chunk headers for a full 1 TiB archive.
    static let libraryBytes = backupBytes - 128 * 1024 * 1024
    public static let memoryBytes = 128 * 1024 * 1024
    public static let chunkBytes = 1024 * 1024
    public static let manifestBytes = 4 * 1024 * 1024
    public static let itemCount = 5_000
}
