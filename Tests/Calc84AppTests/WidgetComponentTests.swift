import XCTest
import UIKit
import SwiftUI
@testable import Calc84

/// Native simulator renders of the production views. No wallpaper, imitation
/// Dynamic Island or Lock Screen. The system's presentation needs a phone.
@MainActor
final class WidgetComponentTests: XCTestCase {
    // Never accept a resource lookup alone. An Image can reserve space
    // without drawing the PNG. Read the produced pixels in each mark slot.
    private func pixels(_ image: CGImage, rect: CGRect, scale: CGFloat) throws -> Data {
        let area = rect.applying(.init(scaleX: scale, y: scale)).integral
        let crop = try XCTUnwrap(image.cropping(to: area))
        let context = try XCTUnwrap(CGContext(data: nil, width: crop.width, height: crop.height,
            bitsPerComponent: 8, bytesPerRow: crop.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(crop, in: CGRect(x: 0, y: 0, width: CGFloat(crop.width), height: CGFloat(crop.height)))
        let bytes = Data(bytes: try XCTUnwrap(context.data), count: crop.width * crop.height * 4)
        let ink = stride(from: 0, to: bytes.count, by: 4).filter { i in
            max(bytes[i], bytes[i + 1], bytes[i + 2]) > 64
        }
        XCTAssertGreaterThan(ink.count, crop.width * crop.height / 25, "Missing activity ink in the expected bounds")
        return bytes
    }

    func testEveryMarkWithEmptyCompletedAndLongAnswers() throws {
        typealias State = CalculatorAttributes.ContentState
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("CalculatorActivity.appex")))
        let short = State.Calculation(equation: "128 + 36", answer: "164")
        // Eligible completed math whose answer will not fit the compact slot.
        let long = try XCTUnwrap(CalculatorActivity.approved(
            .init(expression: "1÷32", result: "0.03125", degrees: true, scientific: false), sharing: true))
        let states: [(String, State.Calculation?)] = [("empty", nil), ("answer", short), ("long", long)]
        let names = ["division", "folded", "keys", "equals", "bars", "split", "classic"]
        XCTAssertEqual(names.count, HomeIcon.allCases.count)
        var seen = [String: Set<Data>]()
        for (name, icon) in zip(names, HomeIcon.allCases) {
            XCTAssertNotNil(UIImage(named: icon.rawValue, in: widget, compatibleWith: nil))
            for (kind, math) in states {
                let state = State(mark: icon.rawValue, calculation: math)
                XCTAssertEqual(state.compact, kind == "answer" ? "164" : nil)
                // Exercise the same full line and the individual compact/minimal
                // components at their actual point sizes on a black test surface.
                let content = VStack(spacing: 0) {
                    ActivityLine(state: state, bundle: widget, lockScreen: true).padding(.vertical, 16)
                    ActivityLine(state: state, bundle: widget).frame(width: 332).padding(.bottom, 6)
                    HStack(spacing: 8) {
                        ActivityMark(state: state, bundle: widget).frame(width: 17, height: 17)
                        CompactActivityResult(state: state)
                        Spacer()
                        ActivityMark(state: state, bundle: widget).frame(width: 17, height: 17)
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }.frame(width: 396).foregroundStyle(.white).background(Color.black)
                    .environment(\.colorScheme, .dark).environment(\.dynamicTypeSize, .large)
                let renderer = ImageRenderer(content: content)
                renderer.scale = UIScreen.main.scale
                let image = try XCTUnwrap(renderer.uiImage)
                let pixels = try XCTUnwrap(image.cgImage)
                XCTAssertEqual(pixels.width, Int(396 * renderer.scale))
                XCTAssertGreaterThan(pixels.height, Int(120 * renderer.scale))
                let attachment = XCTAttachment(image: image, quality: .original)
                attachment.name = "review-activity-" + name + "-" + kind
                attachment.lifetime = .keepAlways
                add(attachment)
                let height = image.size.height
                XCTAssertGreaterThan(height, 160)
                if kind == "answer" {
                    // At the regular Lock Screen width, the short equation
                    // extends at least 125 pt beyond its 64 pt left edge.
                    // A line compressed to 70% ends before this window.
                    _ = try self.pixels(pixels, rect: CGRect(x: 189, y: 43, width: 17, height: 32),
                                        scale: renderer.scale)
                }
                let slots = [
                    CGRect(x: 20, y: 18, width: 28, height: 56),
                    CGRect(x: 46, y: 92, width: 28, height: height - 130),
                    CGRect(x: 14, y: height - 25, width: 17, height: 17),
                    CGRect(x: 365, y: height - 25, width: 17, height: 17)
                ]
                for (slot, rect) in slots.enumerated() {
                    let data = try self.pixels(pixels, rect: rect, scale: renderer.scale)
                    let key = kind + String(slot)
                    XCTAssertTrue(seen[key, default: []].insert(data).inserted, "Repeated mark in " + key)
                }
            }
        }
        for (kind, math) in [("empty", Optional<State.Calculation>.none), ("long", Optional(long))] {
            let state = State(mark: HomeIcon.division.rawValue, calculation: math)
            let line = ActivityLine(state: state, bundle: widget).frame(width: 332)
                .padding(.vertical, 16).background(Color.black).environment(\.colorScheme, .dark)
            let large = ImageRenderer(content: line.environment(\.dynamicTypeSize, .accessibility2))
            let regular = ImageRenderer(content: line.environment(\.dynamicTypeSize, .large))
            large.scale = UIScreen.main.scale
            let image = try XCTUnwrap(large.uiImage)
            let normal = try XCTUnwrap(regular.uiImage)
            XCTAssertGreaterThan(image.size.height, normal.size.height)
            let attachment = XCTAttachment(image: image, quality: .original)
            attachment.name = "review-activity-type-" + kind
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
