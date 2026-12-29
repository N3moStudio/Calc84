import XCTest
import SwiftUI
import UIKit
import CalcCore
@testable import Calc84

/// Only this test window is drawn. All items are synthetic and the view has no key fields.
@MainActor
final class BackupReviewLayoutTests: XCTestCase {
    private func picture(_ n: Int) -> Data {
        let size = CGSize(width: 100, height: 160)
        return UIGraphicsImageRenderer(size: size).pngData { context in
            let hue = CGFloat(n % 9) / 10
            UIColor(hue: hue, saturation: 0.48, brightness: 0.8, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.systemYellow.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 15, y: 30 + n, width: 28, height: 28))
            for layer in 0...2 {
                UIColor(hue: hue, saturation: 0.65, brightness: 0.50 - CGFloat(layer) * 0.12, alpha: 1).setFill()
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: 160))
                for column in 0...5 {
                    let offset: Int = (column * 19 + n * 7) % 25
                    let level: Int = 65 + layer * 19 + offset
                    path.addLine(to: CGPoint(x: CGFloat(column * 20), y: CGFloat(level)))
                }
                path.addLine(to: CGPoint(x: 100, y: 160))
                path.close(); path.fill()
            }
        }
    }

    private func loadedSample(in image: UIImage) -> Data? {
        // Sample every four points anywhere in the window. Each fixture has
        // a yellow sun, including the dimmed copies in duplicate groups.
        let width = Int(image.size.width / 4), height = Int(image.size.height / 4)
        guard let bitmap = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(bitmap, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        return withExtendedLifetime(context) {
            guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            var yellow = 0
            for x in 0..<width {
                var blank = 0
                for y in 0..<height {
                    let i = (y * width + x) * 4
                    let r = pixels[i], g = pixels[i + 1], b = pixels[i + 2]
                    if r > 235 && g > 165 && b < 180 { yellow += 1 }
                    // An unloaded light tile leaves a near-white strip much
                    // taller than a toolbar button. Reject partial loads too.
                    blank = min(r, g, b) > 242 ? blank + 1 : 0
                    if blank >= 16 { return nil }
                }
            }
            guard yellow > width * height / 200 else { return nil }
            return Data(bytes: pixels, count: width * height * 4)
        }
    }

    private func settled(_ sample: Data?, after previous: Data?) -> Bool {
        guard let sample, let previous, sample.count == previous.count else { return false }
        // Native glass can vary by a few channel levels while still.
        return zip(sample, previous).allSatisfy { abs(Int($0.0) - Int($0.1)) <= 4 }
    }

    func testReviewWithRealEncryptedThumbnailsAndDuplicateSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let batch = BackupBatch()
        let engine = VaultEngine(root: root.appendingPathComponent("current"))
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let images = (0..<16).map { picture($0) }
        for index in [1,12] {
            _ = try await engine.add(data: images[index], name: "local.png", contentType: "public.png")
        }
        for (number, values) in [[0,1,2,3,4,5,6,7],[0,8,9,10,11,12],[8,9,11,13,14,15]].enumerated() {
            let library = VaultRepository(root: root.appendingPathComponent("source\(number)"))
            let key = VaultCode.generateRecovery()
            try library.create(password: key)
            for index in values {
                let day = index < 5 ? 0 : 86400
                let item = try library.add(data: images[index], name: "sample\(index).png", contentType: "public.png",
                    details: .init(captured: Date(timeIntervalSince1970: Double(1781265600 - day - index))))
                if index == 3 { try library.update(id: item.id, favorite: true) }
            }
            let file = root.appendingPathComponent("Library-2026-06-\(13 + number)-120000-test.calc84backup")
            try library.exportBackup(to: file)
            let selection = BackupSelection(file)
            let review = BackupReviewModel()
            review.prepare(selection, key: key)
            for _ in 0..<1000 where review.working { try await Task.sleep(nanoseconds: 30_000_000) }
            let verified = try XCTUnwrap(review.takeVerified(file: selection))
            try await batch.append(verified, to: engine)
        }
        let plan = try XCTUnwrap(batch.plan)
        XCTAssertEqual(plan.incoming.count, 20)
        XCTAssertEqual(batch.selected.count, 14)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let vault = VaultModel(engine: engine)
        vault.items = plan.matches.flatMap(\.copies).filter(\.local).map(\.item)
        vault.unlocked = true
        let content = NavigationStack {
            BackupReviewGrid(batch: batch, plan: plan, engine: engine, add: {}, apply: { _ in }, cancel: {})
                .navigationTitle("Review Import").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") {} } }
        }.environmentObject(vault).modifier(AppearanceRoot())
        let host = UIHostingController(rootView: content)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil; batch.clear() }
        func scrollViews(_ view: UIView) -> [UIScrollView] {
            let here = (view as? UIScrollView).map { [$0] } ?? []
            return here + view.subviews.flatMap { scrollViews($0) }
        }
        for mode in ["default", "manual", "end"] {
            if mode == "manual" {
                batch.setSkipping(false)
                let pair = try XCTUnwrap(plan.matches.first { !$0.hasLocal && $0.copies.count == 2 })
                batch.toggle(try XCTUnwrap(pair.copies.last), in: pair)
                XCTAssertEqual(batch.selected.count, 15)
            }
            if mode == "end" {
                let grid = try XCTUnwrap(scrollViews(host.view).first {
                    $0.isScrollEnabled && $0.bounds.width > 250 && $0.contentSize.height > $0.bounds.height
                })
                // At ordinary sizes reserve the area occupied by the real
                // import bar. The last source label must scroll above it.
                let gridRect = grid.convert(grid.bounds, to: window)
                XCTAssertGreaterThan(window.bounds.maxY - gridRect.maxY - window.safeAreaInsets.bottom, 80)
                let bottom = grid.contentSize.height - grid.bounds.height + grid.adjustedContentInset.bottom
                grid.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                try await Task.sleep(for: .milliseconds(400))
                // Lazy rows can update the estimate as their thumbnails arrive.
                let end = grid.contentSize.height - grid.bounds.height + grid.adjustedContentInset.bottom
                grid.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                XCTAssertTrue(grid.contentOffset.y > 0)
                XCTAssertEqual(batch.selected.count, 15)
            }
            XCTAssertGreaterThan(window.bounds.width, 250)
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            var image: UIImage
            var ready: Bool
            var previousSample: Data?
            repeat {
                try await Task.sleep(for: .milliseconds(100))
                host.view.layoutIfNeeded()
                image = renderer.image { _ in
                    XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
                }
                // The native switch may still be sliding after the photos
                // arrive. Require two matching, fully loaded frames. Only
                // the original full-resolution capture leaves this test.
                let sample = loadedSample(in: image)
                ready = settled(sample, after: previousSample)
                previousSample = sample
            } while !ready && ContinuousClock.now < deadline
            let attachment = XCTAttachment(image: image)
            attachment.name = "review-backup-layout-" + mode
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertTrue(ready, "Backup grid and controls did not settle in \(mode)")
        }
    }
}
