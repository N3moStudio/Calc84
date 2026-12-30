#if os(iOS)
import SwiftUI
import AVFoundation
import Combine
import Photos
import ImageIO
import UniformTypeIdentifiers
import CalcCore

/// Resolve orientation, limit pixel count and finish decoding before exposing
/// a UIImage to a view. The caller still rechecks session and item ownership.
enum MediaPreviewDecoder {
    enum Source: Sendable { case data(Data), file(URL) }
    enum Size: Int, Sendable {
        case filmstrip = 132   // 44 points at 3x
        case album = 300
        case grid = 420
        case full = 2_048
    }

    static func decode(_ input: Source, size: Size, priority: TaskPriority = .utility) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let worker = Task.detached(priority: priority) { () -> UIImage? in
            guard !Task.isCancelled else { return nil }
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            let source: CGImageSource?
            switch input {
            case .data(let data): source = CGImageSourceCreateWithData(data as CFData, options)
            case .file(let url): source = CGImageSourceCreateWithURL(url as CFURL, options)
            }
            guard let source, !Task.isCancelled,
                  let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: size.rawValue,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary), !Task.isCancelled else { return nil }
            return UIImage(cgImage: pixels)
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }
}

struct RevealVisit: Equatable {
    let itemID: UUID
    let generation: UUID
}

/// Only the current page and its immediate neighbors may retain decoded media.
@MainActor
final class MediaPreviewStore: ObservableObject {
    @Published var activeID: UUID?
    @Published var zoomedID: UUID?
    private var assets: [UUID: MediaPreviewAsset] = [:]
    private var prefetch: Task<Void, Never>?
    private var unlocked: AnyCancellable?
    private var visibility: AnyCancellable?
    private var previewAccess: AnyCancellable?
    private weak var gridImages: NSCache<NSUUID, UIImage>?
    private weak var owner: VaultModel?
    private var session: UUID?

    var isRevealing: Bool { activeID.flatMap { assets[$0] }?.revealed == true }

    private func bind(to vault: VaultModel) {
        if session != nil && (owner !== vault || session != vault.generation) { clear() }
        owner = vault
        session = vault.generation
    }

    /// Borrow the grid's bounded cache. Don't decrypt and decode the same row
    /// again behind an opening video. No full-size or private image goes in it.
    func useGridThumbnails(_ images: NSCache<NSUUID, UIImage>, in vault: VaultModel) {
        bind(to: vault)
        gridImages = images
    }

    func cachedThumbnail(for item: VaultItem, in vault: VaultModel) -> UIImage? {
        guard !item.isPreviewHidden, owner === vault, let session,
              vault.permitsOverview(item.id, generation: session) else { return nil }
        if let asset = assets[item.id], !asset.item.isPreviewHidden, let preview = asset.thumbnailImage {
            return preview
        }
        return gridImages?.object(forKey: item.id as NSUUID)
    }

    func image(for id: UUID) -> UIImage? {
        guard let asset = assets[id], !asset.item.isPreviewHidden else { return nil }
        return asset.thumbnailImage ?? asset.image
    }

