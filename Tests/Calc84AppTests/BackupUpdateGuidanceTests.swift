import XCTest
import CalcCore
@testable import Calc84

final class BackupUpdateGuidanceTests: XCTestCase {
    func testProviderStatusCountsEachActiveOriginalOnce() throws {
        func item(locked: Bool = false) throws -> VaultItem {
            let fields: [String: Any] = ["id": UUID().uuidString, "name": "Sample.jpg", "contentType": "public.jpeg",
                                         "byteCount": 12, "added": 0, "deletionProtected": locked]
            return try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let chosen = try item(), unselected = try item(), blocked = try item()
        let locked = try item(locked: true), both = try item(locked: true)
        var deleted = try item(), thumbnail = try item(locked: true), pending = try item()
        deleted.deletedAt = Date()
        thumbnail.isThumbnail = true
        pending.pendingImport = true
        let items = [chosen, unselected, blocked, locked, both, deleted, thumbnail, pending]
        var policy = CloudBackupPolicy(selected: [chosen.id, locked.id], blocked: [blocked.id, both.id, deleted.id])
        let manual = BackupSelectionSummary(items: items, policy: policy)
        XCTAssertEqual(manual.eligible, [chosen.id])
        XCTAssertEqual(manual.neverUpload, 2)
        XCTAssertEqual(manual.photoLockOnly, 1)
        XCTAssertEqual(manual.unselected, 1)
        XCTAssertEqual(BackupSelectionSummary.Exclusion(locked, policy: policy), .photoLock)
        XCTAssertEqual(BackupSelectionSummary.Exclusion(both, policy: policy), .neverUpload)
        XCTAssertNil(BackupSelectionSummary.Exclusion(unselected, policy: policy))

        policy.mode = .automatic
        let automatic = BackupSelectionSummary(items: items, policy: policy)
        XCTAssertEqual(automatic.eligible, [chosen.id, unselected.id])
        XCTAssertEqual(automatic.neverUpload, 2)
        XCTAssertEqual(automatic.photoLockOnly, 1)
        XCTAssertEqual(automatic.unselected, 0)
        // Another provider can have different exclusions for the same locked photo.
        let other = BackupSelectionSummary(items: items, policy: CloudBackupPolicy(mode: .automatic))
        XCTAssertEqual(other.eligible, [chosen.id, unselected.id, blocked.id])
        XCTAssertEqual(other.neverUpload, 0)
        XCTAssertEqual(other.photoLockOnly, 2)
        XCTAssertEqual(other.unselected, 0)
    }

    func testGuidanceRequiresCurrentFilesCopyAndExactRecoveryEvidence() throws {
        let digest = String(repeating: "a", count: 64)
        let different = String(repeating: "b", count: 64)
        let verified = try JSONEncoder().encode([RecoveryCheck(source: "Files", snapshotID: digest, items: 1)])
        let unrelated = try JSONEncoder().encode([
            RecoveryCheck(source: "Files", snapshotID: different, items: 1),
            RecoveryCheck(source: "MEGA", snapshotID: digest, items: 1)
        ])

        XCTAssertEqual(BackupUpdateStep(currentFilesCopy: false, digest: digest, evidence: verified), .create)
        XCTAssertEqual(BackupUpdateStep(currentFilesCopy: true, digest: "", evidence: verified), .create)
        XCTAssertEqual(BackupUpdateStep(currentFilesCopy: true, digest: digest, evidence: Data()), .check)
        XCTAssertEqual(BackupUpdateStep(currentFilesCopy: true, digest: digest, evidence: unrelated), .check)
        XCTAssertEqual(BackupUpdateStep(currentFilesCopy: true, digest: digest, evidence: verified), .checked)
    }
}
