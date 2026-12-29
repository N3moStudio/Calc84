import XCTest
import Security
import CalcCore
@testable import Calc84

@MainActor
final class CloudConsentTests: XCTestCase {
    private var credentials: CloudCredentials!
    private var defaults: UserDefaults!
    private var cloud: CloudBackupModel!
    private var vault: VaultModel!
    private let library = UUID()

    override func setUpWithError() throws {
        credentials = CloudCredentials(service: "studio.n3mo.calc84.consent-tests." + UUID().uuidString)
        defaults = try XCTUnwrap(UserDefaults(suiteName: credentials.service))
        cloud = CloudBackupModel(credentials: credentials, defaults: defaults)
        vault = VaultModel()
        vault.unlocked = true
        cloud.setLibrary(library)
    }

    override func tearDownWithError() throws {
        cloud.lock()
        defaults.removePersistentDomain(forName: credentials.service)
        for provider in CloudProvider.allCases { try credentials.remove(provider) }
    }

    private func signIn(_ provider: CloudProvider, _ address: String) throws {
        try credentials.save(CloudLogin(email: address, secret: "fixture"), for: provider)
        cloud.refresh()
    }

    func testRefreshCancelsOnlyWhenActiveUploadApprovalChanges() async throws {
        enum Change: CaseIterable { case unavailable, replaced, revoked }
        for change in Change.allCases {
            let target = CloudProvider.koofr
            try signIn(target, "one@example.invalid")
            cloud.approve(try XCTUnwrap(cloud.destinationForReview(target)), vault: vault)
            XCTAssertTrue(cloud.backupConnections.contains(target))
            let done = expectation(description: "Checked a pending response")
            cloud.start(vault) {
                defer { done.fulfill() }
                self.cloud.activeProvider = target
                self.cloud.refresh()
                XCTAssertFalse(Task.isCancelled, "Reopening the cloud screen must not interrupt the same upload")
                var login = try XCTUnwrap(self.credentials.load(target))
                switch change {
                case .unavailable:
                    try self.credentials.remove(target)
                case .replaced:
                    login.connectionID = UUID()
                    try self.credentials.save(login, for: target)
                case .revoked:
                    login.approvedLibraryID = nil
                    try self.credentials.save(login, for: target)
                }
                self.cloud.refresh()
                XCTAssertTrue(Task.isCancelled, "An old provider callback must not change the newly loaded status")
            }
            await fulfillment(of: [done], timeout: 5)
            XCTAssertFalse(vault.busy || cloud.running)
            XCTAssertNil(cloud.error)
        }
    }

    func testChangingAccountsBlocksAllUploadPathsWithoutChangingExclusions() throws {
        for provider in CloudProvider.backupProviders {
            try signIn(provider, "one@example.invalid")
            let first = try XCTUnwrap(cloud.destinationForReview(provider))
            cloud.approve(first, vault: vault)
            XCTAssertTrue(cloud.backupConnections.contains(provider))
            let policy = CloudBackupPolicy(mode: .automatic, selected: [UUID()], blocked: [UUID()])
            vault.cloudPreferences[provider] = policy
            cloud.disconnect(provider)
            try signIn(provider, "two@example.invalid")
            XCTAssertTrue(cloud.connected.contains(provider))
            XCTAssertFalse(cloud.backupConnections.contains(provider))
            cloud.backup(vault: vault, automaticOnly: true)
            XCTAssertFalse(cloud.running)
            cloud.backup(vault: vault, only: provider, verifyAll: true)
            XCTAssertFalse(cloud.running)
            cloud.backup(vault: vault)
            XCTAssertFalse(cloud.running)
            XCTAssertEqual(vault.cloudPreferences[provider], policy)
            XCTAssertThrowsError(try credentials.approve(first))
            let second = try XCTUnwrap(cloud.destinationForReview(provider))
            XCTAssertEqual(second.email, "two@example.invalid")
            XCTAssertNotEqual(first.connectionID, second.connectionID)
            XCTAssertFalse(vault.busy)
            cloud.disconnect(provider)
        }
    }

