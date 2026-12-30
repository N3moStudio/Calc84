import XCTest
import UIKit
import UniformTypeIdentifiers
@testable import Calc84

final class MediaDetailsPullTests: XCTestCase {
    func testZoomAlignsCroppedGridToActualMediaAndIgnoresLetterbox() throws {
        let phone = CGRect(x: 0, y: 0, width: 400, height: 860)
        let cell = CGSize(width: 80, height: 80)
        let wide = try XCTUnwrap(MediaZoomAlignment.rect(media: CGSize(width: 1600, height: 900),
                                                         thumbnail: cell, in: phone))
        XCTAssertEqual(wide, CGRect(x: 87.5, y: 317.5, width: 225, height: 225))
        let tall = try XCTUnwrap(MediaZoomAlignment.rect(media: CGSize(width: 300, height: 600),
                                                         thumbnail: cell, in: phone))
        XCTAssertEqual(tall, CGRect(x: 0, y: 230, width: 400, height: 400))
        XCTAssertNil(MediaZoomAlignment.rect(media: .zero, thumbnail: cell, in: phone))
        XCTAssertNil(MediaZoomAlignment.rect(media: cell, thumbnail: .zero, in: phone))
        XCTAssertNil(MediaZoomAlignment.rect(media: cell, thumbnail: cell, in: .zero))
    }

    @MainActor
    func testInfoTracksAndRetractsWithoutLiftingForReduceMotion() {
        let drag = MediaDismissal()
        let short = CGPoint(x: 0, y: 22)
        for reduced in [false, true] {
            drag.drag(short, height: 956, reduceMotion: reduced)
            XCTAssertLessThan(drag.appearance.controls, 1)
            XCTAssertFalse(MediaDetailsPull(translation: short).shouldDismiss(onRelease: .zero))
            drag.reset(animated: !reduced)
            XCTAssertEqual(drag.appearance, MediaDragAppearance())
            XCTAssertFalse(drag.controlsHidden)
        }
        drag.pullInfo(CGPoint(x: 0, y: -96), height: 800, reduceMotion: false)
        XCTAssertEqual(drag.infoReveal, 0.5, accuracy: 0.001)
        drag.pullInfo(CGPoint(x: 0, y: -12), height: 800, reduceMotion: false)
        XCTAssertEqual(drag.infoReveal, 0.0625, accuracy: 0.001)
        drag.showInfo(false, reduceMotion: false)
        XCTAssertEqual(drag.infoReveal, 0)
        drag.pullInfo(CGPoint(x: 0, y: -120), height: 800, reduceMotion: true)
        XCTAssertEqual(drag.infoReveal, 0)
    }

    @MainActor
    func testViewerDateDistinguishesCaptureFromImport() {
        let taken = Date(timeIntervalSince1970: 1_310_000_000)
        let photo = MediaViewerDate(captured: taken)
        XCTAssertEqual(photo.captured, taken)
        XCTAssertEqual(photo.sourceLabel, "Date taken")
        let unknown = MediaViewerDate(captured: nil)
        XCTAssertNil(unknown.captured)
        XCTAssertEqual(unknown.sourceLabel, "Date taken unknown")
        let time = taken.formatted(date: .omitted, time: .shortened)
        XCTAssertEqual(MediaViewerDate.subtitle(for: taken, now: taken), "Today, " + time)
        for offset in [1, 5, 8] {
            let now = Calendar.current.date(byAdding: .day, value: offset, to: taken)!
            let expected = offset == 1 ? "Yesterday, " + time :
                offset == 5 ? taken.formatted(.dateTime.weekday(.wide)) + ", " + time :
                taken.formatted(date: .abbreviated, time: .shortened)
            XCTAssertEqual(MediaViewerDate.subtitle(for: taken, now: now), expected)
        }
    }

    func testSeekingWaitsForPlayableDuration() {
        for duration in [Double.nan, .infinity, -.infinity, -1, 0, .greatestFiniteMagnitude] {
            let loading = MediaPlaybackPosition(seconds: 32, duration: duration)
            XCTAssertEqual(loading.fraction, 0)
            XCTAssertNil(loading.seekTime(for: 0.75))
            XCTAssertFalse(loading.atEnd)
        }
    }

    func testVideoProgressSeeksAndReplaysWithinItemBounds() {
        let playing = MediaPlaybackPosition(seconds: 2.5, duration: 10)
        XCTAssertEqual(playing.fraction, 0.25)
        XCTAssertEqual(playing.seekTime(for: 0.75), 7.5)
        XCTAssertEqual(playing.seekTime(for: -1), 0)
        XCTAssertEqual(playing.seekTime(for: 1.2), 10)
        XCTAssertNil(playing.seekTime(for: .nan))
        XCTAssertFalse(playing.atEnd)
        XCTAssertTrue(MediaPlaybackPosition(seconds: 10, duration: 10).atEnd)
        XCTAssertEqual(MediaPlaybackPosition(seconds: 11, duration: 10).fraction, 1)
        XCTAssertEqual(MediaPlaybackPosition(seconds: -.infinity, duration: 10).fraction, 0)
    }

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