    func asset(for item: VaultItem) -> MediaPreviewAsset {
        if let existing = assets[item.id] {
            if existing.item.isPreviewHidden == item.isPreviewHidden { return existing }
            existing.dispose()
        }
        let value = MediaPreviewAsset(item: item); assets[item.id] = value; return value
    }
    func focus(_ position: Int, items: [VaultItem], vault: VaultModel, approved: RevealVisit? = nil,
               initialThumbnail: UIImage? = nil) {
        guard items.indices.contains(position), let selected = vault.visibleItem(items[position].id)
        else { clear(); return }
        let access = selected.isPreviewHidden && vault.permitsHiddenVisit(selected.id, generation: vault.generation)
            ? vault.previewAccess?.id : nil
        guard !selected.isPreviewHidden || access != nil ||
              approved == RevealVisit(itemID: selected.id, generation: vault.generation) else { clear(); return }
        bind(to: vault)
        // SwiftUI sheets do not have the grid's UIKit presentation controller.
        // Tear down their media on the same turn as a lock or a visibility edit.
        unlocked = vault.$unlocked.dropFirst().sink { [weak self] allowed in
            if !allowed { self?.clear() }
        }
        previewAccess = vault.$previewAccess.dropFirst().sink { [weak self] next in
            guard let self else { return }
            for (id, asset) in self.assets {
                guard let access = asset.accessID, access != next?.id else { continue }
                if id == self.activeID { self.clear(); return }
                asset.dispose()
            }
        }
        visibility = vault.$items.dropFirst().sink { [weak self] updated in
            guard let self else { return }
            for (id, asset) in self.assets {
                let next = updated.first { $0.id == id && $0.visible }
                guard next?.isPreviewHidden != asset.item.isPreviewHidden else { continue }
                if id == self.activeID { self.clear(); return }
                asset.dispose()
            }
        }
        prefetch?.cancel(); zoomedID = nil; activeID = items[position].id
        let generation = vault.generation
        let indices = [position, position + 1, position - 1].filter { items.indices.contains($0) }
        let keep = Set(indices.map { items[$0].id })
        for id in Array(assets.keys) {
            if !keep.contains(id) { assets.removeValue(forKey: id)?.dispose() }
            else if id != activeID {
                if let asset = assets[id], asset.item.isPreviewHidden || asset.item.byteCount > 32 * 1024 * 1024 { asset.dispose() }
                else { assets[id]?.stopPlayer(); assets[id]?.cancelLoading() }
            }
        }
        let current = asset(for: selected)
        current.load(vault: vault, full: true, revealed: selected.isPreviewHidden,
                     accessID: access, initialThumbnail: initialThumbnail ?? cachedThumbnail(for: selected, in: vault))
        // Immediate lightweight placeholders; do not decrypt large neighboring videos.
        for index in indices.dropFirst() where vault.permitsThumbnail(items[index].id, generation: generation) {
            guard let neighbor = vault.visibleItem(items[index].id) else { continue }
            asset(for: neighbor).load(vault: vault, full: false,
                                       accessID: neighbor.isPreviewHidden ? vault.previewAccess?.id : nil,
                                       initialThumbnail: cachedThumbnail(for: neighbor, in: vault))
        }
        prefetch = Task { [weak self] in
            await current.operation?.value
            do { try await Task.sleep(for: .milliseconds(150)); try Task.checkCancellation() }
            catch { return }
            guard let self, self.activeID == items[position].id, vault.unlocked, generation == vault.generation else { return }
            for index in indices.dropFirst() {
                guard LibraryEfficiency.allowsOptionalWork(active: UIApplication.shared.applicationState == .active,
                    lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
                    thermallyLimited: ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical)
                else { return }
                guard let item = vault.visibleItem(items[index].id) else { continue }
                // Bound speculative disk work and decoded memory. Live Photo motion and
                // large/video originals are prepared only when they become current.
                guard !item.isPreviewHidden, item.byteCount <= 16 * 1024 * 1024, item.companionID == nil,
                      UTType(item.contentType)?.conforms(to: .image) == true else { continue }
                guard !Task.isCancelled, vault.permitsOverview(item.id, generation: generation),
                      self.activeID == items[position].id else { return }
                let asset = self.asset(for: item); asset.load(vault: vault, full: true)
                await asset.operation?.value
            }
        }
    }
    func clear() {
        unlocked = nil; visibility = nil; previewAccess = nil
        gridImages = nil; owner = nil; session = nil
        prefetch?.cancel(); prefetch = nil; activeID = nil; zoomedID = nil
        for asset in assets.values { asset.dispose() }; assets.removeAll()
    }
    func trimToCurrent() {
        prefetch?.cancel(); prefetch = nil
        for (id, asset) in assets where id != activeID { asset.dispose() }
    }
}

@MainActor
final class MediaPreviewAsset: ObservableObject {
    let item: VaultItem
    @Published private(set) var revealed = false
    @Published private(set) var image: UIImage?
    private(set) var thumbnailImage: UIImage?
    private(set) var accessID: UUID?
    private weak var accessSource: VaultModel?
    var grantedThumbnail: UIImage? {
        guard item.isPreviewHidden, let accessID, let vault = accessSource,
              vault.previewAccess?.id == accessID,
              vault.permitsThumbnail(item.id, generation: vault.generation) else { return nil }
        return thumbnailImage
    }
    @Published private(set) var livePhoto: PHLivePhoto?
    @Published private(set) var player: AVPlayer?
    @Published private(set) var url: URL?
    @Published private(set) var error: String?
    @Published private(set) var motionError: String?
    private(set) var operation: Task<Void, Never>?
    private var operationID = UUID()
    private var loadingFull = false
    private var companion: URL?
    init(item: VaultItem) { self.item = item }