    func testBackupEvidenceStaysConsistentWhenTheFailedPhotoIsBlocked() throws {
        try signIn(.mega, "one@example.invalid")
        let account = try XCTUnwrap(cloud.destinationForReview(.mega))
        cloud.approve(account, vault: vault)
        func seed() throws -> VaultItem {
            let data = try JSONSerialization.data(withJSONObject: [
                "id": UUID().uuidString, "name": "test.jpg", "contentType": "public.jpeg",
                "byteCount": 1, "added": 0] as [String: Any])
            return try JSONDecoder().decode(VaultItem.self, from: data)
        }
        let first = try seed(), second = try seed(), unaffected = try seed()
        vault.items = [first, second, unaffected]
        var receipt = CloudReceipt()
        receipt.vaultID = library
        receipt.connectionID = account.connectionID
        receipt.saved = Date()
        receipt.snapshotID = UUID()
        receipt.catalogSHA256 = String(repeating: "a", count: 64)
        receipt.itemIDs = [first.id, second.id, unaffected.id]
        cloud.receipts[.mega] = receipt
        XCTAssertNotNil(cloud.verifiedCopyDate(first, provider: .mega))
        vault.cloudPreferences.mega.selected = [first.id]
        cloud.markBackupFailure(.mega, vault: vault)
        vault.cloudPreferences.mega.blocked = [first.id]
        vault.cloudPreferences.mega.selected.insert(second.id)
        cloud.markBackupFailure(.mega, vault: vault)
        XCTAssertFalse(vault.cloudPreferences.mega.includes(first))
        XCTAssertEqual(cloud.itemStatus(first, provider: .mega), "Last backup failed")
        XCTAssertNil(cloud.verifiedCopyDate(first, provider: .mega))
        XCTAssertNil(cloud.verifiedCopyDate(second, provider: .mega))
        XCTAssertEqual(cloud.verifiedCopyDate(unaffected, provider: .mega), receipt.saved)
        XCTAssertEqual(cloud.indicators(for: vault.cloudPreferences).verified, [unaffected.id])
        let report = cloud.backupHealth(for: vault, preferences: defaults)
        XCTAssertEqual(report.protectedIDs, [unaffected.id])
        XCTAssertEqual(report.failedIDs, [second.id])
        XCTAssertEqual(report.uncoveredIDs, [first.id])
    }

    func testApprovalSurvivesRelaunchButIsLimitedToOneLibraryAndProvider() throws {
        try signIn(.mega, "one@example.invalid")
        try signIn(.koofr, "one@example.invalid")
        let target = try XCTUnwrap(cloud.destinationForReview(.mega))
        cloud.approve(target, vault: vault)
        let next = CloudBackupModel(credentials: credentials, defaults: defaults)
        next.setLibrary(library)
        XCTAssertEqual(next.backupConnections, [.mega])
        next.lock()
        XCTAssertTrue(next.backupConnections.isEmpty)
        next.setLibrary(UUID())
        XCTAssertTrue(next.backupConnections.isEmpty)
        next.approve(target, vault: vault)
        XCTAssertTrue(next.backupConnections.isEmpty)
        XCTAssertEqual(next.connected, [.mega, .koofr])
    }

    func testStaleDialogCannotApproveAnotherSessionEvenForSameEmail() throws {
        try signIn(.mega, "one@example.invalid")
        let target = try XCTUnwrap(cloud.destinationForReview(.mega))
        try signIn(.mega, target.email)
        cloud.approve(target, vault: vault)
        XCTAssertTrue(cloud.backupConnections.isEmpty)
        let current = try XCTUnwrap(cloud.destinationForReview(.mega))
        vault.unlocked = false
        cloud.approve(current, vault: vault)
        XCTAssertTrue(cloud.backupConnections.isEmpty)
    }

    func testOldSignInIsReadOnlyUntilConfirmed() throws {
        let data = Data(#"{"email":"old@example.invalid","secret":"fixture"}"#.utf8)
        let old = try JSONDecoder().decode(CloudLogin.self, from: data)
        XCTAssertNil(old.connectionID)
        try credentials.save(old, for: .koofr)
        cloud.refresh()
        XCTAssertEqual(cloud.connected, [.koofr])
        XCTAssertTrue(cloud.backupConnections.isEmpty)
        let target = try XCTUnwrap(cloud.destinationForReview(.koofr))
        cloud.approve(target, vault: vault)
        XCTAssertEqual(cloud.backupConnections, [.koofr])
    }

    func testUpgradeRemovesOnlyRetiredSignInAndReceipt() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: credentials.service,
            kSecAttrAccount as String: "blomp", kSecAttrSynchronizable as String: false
        ]
        defer { SecItemDelete(query as CFDictionary) }
        var item = query
        item[kSecValueData as String] = Data("obsolete".utf8)
        XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
        defaults.set(Data([0]), forKey: "cloudReceipt.blomp")
        for provider in CloudProvider.allCases {
            try signIn(provider, "one@example.invalid")
            defaults.set(Data([1]), forKey: "cloudReceipt." + provider.rawValue)
        }
        let upgraded = CloudBackupModel(credentials: credentials, defaults: defaults)
        upgraded.setLibrary(library)
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, nil), errSecItemNotFound)
        XCTAssertNil(defaults.data(forKey: "cloudReceipt.blomp"))
        XCTAssertEqual(upgraded.connected, [.mega, .koofr])
        for provider in CloudProvider.allCases {
            XCTAssertEqual(defaults.data(forKey: "cloudReceipt." + provider.rawValue), Data([1]))
        }
    }
}
