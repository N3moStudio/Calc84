#if os(iOS)
import SwiftUI
import Vision
import ImageIO
import UniformTypeIdentifiers
import CalcCore

/// Vision and decoding run off the main actor; only a bounded image is decoded.
private actor TextRecognitionWorker {
    func recognize(_ url: URL) throws -> String {
        try Task.checkCancellation()
        return try autoreleasepool {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 2400,
                    kCGImageSourceShouldCacheImmediately: true
                  ] as CFDictionary) else { throw WallpaperError.invalid }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            try VNImageRequestHandler(cgImage: image).perform([request])
            try Task.checkCancellation()
            return PrivateSearchIndex.bounded((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n"))
        }
    }
}

@MainActor
final class LibraryTextSearch: ObservableObject {
    @Published private(set) var index = PrivateSearchIndex()
    @Published private(set) var running = false
    @Published private(set) var status = "Text search is off. Names, albums, and tags still work."
    @Published private(set) var error: String?
    private let worker = TextRecognitionWorker()
    private var task: Task<Void, Never>?
    private var request = UUID()
    private var loaded = false
    private(set) var pausedByUser = false
    private let pausedMessage = "Indexing paused for this session. Tap Index New Photos to resume."
    private static let enabledKey = "arithen.photoIndexing.enabled.v1"
    func lock() {
        task?.cancel(); request = UUID(); loaded = false; index = .init(); running = false; error = nil
        pausedByUser = false
        status = "Text search is off. Names, albums, and tags still work."
    }
    func pause() { task?.cancel() }
    func pauseForSession() {
        guard running else { return }
        pausedByUser = true
        status = pausedMessage
        pause()
    }
    func prune(items: [VaultItem]) {
        var next = index; next.prune(items: items)
        if next != index { index = next }
    }
    func load(vault: VaultModel) async {
        guard !running else { return }
        let ticket = request, generation = vault.generation
        do {
            let result = try await vault.engine.searchIndex()
            guard request == ticket, vault.unlocked, vault.generation == generation else { return }
            var current = result
            current.prune(items: vault.items)
            // Old archives never contain this rebuildable index. A saved opt-out
            // is separate from index deletion, so it survives relaunches.
            current.enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
            if !current.enabled { current.entries = [:] }
            index = current; loaded = true
            resumeWhenIdle(vault: vault)
            if current.enabled {
                status = pausedByUser ? pausedMessage : "\(current.entries.count) photos checked. New photos are indexed after import."
            } else {
                status = "Text search is off. Names, albums, and tags still work."
            }
        } catch {
            if request == ticket, vault.unlocked, vault.generation == generation {
                self.error = "The search index couldn’t be read. Turn text search off to clear it, then enable it to rebuild. Your original photos are unchanged."
            }
        }
    }
    func setEnabled(_ enabled: Bool, vault: VaultModel) {
        start(vault: vault, enabled: enabled)
    }
    func scan(vault: VaultModel) { start(vault: vault, enabled: true) }
    func resumeWhenIdle(vault: VaultModel) {
        guard loaded, index.enabled, !pausedByUser, !running, vault.unlocked, !vault.busy,
              vault.photoImportReview == nil, vault.fileImportReview == nil,
              UIApplication.shared.applicationState == .active,
              !ProcessInfo.processInfo.isLowPowerModeEnabled,
              ProcessInfo.processInfo.thermalState != .serious, ProcessInfo.processInfo.thermalState != .critical,
              vault.items.contains(where: { $0.visible && !$0.isPreviewHidden && $0.deletedAt == nil && UTType($0.contentType)?.conforms(to: .image) == true && index.entries[$0.id] == nil }) else { return }
        start(vault: vault, enabled: true)
    }
    private func start(vault: VaultModel, enabled: Bool) {
        guard vault.unlocked, !vault.busy else { return }
        pausedByUser = false
        let previous = task; previous?.cancel()
        request = UUID(); let ticket = request, generation = vault.generation
        running = true; error = nil
        task = Task {
            await previous?.value
            defer {
                if ticket == request {
                    if pausedByUser { status = pausedMessage }
                    running = false
                    task = nil
                }
            }
            do {
                try Task.checkCancellation()
                guard ticket == request, vault.unlocked, generation == vault.generation else { return }
                var next = enabled ? index : PrivateSearchIndex()
                next.enabled = enabled; next.prune(items: vault.items)
                try await vault.engine.saveSearchIndex(next)
                guard ticket == request, vault.unlocked, generation == vault.generation else { return }
                index = next; loaded = true
                UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
                guard enabled else { status = "Text search is off. Its saved index has been removed."; return }
                let photos = vault.items.filter { $0.visible && !$0.isPreviewHidden && $0.deletedAt == nil && UTType($0.contentType)?.conforms(to: .image) == true && next.entries[$0.id] == nil }
                var failed = 0, pending = 0
                for (position, item) in photos.enumerated() {
                    try Task.checkCancellation()
                    guard ticket == request, vault.unlocked, generation == vault.generation else { return }
                    guard UIApplication.shared.applicationState == .active,
                          !ProcessInfo.processInfo.isLowPowerModeEnabled,
                          ProcessInfo.processInfo.thermalState != .serious,
                          ProcessInfo.processInfo.thermalState != .critical, !vault.busy else {
                        status = "Paused to save power or let another operation finish. Tap Index New Photos to continue."
                        break
                    }
                    status = "Reading photo \(position + 1) of \(photos.count)…"
                    let file = try TemporaryFiles.fresh(extension: UTType(item.contentType)?.preferredFilenameExtension ?? "img")
                    defer { try? FileManager.default.removeItem(at: file) }
                    do {
                        try StoragePreflight.require(bytes: Int64(item.byteCount))
                        guard vault.permitsOverview(item.id, generation: generation) else { continue }
                        try await vault.engine.materialize(id: item.id, to: file)
                        try Task.checkCancellation()
                        guard vault.permitsOverview(item.id, generation: generation) else { continue }
                        let text = try await worker.recognize(file)
                        try Task.checkCancellation()
                        guard ticket == request, vault.permitsOverview(item.id, generation: generation) else { return }
                        guard !vault.busy else { throw CancellationError() }
                        next.entries[item.id] = text; pending += 1
                        if pending >= 10 {
                            try await vault.engine.saveSearchIndex(next)
                            guard ticket == request, vault.unlocked, generation == vault.generation else { return }
                            index = next; pending = 0
                        }
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        // Failed photos stay unindexed so a later run can retry them.
                        failed += 1
                    }
                    if position == photos.count - 1 { status = "\(next.entries.count) photos checked. \(failed == 0 ? "Ready to search." : "\(failed) couldn’t be read; you can retry.")" }
                }
                try Task.checkCancellation()
                try await vault.engine.saveSearchIndex(next)
                guard ticket == request, vault.unlocked, generation == vault.generation else { return }
                index = next
                if photos.isEmpty { status = "All eligible photos have been checked." }
            } catch {
                guard ticket == request, vault.unlocked, generation == vault.generation else { return }
                if Task.isCancelled { status = "Paused. Completed batches are saved. Tap Index New Photos to continue." }
                else { self.error = error.localizedDescription; status = "Text search needs attention." }
            }
        }
    }
}

