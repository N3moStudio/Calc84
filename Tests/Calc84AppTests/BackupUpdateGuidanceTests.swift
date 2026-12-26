import XCTest
import CalcCore
@testable import Calc84

final class BackupUpdateGuidanceTests: XCTestCase {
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
