import Foundation

public enum CloudProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case mega, koofr
    public static var backupProviders: [CloudProvider] { allCases }
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .mega: return "MEGA"
        case .koofr: return "Koofr"
        }
    }
}

/// Stored only inside the encrypted manifest. Missing preferences are manual/empty.
public struct CloudBackupPolicy: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case manual, automatic }
    public var mode: Mode
    public var selected: Set<UUID>
    public var blocked: Set<UUID>
    public init(mode: Mode = .manual, selected: Set<UUID> = [], blocked: Set<UUID> = []) {
        self.mode = mode; self.selected = selected; self.blocked = blocked
    }
    public func includes(_ item: VaultItem) -> Bool {
        item.visible && item.deletedAt == nil && !item.isDeletionProtected && !blocked.contains(item.id)
            && (mode == .automatic || selected.contains(item.id))
    }
    public func itemIDs(in items: [VaultItem]) -> Set<UUID> { Set(items.filter(includes).map(\.id)) }
}

public struct CloudPreferences: Codable, Equatable, Sendable {
    public var mega = CloudBackupPolicy()
    public var koofr = CloudBackupPolicy()
    public init() {}
    // Ignore retired destinations in old manifests. Their choices must never
    // migrate to another provider or be written back on the next save.
    private enum CodingKeys: String, CodingKey { case mega, koofr }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        mega = try values.decode(CloudBackupPolicy.self, forKey: .mega)
        // A missing key means an older library. A malformed policy must still fail.
        if values.contains(.koofr) { koofr = try values.decode(CloudBackupPolicy.self, forKey: .koofr) }
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(mega, forKey: .mega)
        // Avoid expanding a legacy manifest near the size limit until Koofr is used.
        if koofr != CloudBackupPolicy() { try values.encode(koofr, forKey: .koofr) }
    }
    public subscript(_ provider: CloudProvider) -> CloudBackupPolicy {
        get {
            switch provider {
            case .mega: return mega
            case .koofr: return koofr
            }
        }
        set {
            switch provider {
            case .mega: mega = newValue
            case .koofr: koofr = newValue
            }
        }
    }
    func validate(items: [VaultItem]) throws {
        let ids = Set(items.filter(\.visible).map(\.id))
        for provider in CloudProvider.allCases {
            let policy = self[provider]
            guard policy.selected.isSubset(of: ids), policy.blocked.isSubset(of: ids) else { throw VaultError.invalidBackup }
        }
    }
    mutating func remove(_ ids: Set<UUID>) {
        for provider in CloudProvider.allCases {
            self[provider].selected.subtract(ids); self[provider].blocked.subtract(ids)
        }
    }
}
