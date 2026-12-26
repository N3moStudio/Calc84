import XCTest
import SwiftUI
import UIKit
@testable import Calc84

/// Draw the real consent screen in its own simulator window. The view has no
/// vault, asset, playback item, recovery key or user data to capture.
@MainActor
final class ConsentLayoutTests: XCTestCase {
    func testPhotoAndVideoConsentAtReadingAndAccessibilitySizes() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil }
        for video in [false, true] {
            for large in [false, true] {
                let content = RevealPrompt(video: video, accept: { _ in XCTFail("Layout must never accept") },
                                           cancel: { XCTFail("Unexpected dismissal") })
                    .environment(\.dynamicTypeSize, large ? .accessibility5 : .large)
                let host = UIHostingController(rootView: content)
                window.rootViewController = host
                window.isHidden = false
                try await Task.sleep(nanoseconds: 600_000_000)
                host.view.layoutIfNeeded()
                let kind = video ? "video" : "photo"
                let label = "review-consent-" + kind + (large ? "-accessibility" : "-standard")
                func record(_ title: String) throws {
                    let frame = window.bounds
                    let shot = UIGraphicsImageRenderer(bounds: frame).image { _ in
                        XCTAssertTrue(window.drawHierarchy(in: frame, afterScreenUpdates: true))
                    }
                    XCTAssertEqual(shot.size, frame.size)
                    XCTAssertEqual(shot.scale, window.screen.scale)
                    let attachment = XCTAttachment(image: shot, quality: .original)
                    attachment.name = title
                    attachment.lifetime = .keepAlways
                    add(attachment)
                }
                try record(label)
            }
        }
    }
}