    func testOnlyOneRecognizerOwnsDownwardMotionAndRequiresCommit() {
        let down = CGPoint(x: 2, y: 240)
        for type in [UTType.jpeg, .quickTimeMovie] {
            XCTAssertFalse(MediaDetailsPull.shouldBegin(velocity: down, contentType: type.identifier))
            XCTAssertTrue(MediaDetailsPull.shouldBegin(velocity: down, contentType: type.identifier, directDismissal: true))
            XCTAssertFalse(MediaDetailsPull.shouldBegin(velocity: CGPoint(x: 300, y: 210),
                                                        contentType: type.identifier, directDismissal: true))
            XCTAssertTrue(MediaDetailsPull.shouldBegin(velocity: CGPoint(x: 0, y: -200),
                                                       contentType: type.identifier, directDismissal: true))
        }
        XCTAssertFalse(MediaDetailsPull.shouldBegin(velocity: down, contentType: UTType.pdf.identifier, directDismissal: true))
        let committed = MediaDetailsPull(translation: CGPoint(x: 3, y: 110))
        XCTAssertTrue(committed.shouldDismiss(onRelease: .zero))
        XCTAssertFalse(committed.shouldOpen(onRelease: .zero))
        XCTAssertFalse(committed.shouldDismiss(onRelease: CGPoint(x: 0, y: -500)))
        let short = MediaDetailsPull(translation: CGPoint(x: 0, y: 32))
        XCTAssertFalse(short.shouldDismiss(onRelease: .zero))
        XCTAssertTrue(short.shouldDismiss(onRelease: CGPoint(x: 0, y: 700)))
        XCTAssertFalse(MediaDetailsPull(translation: CGPoint(x: 0, y: -110)).shouldDismiss(onRelease: .zero))
    }

    func testDismissalTracksFingerAndReversesBeforeRelease() {
        let drags = [0, 36, 150, 36, 0].map {
            MediaDragAppearance.dragging(CGPoint(x: 6, y: $0), height: 850, reduceMotion: false)
        }
        XCTAssertEqual(drags.first, MediaDragAppearance())
        XCTAssertEqual(drags[1].offset, CGSize(width: 6, height: 36))
        XCTAssertEqual(drags[2].offset.height, 150)
        XCTAssertLessThan(drags[2].scale, drags[1].scale)
        XCTAssertLessThan(drags[2].controls, drags[1].controls)
        XCTAssertLessThan(drags[2].backdrop, drags[1].backdrop)
        XCTAssertEqual(drags[1], drags[3])
        XCTAssertEqual(drags.last, MediaDragAppearance())
        XCTAssertFalse(MediaDetailsPull(translation: .zero).shouldDismiss(onRelease: CGPoint(x: 0, y: 750)))
    }

    func testReducedMotionUsesOnlyFadingAndHorizontalMovementNeverDismisses() {
        let reduced = MediaDragAppearance.dragging(CGPoint(x: 8, y: 140), height: 393, reduceMotion: true)
        XCTAssertEqual(reduced.offset, .zero)
        XCTAssertEqual(reduced.scale, 1)
        XCTAssertLessThan(reduced.media, 1)
        XCTAssertLessThan(reduced.controls, 1)
        XCTAssertFalse(MediaDragAppearance.downward(.zero))
        XCTAssertFalse(MediaDragAppearance.downward(CGPoint(x: 0, y: -140)))
        XCTAssertFalse(MediaDragAppearance.downward(CGPoint(x: 210, y: 150)))
        XCTAssertTrue(MediaDragAppearance.downward(CGPoint(x: 10, y: 110)))
    }

    @MainActor
    func testTransportAndFilmstripExcludeDismissalUntilControlsAreHidden() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let footer = UIView(frame: CGRect(x: 0, y: 638, width: 390, height: 152))
        window.addSubview(footer)
        let interaction = MediaDismissal()
        interaction.footer = footer
        XCTAssertTrue(interaction.startsOnControls(CGPoint(x: 225, y: 661), in: window))
        XCTAssertTrue(interaction.startsOnControls(CGPoint(x: 96, y: 718), in: window))
        XCTAssertFalse(interaction.startsOnControls(CGPoint(x: 180, y: 360), in: window))
        interaction.controlsHidden = true
        XCTAssertFalse(interaction.startsOnControls(CGPoint(x: 225, y: 661), in: window))
        interaction.drag(CGPoint(x: 8, y: 124), height: 844, reduceMotion: false)
        interaction.reset(animated: false)
        XCTAssertEqual(interaction.appearance, MediaDragAppearance())
    }
}
