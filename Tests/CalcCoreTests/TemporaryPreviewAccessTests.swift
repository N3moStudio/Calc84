import Foundation
import XCTest
@testable import CalcCore

final class TemporaryPreviewAccessTests: XCTestCase {
    func testEitherClockEndsAccessAndRelaunchDoesNotRestoreIt() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let started = ContinuousClock.now
        let item = UUID(), session = UUID()
        for mode in [TemporaryPreviewAccess.Mode.skipPrompts, .showPreviews] {
            let access = try XCTUnwrap(TemporaryPreviewAccess(mode: mode, session: session,
                covered: [item], until: date.addingTimeInterval(300), now: date, instant: started))
            XCTAssertTrue(access.includes(item))
            XCTAssertFalse(access.includes(UUID()))
            XCTAssertEqual(access.mode, mode)
            XCTAssertFalse(access.active(in: UUID(), now: date, instant: started))
            XCTAssertTrue(access.active(in: session, now: date, instant: started.advanced(by: .seconds(299))))
            XCTAssertFalse(access.active(in: session, now: date.addingTimeInterval(300), instant: started))
            XCTAssertFalse(access.active(in: session, now: date.addingTimeInterval(-1000),
                                         instant: started.advanced(by: .seconds(300))))
        }
    }

    func testInvalidDatesAreNeverTreatedAsSessionApproval() throws {
        let session = UUID(), now = Date()
        for invalid in [now, now.addingTimeInterval(-1), Date(timeIntervalSince1970: .infinity),
                        Date(timeIntervalSince1970: .nan)] {
            XCTAssertNil(TemporaryPreviewAccess(mode: .showPreviews, session: session,
                          covered: [], until: invalid, now: now))
        }
        let access = try XCTUnwrap(TemporaryPreviewAccess(mode: .showPreviews, session: session,
                                   covered: [], until: nil))
        XCTAssertTrue(access.active(in: session, now: .distantFuture))
        XCTAssertFalse(access.active(in: UUID()))
        XCTAssertNil(access.deadline)
    }
}
