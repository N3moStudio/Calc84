import Foundation

/// A landscape screenshot can store a portrait raster plus a quarter-turn.
/// Check both axes at the device scale. A crop or a stale window must fail.
enum ReviewGeometry {
    static func scale(window: CGSize, pixels: CGSize, quarterTurn: Bool, wide: Bool) -> Int? {
        guard window.width > 0, window.height > 0,
              wide ? window.width > window.height : window.height > window.width else { return nil }
        let width = quarterTurn ? pixels.height : pixels.width
        let height = quarterTurn ? pixels.width : pixels.height
        return (1...3).first { scale in
            window.width * CGFloat(scale) == width && window.height * CGFloat(scale) == height
        }
    }
}

#if os(iOS)
import UIKit
import XCTest

extension Calc84UITests {
    func captureReviewScreen(_ state: String, measured: XCUIScreenshot? = nil) {
        let wide = state.hasSuffix("-wide")
        for attempt in 0..<5 {
            if attempt > 0 { Thread.sleep(forTimeInterval: 0.4) }
            guard app.state == .runningForeground else { break }
            if wide {
                let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
                guard !system.alerts.firstMatch.exists, !app.alerts.firstMatch.exists,
                      !app.keyboards.firstMatch.exists, !app.secureTextFields.firstMatch.exists,
                      !app.staticTexts["setup.newRecoveryKey"].exists,
                      app.buttons["Equals"].firstMatch.isHittable else { break }
            }
            // XCUIApplication can crop the landscape image to a stale portrait
            // rectangle and add black padding. Only use that API in portrait.
            let window = app.windows.firstMatch.frame
            let picture = measured ?? (wide ? XCUIScreen.main.screenshot() : app.screenshot())
            let image = picture.image
            guard let raw = image.cgImage else { break }
            let quarterTurn = image.imageOrientation == .left || image.imageOrientation == .right
            let pixels = CGSize(width: raw.width, height: raw.height)
            guard let scale = ReviewGeometry.scale(window: window.size, pixels: pixels,
                                                  quarterTurn: quarterTurn, wide: wide),
                  CGFloat(scale) == UIScreen.main.scale,
                  app.windows.firstMatch.frame == window, app.state == .runningForeground else {
                print("QA_RASTER \(raw.width)x\(raw.height) orientation=\(image.imageOrientation.rawValue) window=\(Int(window.width))x\(Int(window.height))")
                continue
            }
            let attachment: XCTAttachment
            if image.imageOrientation == .up {
                attachment = XCTAttachment(screenshot: picture)
            } else {
                guard quarterTurn && wide else { break }
                // Apply the recorded orientation once, pixel for pixel. Exporters
                // and image viewers disagree about orientation tags in PNGs.
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let size = CGSize(width: raw.height, height: raw.width)
                let oriented = UIImage(cgImage: raw, scale: 1, orientation: image.imageOrientation)
                let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    oriented.draw(at: .zero)
                }
                guard let output = upright.cgImage, upright.imageOrientation == .up,
                      output.width == raw.height, output.height == raw.width else { break }
                attachment = XCTAttachment(image: upright, quality: .original)
            }
            if wide {
                print("QA_RASTER \(raw.width)x\(raw.height) orientation=\(image.imageOrientation.rawValue) window=\(Int(window.width))x\(Int(window.height))")
            }
            print("QA_SCREEN \(state) \(Int(window.width)) \(Int(window.height)) \(scale)")
            attachment.name = "review-" + state
            attachment.lifetime = .keepAlways
            add(attachment)
            return
        }
        XCTFail("Missing full-size \(wide ? "landscape" : "portrait") capture for \(state)")
    }
}
#endif
