import XCTest
import UIKit
import UniformTypeIdentifiers
@testable import Calc84

final class MediaDetailsPullTests: XCTestCase {
    func testUpwardDragCanRevealPhotoDetailsButStaysWithPDFScrolling() {
        let upward = CGPoint(x: 4, y: -200)
        XCTAssertTrue(MediaDetailsPull.shouldBegin(velocity: upward, contentType: UTType.jpeg.identifier))
        XCTAssertFalse(MediaDetailsPull.shouldBegin(velocity: upward, contentType: UTType.pdf.identifier))
    }

    func testReversingBeforeReleaseRetractsDetails() {
        let positions: [CGFloat] = [0, -32, -80, -32, -5, 0]
        let pull = positions.map { MediaDetailsPull(translation: CGPoint(x: 0, y: $0)) }
        XCTAssertEqual(pull[2].progress, 1)
        XCTAssertEqual(pull[1].progress, pull[3].progress)
        XCTAssertEqual(pull[5].progress, 0)
        XCTAssertFalse(pull[4].shouldOpen(onRelease: .zero))
        XCTAssertFalse(pull[2].shouldOpen(onRelease: CGPoint(x: 0, y: 350)))
        XCTAssertTrue(pull[2].shouldOpen(onRelease: .zero))
    }

    func testOnlyAnUpwardFlickCanOpenDetailsEarly() {
        let velocity = CGPoint(x: 0, y: -700)
        XCTAssertTrue(MediaDetailsPull(translation: CGPoint(x: 2, y: -32)).shouldOpen(onRelease: velocity))
        XCTAssertFalse(MediaDetailsPull(translation: CGPoint(x: 50, y: -32)).shouldOpen(onRelease: velocity))
        XCTAssertFalse(MediaDetailsPull(translation: CGPoint(x: 0, y: 32)).shouldOpen(onRelease: velocity))
    }

    func testDownwardPullIsReservedForRevealedMediaAndRequiresCommit() {
        let down = CGPoint(x: 2, y: 240)
        for type in [UTType.jpeg, .quickTimeMovie] {
            XCTAssertFalse(MediaDetailsPull.shouldBegin(velocity: down, contentType: type.identifier))
            XCTAssertTrue(MediaDetailsPull.shouldBegin(velocity: down, contentType: type.identifier, revealed: true))
            XCTAssertFalse(MediaDetailsPull.shouldBegin(velocity: CGPoint(x: 300, y: 210),
                                                        contentType: type.identifier, revealed: true))
            XCTAssertTrue(MediaDetailsPull.shouldBegin(velocity: CGPoint(x: 0, y: -200),
                                                       contentType: type.identifier, revealed: true))
        }
        XCTAssertFalse(MediaDetailsPull.shouldBegin(velocity: down, contentType: UTType.pdf.identifier, revealed: true))
        let committed = MediaDetailsPull(translation: CGPoint(x: 3, y: 110))
        XCTAssertTrue(committed.shouldDismiss(onRelease: .zero))
        XCTAssertFalse(committed.shouldOpen(onRelease: .zero))
        XCTAssertFalse(committed.shouldDismiss(onRelease: CGPoint(x: 0, y: -500)))
        let short = MediaDetailsPull(translation: CGPoint(x: 0, y: 32))
        XCTAssertFalse(short.shouldDismiss(onRelease: .zero))
        XCTAssertTrue(short.shouldDismiss(onRelease: CGPoint(x: 0, y: 700)))
        XCTAssertFalse(MediaDetailsPull(translation: CGPoint(x: 0, y: -110)).shouldDismiss(onRelease: .zero))
    }
}
