#if targetEnvironment(simulator)
import XCTest
import UIKit
import AVFoundation
import CoreVideo
import ImageIO
import UniformTypeIdentifiers
import CalcCore
@testable import Calc84

extension LibraryGalleryTests {
    /// Run only after the gallery windows are gone. Nothing
    /// enters Photos, the app inbox, the pasteboard or the host app's vault.
    func captureGalleryViewers(sheet: CGImage, scene: UIWindowScene, root: URL,
                               vault: VaultModel, ids: [Int: UUID]) async throws {
        let side = min(sheet.width, sheet.height) / 3
        let dog = try XCTUnwrap(sheet.cropping(to: CGRect(x: 2 * side + (side - 320) / 2,
            y: (side - 400) / 2, width: 320, height: 400)))
        let sunset = try XCTUnwrap(sheet.cropping(to: CGRect(x: side, y: side, width: side, height: side)))
        let jpeg = root.appendingPathComponent("Coast.jpg")
        let mov = root.appendingPathComponent("Sunset.mov")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(jpeg as CFURL,
            UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:06:12 15:24:35",
                "OffsetTimeOriginal" as CFString: "+00:00"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.77493, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 122.41942, kCGImagePropertyGPSLongitudeRef: "W"]
        ]
        CGImageDestinationAddImage(destination, dog, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return XCTFail("Gallery JPEG could not be written") }
        try await writeGalleryMovie(sunset, to: mov)