    func preparePlayer() {
        guard player == nil, let url, item.isVideoPreview, !item.isPreviewHidden || revealed else { return }
        let prepared = AVPlayer(url: url)
        if item.isPreviewHidden { prepared.allowsExternalPlayback = false }
        player = prepared
    }
    func stopPlayer() {
        guard let player else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
        self.player = nil
    }
    func cancelLoading() {
        operationID = UUID(); operation?.cancel(); operation = nil; loadingFull = false
    }
    func dispose() {
        accessID = nil; accessSource = nil
        stopPlayer(); cancelLoading(); revealed = false; image = nil; thumbnailImage = nil; livePhoto = nil; error = nil; motionError = nil
        if let url { try? FileManager.default.removeItem(at: url) }; url = nil
        if let companion { try? FileManager.default.removeItem(at: companion) }; companion = nil
    }
    func load(vault: VaultModel, full: Bool, revealed: Bool = false,
              accessID: UUID? = nil, initialThumbnail: UIImage? = nil) {
        let permitted = vault.permitsThumbnail(item.id, generation: vault.generation)
        guard vault.unlocked, !item.isPreviewHidden || revealed || (!full && permitted && accessID != nil),
              vault.visibleItem(item.id)?.isPreviewHidden == item.isPreviewHidden else { return }
        if let accessID {
            guard vault.previewAccess?.id == accessID, vault.permitsHiddenVisit(item.id, generation: vault.generation) else { return }
        }
        self.accessID = accessID; accessSource = accessID != nil ? vault : nil
        self.revealed = revealed
        if permitted, let initialThumbnail, image == nil {
            thumbnailImage = initialThumbnail; image = initialThumbnail
        }
        let needsMotion = item.companionID != nil && livePhoto == nil && motionError == nil
        guard full ? (url == nil || needsMotion) : image == nil else { return }
        if operation != nil && (loadingFull || !full) { return }
        cancelLoading(); error = nil; loadingFull = full
        let request = UUID(); operationID = request
        let generation = vault.generation
        operation = Task {
            defer { if operationID == request { operation = nil; loadingFull = false } }
            var created: URL?
            var retained = false
            defer { if !retained, let created { try? FileManager.default.removeItem(at: created) } }
            do {
                try valid(vault, generation, request)
                if image == nil, let id = item.thumbnailID {
                    if let data = try? await vault.engine.contents(id: id) {
                        try valid(vault, generation, request)
                        let thumbnail = await MediaPreviewDecoder.decode(.data(data), size: .grid, priority: .userInitiated)
                        try valid(vault, generation, request); thumbnailImage = thumbnail; image = thumbnail
                    }
                    try valid(vault, generation, request)
                }
                guard full else { return }
                let source: URL
                if let existing = url { source = existing; retained = true }
                else {
                    source = try TemporaryFiles.fresh(extension: UTType(item.contentType)?.preferredFilenameExtension ?? "bin")
                    created = source
                    try StoragePreflight.require(bytes: Int64(item.byteCount))
                    try await vault.engine.materialize(id: item.id, to: source)
                }
                try valid(vault, generation, request)
                if !retained, UTType(item.contentType)?.conforms(to: .image) == true {
                    let decoded = await MediaPreviewDecoder.decode(.file(source), size: .full, priority: .userInitiated)
                    try valid(vault, generation, request); image = decoded ?? image
                }
                url = source; retained = true
                if let id = item.companionID {
                    let pair = try TemporaryFiles.fresh(extension: "mov")
                    var keepPair = false
                    defer { if !keepPair { try? FileManager.default.removeItem(at: pair) } }
                    do {
                        try await vault.engine.materialize(id: id, to: pair)
                        try valid(vault, generation, request)
                        let photo = try await LivePhotoLoader.load([source, pair])
                        try valid(vault, generation, request)
                        companion = pair; livePhoto = photo; keepPair = true
                    } catch {
                        if (try? valid(vault, generation, request)) != nil {
                            motionError = "Motion preview unavailable. Both originals remain available for export."
                        }
                    }
                }
            } catch {
                if (try? valid(vault, generation, request)) != nil { self.error = error.localizedDescription }
            }
        }
    }
    private func valid(_ vault: VaultModel, _ generation: UUID, _ request: UUID) throws {
        try Task.checkCancellation()
        if let accessID {
            guard vault.previewAccess?.id == accessID, vault.permitsHiddenVisit(item.id, generation: generation),
                  revealed || vault.permitsThumbnail(item.id, generation: generation) else { throw CancellationError() }
        }
        guard vault.unlocked, generation == vault.generation, operationID == request,
              !item.isPreviewHidden || revealed || accessID != nil,
              vault.visibleItem(item.id)?.isPreviewHidden == item.isPreviewHidden else { throw CancellationError() }
    }
}
#endif