struct PrivateSearchSettings: View {
    @EnvironmentObject private var vault: VaultModel
    @ObservedObject var search: LibraryTextSearch
    var body: some View {
        ThemedForm {
            Section {
                Toggle("Photo Indexing", isOn: Binding(get: { search.index.enabled }, set: { search.setEnabled($0, vault: vault) }))
                    .disabled(vault.busy)
                Text("Read words in photos and screenshots on this phone. The saved search index is encrypted and only available while your library is unlocked.")
                    .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
            }
            Section {
                if search.running {
                    ProgressView(search.status)
                    Button("Pause Indexing") { search.pauseForSession() }
                } else {
                    Text(search.status)
                    if search.index.enabled { Button("Index New Photos") { search.scan(vault: vault) }.disabled(vault.busy) }
                }
                if let error = search.error {
                    Text(error).foregroundStyle(Calc84Palette.color(.muted))
                    if !search.index.enabled { Button("Clear Damaged Index") { search.setEnabled(false, vault: vault) }.disabled(vault.busy) }
                }
            } footer: {
                Text("Indexing stops when you leave the app, lock the library, enable Low Power Mode, or the phone gets hot. New photos are indexed automatically after imports finish. Recognition can miss text; try a shorter word. This local index is rebuilt after a restore and is never sent to any backup provider.")
            }
        }.navigationTitle("Photo Indexing").navigationBarTitleDisplayMode(.inline)
            .task { await search.load(vault: vault) }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in search.pause() }
    }
}
#endif