        @MainActor func store(_ url: URL, type: UTType, timestamp: String, city: String) async throws -> VaultItem {
            let metadata = await MediaBridge.metadata(url, type: type.identifier)
            let poster = await MediaBridge.thumbnail(url, type: type.identifier)
            let thumbnail = try XCTUnwrap(poster)
            vault.items = try await vault.engine.add(file: url, name: url.lastPathComponent,
                contentType: type.identifier, details: metadata, thumbnail: thumbnail)
            try FileManager.default.removeItem(at: url)
            let item = try XCTUnwrap(vault.items.first { $0.visible && $0.name == url.lastPathComponent })
            let expected = try XCTUnwrap(ISO8601DateFormatter().date(from: timestamp))
            XCTAssertEqual(try XCTUnwrap(item.captured).timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.01)
            XCTAssertEqual(OfflineCityLookup.nearby(latitude: item.latitude, longitude: item.longitude), city)
            let saved = try await vault.engine.contents(id: XCTUnwrap(item.thumbnailID))
            XCTAssertTrue(saved == thumbnail, "Gallery poster did not survive encrypted storage")
            return item
        }
        let photo = try await store(jpeg, type: .jpeg, timestamp: "2026-06-12T15:24:35Z", city: "San Francisco, CA")
        let movie = try await store(mov, type: .quickTimeMovie, timestamp: "2026-06-13T20:18:30Z", city: "Hershey, PA")
        let byID = Dictionary(uniqueKeysWithValues: vault.items.filter(\.visible).map { ($0.id, $0) })
        func tile(_ index: Int) throws -> VaultItem { try XCTUnwrap(byID[XCTUnwrap(ids[index])]) }
        let hidden = try tile(1)
        let pages = try [tile(18), tile(16), tile(8), tile(5), tile(3), photo, hidden, movie,
                         tile(7), tile(6), tile(0), tile(12), tile(23)]
        guard pages.filter(\.isPreviewHidden).map(\.id) == [hidden.id] else {
            return XCTFail("Gallery needs one covered neighbor")
        }
        try await captureViewer(photo, pages: pages, hidden: hidden, vault: vault, scene: scene,
                                name: "review-gallery-photo")
        try await captureViewer(movie, pages: pages, hidden: hidden, vault: vault, scene: scene,
                                name: "review-gallery-video")
    }

    private func captureViewer(_ item: VaultItem, pages: [VaultItem], hidden: VaultItem, vault: VaultModel,
                               scene: UIWindowScene, name: String) async throws {
        let bytes = try await vault.engine.contents(id: XCTUnwrap(item.thumbnailID))
        let poster = try XCTUnwrap(UIImage(data: bytes))
        let session = vault.generation
        var tearingDown = false
        let host = MediaViewerController(items: pages, initial: item.id, vault: vault, initialThumbnail: poster,
            sourceView: { _, _ in nil }, closed: { _ in
                if !tearingDown { XCTFail("Unexpected viewer dismissal") }
            })
        let asset = host.previews.asset(for: item)
        let covered = host.previews.asset(for: hidden)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        window.traitOverrides.preferredContentSizeCategory = .large
        window.rootViewController = host
        window.isHidden = false
        defer {
            tearingDown = true
            window.isHidden = true
            host.previews.clear()
            window.rootViewController = nil
            XCTAssertNil(asset.player)
            XCTAssertNil(asset.url)
        }

        // The known covered neighbor must sit one 44-point step away from
        // center, inside the filmstrip. Exclude offscreen pages and large covers.
        func coveredNeighbor(in view: UIView) -> CGRect? {
            guard !view.isHidden, view.alpha > 0.01 else { return nil }
            if view is HiddenCoverView, view.isOpaque, view.window === window {
                let frame = view.convert(view.bounds, to: window)
                if (30...44).contains(frame.height), frame.midY > window.bounds.midY,
                   frame.maxY < window.bounds.maxY, abs(abs(frame.midX - window.bounds.midX) - 44) < 3 {
                    return frame
                }
            }
            for child in view.subviews {
                if let frame = coveredNeighbor(in: child) { return frame }
            }
            return nil
        }
        func ready() -> Bool {
            guard vault.unlocked, vault.generation == session, !vault.busy, vault.previewAccess == nil,
                  host.view.window === window, host.presentedViewController == nil,
                  window.bounds.height > window.bounds.width, host.currentID == item.id,
                  host.previews.activeID == item.id, !host.previews.isRevealing,
                  asset.operation == nil, asset.image != nil, asset.url != nil, asset.error == nil,
                  !covered.revealed, covered.image == nil, covered.url == nil, covered.player == nil,
                  coveredNeighbor(in: host.view) != nil else { return false }
            guard item.isVideoPreview else { return asset.player == nil }
            guard let player = asset.player, let video = player.currentItem else { return false }
            return player.timeControlStatus == .paused && video.status == .readyToPlay &&
                abs(video.duration.seconds - 3) < 0.1
        }
        // An AVPlayer can become ready before the strip has loaded. Verify
        // the actual frame we attach, including both partially visible edges.
        let selected = try XCTUnwrap(pages.firstIndex { $0.id == item.id })
        let hiddenIndex = try XCTUnwrap(pages.firstIndex { $0.id == hidden.id })
        var stable = 0
        var settled: UIImage?
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        repeat {
            try await Task.sleep(for: .milliseconds(125))
            window.layoutIfNeeded()
            stable = ready() ? stable + 1 : 0
            guard stable >= 4, let cover = coveredNeighbor(in: host.view) else { continue }
            var drawn = false
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                drawn = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            guard ready(), drawn, let raster = image.cgImage,
                  CGFloat(raster.width) == window.bounds.width * window.screen.scale,
                  CGFloat(raster.height) == window.bounds.height * window.screen.scale,
                  hasColorInMediaArea(raster),
                  filmstripReady(raster, scale: image.scale, midY: cover.midY,
                                 selected: selected, hidden: hiddenIndex) else { continue }
            settled = image
            break
        } while ContinuousClock.now < deadline
        let png = try XCTUnwrap(settled?.pngData(), "Unsettled media, strip or covered neighbor in \(name)")
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        // Seek the exact player owned by the page after capturing its paused
        // opening frame. Never inject a replacement image into the viewer.
        if item.isVideoPreview {
            let player = try XCTUnwrap(asset.player)
            let duration = try XCTUnwrap(item.duration)
            let position = MediaPlaybackPosition(seconds: player.currentTime().seconds, duration: duration)
            XCTAssertEqual(position.fraction, 0, accuracy: 0.01)
            let target = try XCTUnwrap(position.seekTime(for: 0.5))
            let moved = await player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                          toleranceBefore: .zero, toleranceAfter: .zero)
            XCTAssertTrue(moved)
            XCTAssertEqual(player.currentTime().seconds, 1.5, accuracy: 0.12)
            XCTAssertEqual(player.timeControlStatus, .paused)
            let initialMute = player.isMuted
            player.isMuted.toggle()
            XCTAssertNotEqual(player.isMuted, initialMute)
            player.isMuted = initialMute
            XCTAssertTrue(asset.player === player)
        }
    }

    /// Excludes the filmstrip and all controls. A missing AVPlayerLayer or
    /// blank page must fail instead of producing a black screenshot.
    private func hasColorInMediaArea(_ image: CGImage) -> Bool {
        let region = CGRect(x: image.width / 4, y: image.height / 3,
                            width: image.width / 2, height: image.height / 3)
        return (coloredSamples(image, in: region) ?? 0) >= 24
    }

    /// Only this known 440-point fixture has ten colorful thumbnails and
    /// one monochrome cover. Real photos may of course be black and white.
    private func filmstripReady(_ image: CGImage, scale: CGFloat, midY: CGFloat,
                                selected: Int, hidden: Int) -> Bool {
        let width = CGFloat(image.width) / scale
        guard width >= 132, abs(selected - hidden) == 1 else { return false }
        for offset in -5...5 {
            let center = width / 2 + CGFloat(offset) * 44
            let left = max(0, center - 18), right = min(width, center + 18)
            if right - left < 8 { continue }
            let region = CGRect(x: left * scale, y: (midY - 12) * scale,
                                width: (right - left) * scale, height: 24 * scale)
            guard let colored = coloredSamples(image, in: region) else { return false }
            if selected + offset == hidden {
                if colored != 0 { return false }
            } else if colored < 4 { return false }
        }
        return true
    }

    private func coloredSamples(_ image: CGImage, in region: CGRect) -> Int? {
        guard let crop = image.cropping(to: region),
              let context = CGContext(data: nil, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 48,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 12, height: 12))
        return stride(from: 0, to: 12 * 48, by: 4).filter { i in
            let r = pixels[i], g = pixels[i + 1], b = pixels[i + 2]
            return max(r, g, b) - min(r, g, b) > 20
        }.count
    }

    /// A three-second, silent pan across the bundled test sunset.
    private func writeGalleryMovie(_ image: CGImage, to url: URL) async throws {
        let width = 320, height = 400
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let date = AVMutableMetadataItem(), gps = AVMutableMetadataItem()
        date.identifier = .quickTimeMetadataCreationDate
        date.value = "2026-06-13T20:18:30Z" as NSString
        gps.identifier = .quickTimeMetadataLocationISO6709
        gps.value = "+40.28592-076.65025/" as NSString
        date.dataType = kCMMetadataBaseDataType_UTF8 as String
        gps.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [date, gps]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        let pool: CVPixelBufferPool = try XCTUnwrap(adapter.pixelBufferPool)
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        for frame in 0..<24 {
            while !input.isReadyForMoreMediaData, writer.status == .writing, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            var raw: CVPixelBuffer?
            guard input.isReadyForMoreMediaData,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &raw) == kCVReturnSuccess, let pixel = raw,
                  CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
            do {
                defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
                let context = try XCTUnwrap(CGContext(data: XCTUnwrap(CVPixelBufferGetBaseAddress(pixel)),
                    width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue))
                let rect = CGRect(x: 3 + frame * 4, y: 8, width: width, height: height)
                let crop = try XCTUnwrap(image.cropping(to: rect))
                context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            guard adapter.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 8)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        writer.endSession(atSourceTime: CMTime(value: 3, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
#endif
