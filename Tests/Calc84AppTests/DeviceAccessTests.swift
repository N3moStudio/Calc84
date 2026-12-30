import XCTest
import Security
import CalcCore
@testable import Calc84

@MainActor
final class DeviceAccessTests: XCTestCase {
    private var service: String!
    private var root: URL!
    private var access: DeviceAccess!
    private let personalCode = "234567"

    override func setUpWithError() throws {
        service = "studio.n3mo.calc84.access-tests." + UUID().uuidString
        access = DeviceAccess(service: service)
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        SecItemDelete(query as CFDictionary)
        try FileManager.default.removeItem(at: root)
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service!,
         kSecAttrAccount as String: "local-library", kSecAttrSynchronizable as String: false]
    }

    private func credential(id: UUID = UUID(), byte: UInt8 = 7) throws -> VaultCredential {
        let data = try JSONSerialization.data(withJSONObject: ["id": id.uuidString,
            "key": Data(repeating: byte, count: 32).base64EncodedString()])
        return try JSONDecoder().decode(VaultCredential.self, from: data)
    }

    private func recordData() throws -> Data {
        var request = query
        request[kSecReturnData as String] = true
        var value: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(request as CFDictionary, &value), errSecSuccess)
        return try XCTUnwrap(value as? Data)
    }

    func testCleanUnlockPreservesRecordAndSuccessfulRetryClearsFailureCount() async throws {
        let key = try credential()
        try await access.enroll(code: personalCode, credential: key)
        // Trailing whitespace is valid JSON and disappears on a redundant rewrite.
        let marked = try recordData() + Data([0x0A])
        XCTAssertEqual(SecItemUpdate(query as CFDictionary, [kSecValueData as String: marked] as CFDictionary), errSecSuccess)
        let accepted = try await access.unlock(code: personalCode, id: key.id)
        XCTAssertEqual(accepted?.key, key.key)
        XCTAssertTrue(try recordData() == marked)

        struct RetryState: Decodable { let failures: Int; let nextAttempt: Date }
        let failed = try await access.unlock(code: "666666", id: key.id)
        XCTAssertNil(failed)
        XCTAssertEqual(try JSONDecoder().decode(RetryState.self, from: recordData()).failures, 1)
        let retried = try await DeviceAccess(service: service).unlock(code: personalCode, id: key.id)
        XCTAssertEqual(retried?.key, key.key)
        let reset = try JSONDecoder().decode(RetryState.self, from: recordData())
        XCTAssertEqual(reset.failures, 0)
        XCTAssertEqual(reset.nextAttempt, .distantPast)
    }

    func testHoldInvalidatedByEditingCannotPublishLibraryAndFreshRetryWorks() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let saved = try await engine.add(data: Data([1]), name: "Fixture", contentType: "public.data")
        try await access.enroll(code: personalCode, credential: engine.credential())
        await engine.lock()
        let model = VaultModel(engine: engine, deviceAccess: access)
        // Simulate a new input arriving immediately after the operation begins.
        let stale = await model.enter(code: personalCode, whileCurrent: { !model.busy })
        XCTAssertFalse(stale)
        XCTAssertFalse(model.unlocked)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.message)

        // Also revoke the request at the final check. At that point the
        // engine has opened the fixture but the UI should still be locked.
        var checks = 0
        let first = await model.enter(code: personalCode) { checks += 1; return true }
        XCTAssertTrue(first && model.unlocked)
        XCTAssertGreaterThan(checks, 2)
        model.lock()
        var remaining = checks
        let late = await model.enter(code: personalCode) { remaining -= 1; return remaining > 0 }
        XCTAssertFalse(late)
        XCTAssertEqual(remaining, 0)
        XCTAssertFalse(model.unlocked || model.busy)
        XCTAssertTrue(model.items.isEmpty)
        do {
            _ = try await engine.credential()
            XCTFail("A cancelled hold left the engine open.")
        } catch VaultError.locked { }

        let retry = await model.enter(code: personalCode)
        XCTAssertTrue(retry && model.unlocked)
        XCTAssertEqual(model.items, saved)
        model.lock()
    }

    func testRepeatedEntryLoadsTheCurrentLibraryAndLockClearsIt() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        var saved: [VaultItem] = []
        for index in 0..<66 {
            saved = try await engine.add(data: Data([UInt8(index)]), name: "Fixture-\(index)", contentType: "public.data")
        }
        try await access.enroll(code: personalCode, credential: engine.credential())
        await engine.lock()
        let model = VaultModel(engine: engine, deviceAccess: access)
        var durations: [Int] = []
        for _ in 0..<3 {
            let start = ProcessInfo.processInfo.systemUptime
            let entered = await model.enter(code: personalCode)
            durations.append(Int((ProcessInfo.processInfo.systemUptime - start) * 1000))
            XCTAssertTrue(entered && model.unlocked)
            XCTAssertEqual(model.items, saved)
            model.lock()
            XCTAssertFalse(model.unlocked)
            XCTAssertTrue(model.items.isEmpty)
        }
        // Measure authentication and manifest loading separately from the
        // deliberate half-second gesture and XCTest's idle waits.
        print("QA_ENTRY median_ms=\(durations.sorted()[1])")
    }

    func testLegacyRecordDoesNotSilentlyEnableStarterCode() async throws {
        struct LegacyRecord: Encodable {
            let credential: VaultCredential
            let salt: Data
            let verifier: Data
            let failures = 0
            let nextAttempt = Date.distantPast
        }
        let key = try credential()
        let salt = VaultCode.salt()
        let record = LegacyRecord(credential: key, salt: salt, verifier: try VaultCode.verifier(personalCode, salt: salt))
        var request = query
        request[kSecValueData as String] = try JSONEncoder().encode(record)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        XCTAssertEqual(SecItemAdd(request as CFDictionary, nil), errSecSuccess)

        let starter = try await access.unlock(code: VaultCode.starter, id: key.id)
        XCTAssertNil(starter)
        let accepted = try await access.unlock(code: personalCode, id: key.id)
        XCTAssertEqual(accepted?.key, key.key)
    }

    func testEnabledLegacyPreferenceIsIgnoredAcrossMigration() async throws {
        let key = try credential()
        try await access.enroll(code: personalCode, credential: key)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: recordData()) as? [String: Any])
        legacy["backupCodeEnabled"] = true
        let data = try JSONSerialization.data(withJSONObject: legacy)
        XCTAssertEqual(SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary), errSecSuccess)
        let reloaded = DeviceAccess(service: service)
        let starter = try await reloaded.unlock(code: VaultCode.starter, id: key.id)
        XCTAssertNil(starter)
        do { try await reloaded.change(old: VaultCode.starter, new: "654321", id: key.id); XCTFail() } catch {}
        try await reloaded.change(old: personalCode, new: "654321", id: key.id)
        let changed = try await reloaded.unlock(code: "654321", id: key.id)
        XCTAssertEqual(changed?.key, key.key)
    }

    func testCredentialMismatchCannotReplaceCode() async throws {
        let key = try credential()
        try await access.enroll(code: personalCode, credential: key)
        let wrong = try credential(id: key.id, byte: 42)
        do { try await access.replaceCode(new: "654321", credential: wrong); XCTFail() } catch {}
        let saved = try await access.unlock(code: personalCode, id: key.id)
        XCTAssertEqual(saved?.key, key.key)
    }

    func testRetryDelaySurvivesReload() async throws {
        let key = try credential()
        try await access.enroll(code: personalCode, credential: key)
        for _ in 0..<6 { _ = try await access.unlock(code: "666666", id: key.id) }
        do {
            _ = try await DeviceAccess(service: service).unlock(code: personalCode, id: key.id, reportThrottle: true)
            XCTFail("A reload must respect the retry delay")
        } catch is DeviceAccess.RetryDelay {}
    }

    func testDeletionAlertExcludesProtectedAndRejectsStaleRequests() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("deletion"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let first = try await engine.add(data: Data([1]), name: "a.jpg", contentType: "public.jpeg")
        _ = try await engine.add(data: Data([2]), name: "b.jpg", contentType: "public.jpeg")
        let guarded = try await engine.setDeletionProtection(ids: [first[0].id], enabled: true)
        let generation = UUID()
        let alert = LibraryDeletion(items: guarded, generation: generation, permanently: false)
        XCTAssertEqual(alert.title, "Delete 1 of 2?")
        XCTAssertEqual(alert.reviewAction, "Review 1 Locked")
        XCTAssertEqual(alert.confirmAction, "Move 1 to Recently Deleted")
        XCTAssertEqual(alert.protectedCount, 1)
        XCTAssertTrue(alert.detail.contains("1 item has Photo Lock and will stay"))
        XCTAssertEqual(alert.locked.map(\.name), ["a.jpg"])
        XCTAssertEqual(alert.eligible.map(\.name), ["b.jpg"])
        XCTAssertTrue(alert.matches(guarded, session: generation))
        XCTAssertFalse(alert.matches(guarded, session: UUID()))
        XCTAssertFalse(alert.matches(first, session: generation))
        let other = try XCTUnwrap(alert.eligible.first)
        let locked = try await engine.setDeletionProtection(ids: [other.id], enabled: true)
        XCTAssertFalse(alert.matches(locked, session: generation))
        let none = LibraryDeletion(items: locked, generation: generation, permanently: false)
        XCTAssertTrue(none.eligible.isEmpty)
        XCTAssertNil(none.confirmAction)
        XCTAssertFalse(none.matches(locked, session: generation))
        let permanent = LibraryDeletion(items: guarded, generation: generation, permanently: true)
        XCTAssertEqual(permanent.title, "Permanently Delete 1 of 2?")
        XCTAssertEqual(permanent.confirmAction, "Permanently Delete 1")
        XCTAssertFalse(permanent.matches(guarded, session: generation))
        _ = try await engine.setDeletionProtection(ids: [other.id], enabled: false)
        let trash = try await engine.updateMany(ids: [other.id], deleted: true)
        XCTAssertFalse(alert.matches(trash, session: generation))
        XCTAssertTrue(permanent.matches(trash, session: generation))
    }

    func testSevenOfTenKeepsThreeLocksAndAllowsACloudOnlyItem() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("mixed"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        var items = [VaultItem]()
        for i in 0..<10 {
            items = try await engine.add(data: Data([UInt8(i)]), name: "\(i).jpg", contentType: "public.jpeg")
        }
        let protected = Set(items.prefix(3).map(\.id))
        let cloudOnly = items[3].id
        _ = try await engine.setCloudLock(ids: [cloudOnly], enabled: true)
        let guarded = try await engine.setDeletionProtection(ids: protected, enabled: true)
        let generation = UUID()
        let review = LibraryDeletion(items: guarded, generation: generation, permanently: false)
        XCTAssertEqual(review.title, "Delete 7 of 10?")
        XCTAssertEqual(review.reviewAction, "Review 3 Locked")
        XCTAssertEqual(review.confirmAction, "Move 7 to Recently Deleted")
        XCTAssertEqual(Set(review.locked.map(\.id)), protected)
        let eligible = Set(review.eligible.map(\.id))
        XCTAssertTrue(eligible.contains(cloudOnly))
        XCTAssertTrue(review.matches(Array(guarded.reversed()), session: generation))
        let changed = try await engine.setDeletionProtection(ids: [guarded[0].id], enabled: false)
        XCTAssertFalse(review.matches(changed, session: generation))
        let original = try await engine.setDeletionProtection(ids: protected, enabled: true)
        XCTAssertTrue(review.matches(original, session: generation))
        let moved = try await engine.updateMany(ids: eligible, deleted: true)
        XCTAssertEqual(Set(moved.filter { $0.deletedAt == nil }.map(\.id)), protected)
        XCTAssertEqual(Set(moved.filter { $0.deletedAt != nil }.map(\.id)), eligible)
        XCTAssertFalse(review.matches(moved, session: generation))
        let restored = try await engine.updateMany(ids: eligible, deleted: false)
        let prefs = try await engine.cloudPreferences()
        XCTAssertEqual(restored.filter { $0.deletedAt == nil }.count, 10)
        for provider in CloudProvider.backupProviders {
            XCTAssertTrue(prefs[provider].blocked.contains(cloudOnly))
        }
    }

    func testReplacementRejectsWrongCodeAndDestinationInsideApp() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        let old = VaultCode.generateRecovery()
        _ = try await engine.create(password: old)
        let bytes = Data("unchanged original".utf8)
        let items = try await engine.add(data: bytes, name: "note.txt", contentType: "public.plain-text")
        let item = try XCTUnwrap(items.first)
        try await access.enroll(code: personalCode, credential: engine.credential())
        await engine.lock()
        let model = VaultModel(engine: engine, deviceAccess: access)
        let entered = await model.enter(code: personalCode)
        XCTAssertTrue(entered)
        for code in ["654321", VaultCode.starter, personalCode] {
            do {
                _ = try await model.replaceRecoveryKey(code: code, recovery: VaultCode.generateRecovery(),
                                                       in: BackupSelection(root))
                XCTFail("Must not publish a new header")
            } catch {}
            XCTAssertFalse(model.busy)
            XCTAssertTrue(model.unlocked)
            let copy = try await engine.contents(id: item.id)
            XCTAssertEqual(copy, bytes)
        }
        let reloaded = try await engine.unlock(password: old)
        XCTAssertEqual(reloaded, items)
        model.lock()
    }

    func testRetiredCodeCannotEnrollAndEmptyHoldCannotUnlock() async throws {
        let engine = VaultEngine(root: root.appendingPathComponent("library"))
        _ = try await engine.create(password: "disposable access recovery key")
        let key = try await engine.credential()
        try await access.enroll(code: personalCode, credential: key)
        do { try await access.enroll(code: VaultCode.starter, credential: key); XCTFail() } catch {}
        await engine.lock()
        let model = VaultModel(engine: engine, deviceAccess: access)
        let retired = await model.enter(code: VaultCode.starter)
        XCTAssertFalse(retired)
        let recovery = await model.enter(code: "")
        XCTAssertTrue(recovery)
        XCTAssertFalse(model.unlocked)
        let entered = await model.enter(code: personalCode)
        XCTAssertTrue(entered && model.unlocked)
        model.lock()
    }
}
