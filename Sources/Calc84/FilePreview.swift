#if os(iOS)
import SwiftUI
import UIKit
import Photos
import PhotosUI
import PDFKit
import AVKit
#if canImport(_AVKit_SwiftUI)
import _AVKit_SwiftUI
#endif
import UniformTypeIdentifiers
import CalcCore

/// SwiftUI can abandon a sheet request before constructing its coordinator.
/// Until that handoff the request owns the temporary plaintext copies.
final class MediaExport: Identifiable {
    let id = UUID()
    let urls: [URL]
    let share: Bool
    private let folder: URL
    private(set) var pending = true

    init(urls: [URL], share: Bool, folder: URL) {
        self.urls = urls
        self.share = share
        self.folder = folder
    }

    @MainActor fileprivate func handOff() -> URL {
        pending = false
        return folder
    }

    @MainActor func discardIfPending() {
        guard pending else { return }
        pending = false
        try? FileManager.default.removeItem(at: folder)
    }

    deinit {
        if pending { try? FileManager.default.removeItem(at: folder) }
    }
}

@MainActor
enum PhotosExportBatch {
    static func requireCurrent(_ item: VaultItem, vault: VaultModel, generation: UUID) throws {
        guard vault.unlocked, generation == vault.generation, vault.items.contains(item) else {
            throw VaultError.locked
        }
    }

    static func saveRemaining(total: Int, saved: Int, save: @MainActor (Int) async throws -> Void,
                              didSave: @MainActor (Int) -> Void) async throws {
        for index in saved..<total {
            try Task.checkCancellation()
            try await save(index)
            // Once Photos returns success, count the copy even if Cancel arrived while it was saving.
            didSave(index + 1)
        }
    }
}

struct ExportMediaView: View {
    private enum Mode { case photos, files, share, privatePhotos, datedFiles, datedShare }
    let items: [VaultItem]
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var activeMode: Mode?
    @State private var pendingExposure: Mode?
    @State private var stopping = false
    @State private var savedPhotos = 0
    @State private var prepared = 0
    @State private var result = ""
    @State private var error: String?
    @State private var export: MediaExport?
    @State private var operation: Task<Void, Never>?
    private var allMedia: Bool { items.allSatisfy { UTType($0.contentType)?.conforms(to: .image) == true || UTType($0.contentType)?.conforms(to: .movie) == true } }
    private var allImages: Bool { items.allSatisfy { UTType($0.contentType)?.conforms(to: .image) == true } }
    // Give the same general guidance for every covered photo. The presence
    // of this note must not disclose a motion resource before confirmation.
    static func showsLivePhotoGuidance(_ items: [VaultItem]) -> Bool {
        items.contains { item in
            item.isPreviewHidden ? !item.isVideoPreview : item.companionID != nil
        }
    }

    private var hasRemainingPhotos: Bool { savedPhotos > 0 && savedPhotos < items.count }
    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    Label("\(items.count) selected", systemImage: "square.and.arrow.up").font(.headline)
                    if !result.isEmpty {
                        Text(result).font(.headline)
                            .accessibilityIdentifier("export.result")
                    }
                    Text("These actions create ordinary, unencrypted copies. Original files can include GPS location and other metadata.")
                    Text("Save to Photos uses the capture date when available. Choose Date Captured in Photos to see it in order.")
                        .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                }
                Section {
                    Button(hasRemainingPhotos ? "Save Remaining to Photos" : "Save to Photos", systemImage: "photo.badge.arrow.down") { start(mode: .photos) }
                        .disabled(!allMedia || savedPhotos == items.count)
                    Button("Save Originals to Files", systemImage: "folder") { start(mode: .files) }
                    Button("Share / AirDrop Originals", systemImage: "square.and.arrow.up") { start(mode: .share) }
                    if allImages {
                        Menu {
                            Button("Save Dated Copies to Files", systemImage: "folder") { start(mode: .datedFiles) }
                            Button("Share Dated Copies", systemImage: "square.and.arrow.up") { start(mode: .datedShare) }
                        } label: {
                            Label("Photo Copies with Capture Date", systemImage: "calendar.badge.clock")
                        }
                        Text("For Android and other galleries, these JPEG stills include the capture time and time offset without GPS. Up to 4096 pixels. Every selected photo needs a known date.")
                            .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                        Button("Share Photo Copies without Metadata", systemImage: "location.slash") { start(mode: .privatePhotos) }
                        Text("Photo copies are new JPEGs up to 4096 pixels, with location and original metadata omitted. Live Photos become stills. Visible details in the picture remain. Originals stay unchanged.").font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    }
                }.disabled(activeMode != nil || vault.busy)
                if let activeMode {
                    Section {
                        let count = activeMode == .photos ? savedPhotos : prepared
                        ProgressView(value: Double(count), total: Double(max(1, items.count))) {
                            Text(activeMode == .photos ? "Saved \(count) of \(items.count) to Photos" : "Prepared \(count) of \(items.count)")
                        }
                    }
                }
                if hasRemainingPhotos && activeMode != .photos {
                    Section {
                        Label("Saved \(savedPhotos) of \(items.count) to Photos.", systemImage: "photo")
                        Text("Saved copies stay in Photos. To save the rest, use Save Remaining to Photos before closing this sheet.")
                    }
                }
                if Self.showsLivePhotoGuidance(items) {
                    Section {
                        Text("If you select a Live Photo, Save to Photos keeps its motion. Exporting originals sends both the image and video. The receiving app decides whether to pair them.")
                            .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    }
                }
            }.navigationTitle("Save or Share").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(activeMode == nil ? "Done" : stopping ? "Stopping…" : "Cancel") {
                            if activeMode == nil { dismiss() }
                            else { stopping = true; operation?.cancel() }
                        }.disabled(stopping)
                    }
                }
                .sheet(item: $export, onDismiss: { export = nil }) { request in
                    if request.share {
                        ActivitySheet(export: request) { completed in
                            guard export?.id == request.id else { return }
                            result = completed ? "Handed to the selected destination." : ""; export = nil
                        }
                    } else {
                        DocumentsExportSheet(export: request) { completed in
                            guard export?.id == request.id else { return }
                            result = completed ? "Copies saved outside the vault." : ""; export = nil
                        }
                    }
                }
                .alert("Couldn’t Complete", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                    Button("Close", role: .cancel) { error = nil }
                } message: { Text(error ?? "") }
        }.interactiveDismissDisabled(activeMode != nil)
            .onChange(of: vault.generation) { _, _ in cancelPending(); dismiss() }
            .onDisappear { cancelPending() }
            .photoSafetyAlert("Export Hidden Media?", isPresented: Binding(
                get: { pendingExposure != nil }, set: { if !$0 { pendingExposure = nil } }),
                presenting: pendingExposure, action: { _ in "Export" },
                message: { _ in "Hidden photos or videos will be visible outside Calc84. The copies may include dates and location." }
            ) { mode in prepareExport(mode: mode) }
    }
    private func cancelPending() {
        pendingExposure = nil
        operation?.cancel()
        // A full-screen system presentation can hide this view. Its coordinator
        // keeps ownership until the activity or document picker actually ends.
        if let request = export, request.pending {
            request.discardIfPending()
            export = nil
        }
    }
    private func start(mode: Mode) {
        guard vault.unlocked, !vault.busy else { return }
        if items.contains(where: \.isPreviewHidden) { pendingExposure = mode }
        else { prepareExport(mode: mode) }
    }
    private func prepareExport(mode: Mode) {
        guard activeMode == nil, !items.isEmpty, vault.unlocked, !vault.busy,
              items.allSatisfy({ vault.items.contains($0) }) else { return }
        activeMode = mode; prepared = 0; result = ""; let ticket = vault.generation
        operation = Task {
            var directory: URL?
            var handedOff = false
            defer {
                activeMode = nil; stopping = false; operation = nil
                if !handedOff, let directory { try? FileManager.default.removeItem(at: directory) }
            }
            do {
                let folder = TemporaryFiles.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                directory = folder
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.complete])
                @MainActor func prepare(_ index: Int) async throws -> (main: URL, companion: URL?) {
                    let item = items[index]
                    try Task.checkCancellation()
                    guard vault.unlocked, ticket == vault.generation else { throw VaultError.locked }
                    let base = (item.name as NSString).lastPathComponent
                    let safe = base.isEmpty || base == "." || base == ".." ? "Original.bin" : base
                    let main = folder.appendingPathComponent("\(index + 1)-\(safe)")
                    try await vault.engine.materialize(id: item.id, to: main)
                    try Task.checkCancellation()
                    guard vault.unlocked, vault.generation == ticket else { throw VaultError.locked }
                    if mode == .privatePhotos || mode == .datedFiles || mode == .datedShare {
                        let copy = folder.appendingPathComponent("Photo-\(index + 1).jpg")
                        let dated = mode != .privatePhotos
                        let captured = item.captured
                        try await Task.detached(priority: .utility) {
                            if dated { try DatedPhotoCopy.make(from: main, to: copy, captured: captured) }
                            else { try PrivatePhotoCopy.make(from: main, to: copy) }
                        }.value
                        try Task.checkCancellation()
                        guard vault.unlocked, ticket == vault.generation else { throw VaultError.locked }
                        try? FileManager.default.removeItem(at: main)
                        return (copy, nil)
                    }
                    var companion: URL?
                    if let id = item.companionID {
                        let url = folder.appendingPathComponent("\(index + 1)-LivePhoto.mov")
                        try await vault.engine.materialize(id: id, to: url); companion = url
                    }
                    if mode == .files || mode == .share {
                        let details = await MediaBridge.detailsForPhotoSave(item: item, original: main, companion: companion)
                        if let captured = details.captured {
                            for resource in [main, companion].compactMap({ $0 }) {
                                try? FileManager.default.setAttributes([.creationDate: captured, .modificationDate: captured],
                                                                      ofItemAtPath: resource.path)
                            }
                        }
                    }
                    try Task.checkCancellation()
                    guard vault.unlocked, ticket == vault.generation, vault.items.contains(item) else { throw VaultError.locked }
                    return (main, companion)
                }
                if mode == .photos {
                    await vault.requestPhotoAccessIfNeeded(.addOnly)
                    try Task.checkCancellation()
                    guard vault.unlocked, ticket == vault.generation else { throw VaultError.locked }
                    try await PhotosExportBatch.saveRemaining(total: items.count, saved: savedPhotos) { index in
                        let (main, companion) = try await prepare(index)
                        let item = items[index]
                        try await MediaBridge.saveToPhotos(item: item, main: main, companion: companion) {
                            try PhotosExportBatch.requireCurrent(item, vault: vault, generation: ticket)
                        }
                        try? FileManager.default.removeItem(at: main)
                        if let companion { try? FileManager.default.removeItem(at: companion) }
                    } didSave: { count in
                        savedPhotos = count
                    }
                    guard vault.unlocked, ticket == vault.generation else { throw VaultError.locked }
                    result = "Saved \(savedPhotos) to Photos."
                } else {
                    var urls: [URL] = []
                    for index in items.indices {
                        let (main, companion) = try await prepare(index)
                        urls.append(main)
                        if let companion { urls.append(companion) }
                        prepared += 1
                    }
                    try Task.checkCancellation()
                    guard vault.unlocked, ticket == vault.generation,
                          items.allSatisfy({ vault.items.contains($0) }) else { throw VaultError.locked }
                    export = MediaExport(urls: urls, share: mode == .share || mode == .privatePhotos || mode == .datedShare, folder: folder)
                    handedOff = true
                }
            } catch {
                guard ticket == vault.generation, vault.unlocked else { return }
                if Task.isCancelled {
                    if mode != .photos { result = "Export canceled." }
                    else if savedPhotos == 0 { result = "Save to Photos canceled. No copies were saved." }
                } else {
                    self.error = (mode == .photos ? "Saved \(savedPhotos) of \(items.count) to Photos. " : "") + error.localizedDescription
                }
            }
        }
    }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let urls: [URL]
    private let claimFolder: @MainActor () -> URL
    let finished: (Bool) -> Void

    init(urls: [URL], folder: URL, finished: @escaping (Bool) -> Void) {
        self.urls = urls; self.finished = finished
        claimFolder = { folder }
    }

    init(export: MediaExport, finished: @escaping (Bool) -> Void) {
        urls = export.urls; self.finished = finished
        claimFolder = { export.handOff() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(folder: claimFolder(), finished: finished) }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        controller.excludedActivityTypes = [.saveToCameraRoll] // Use our date-preserving Photos path.
        controller.completionWithItemsHandler = { [coordinator = context.coordinator] _, completed, _, _ in
            coordinator.finish(completed)
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: Coordinator) {
        // A parent/lock dismissal need not invoke the activity completion handler.
        // Release only this export when its actual presentation ends, never all
        // temporary files merely because a share extension made the app inactive.
        controller.completionWithItemsHandler = nil
        DispatchQueue.main.async { coordinator.finish(false) }
    }
    final class Coordinator {
        private let folder: URL
        private var finished: ((Bool) -> Void)?
        init(folder: URL, finished: @escaping (Bool) -> Void) { self.folder = folder; self.finished = finished }
        func finish(_ completed: Bool) {
            guard let callback = finished else { return }
            finished = nil
            try? FileManager.default.removeItem(at: folder)
            callback(completed)
        }
    }
}
struct DocumentsExportSheet: UIViewControllerRepresentable {
    let export: MediaExport
    let finished: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(folder: export.handOff(), finished: finished) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forExporting: export.urls, asCopy: true)
        controller.delegate = context.coordinator; return controller
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: UIDocumentPickerViewController, coordinator: Coordinator) {
        DispatchQueue.main.async { coordinator.finish(false) }
    }
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let folder: URL
        let finished: (Bool) -> Void
        private var completed = false
        init(folder: URL, finished: @escaping (Bool) -> Void) { self.folder = folder; self.finished = finished }
        func finish(_ saved: Bool) {
            guard !completed else { return }; completed = true
            try? FileManager.default.removeItem(at: folder); finished(saved)
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(!urls.isEmpty) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(false) }
    }
}
struct PDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; view.document = PDFDocument(url: url); return view }
    func updateUIView(_ view: PDFView, context: Context) {}
    static func dismantleUIView(_ view: PDFView, coordinator: ()) { view.document = nil }
}
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    var zoomChanged: (Bool) -> Void = { _ in }
    func makeCoordinator() -> Coordinator { Coordinator(zoomChanged) }
    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView(); scroll.minimumZoomScale = 1; scroll.maximumZoomScale = 5; scroll.delegate = context.coordinator
        scroll.showsHorizontalScrollIndicator = false; scroll.showsVerticalScrollIndicator = false
        scroll.panGestureRecognizer.isEnabled = false
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2; scroll.addGestureRecognizer(doubleTap)
        context.coordinator.scroll = scroll
        let view = context.coordinator.imageView; view.image = image; view.contentMode = .scaleAspectFit
        view.isAccessibilityElement = true; view.accessibilityLabel = "Imported image"; view.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(view)
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor), view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor)])
        return scroll
    }
    func updateUIView(_ view: UIScrollView, context: Context) {
        context.coordinator.zoomChanged = zoomChanged
        if context.coordinator.imageView.image !== image { context.coordinator.imageView.image = image }
    }
    static func dismantleUIView(_ view: UIScrollView, coordinator: Coordinator) { coordinator.imageView.image = nil }
    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        weak var scroll: UIScrollView?
        var zoomChanged: (Bool) -> Void
        private var wasZoomed = false
        init(_ zoomChanged: @escaping (Bool) -> Void) { self.zoomChanged = zoomChanged }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let zoomed = scrollView.zoomScale > 1.01
            scrollView.panGestureRecognizer.isEnabled = zoomed
            if wasZoomed != zoomed { wasZoomed = zoomed; zoomChanged(zoomed) }
        }
        @objc func doubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scroll else { return }
            if scroll.zoomScale > 1.01 { scroll.setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled) }
            else {
                let point = gesture.location(in: imageView), size = scroll.bounds.size
                scroll.zoom(to: CGRect(x: point.x - size.width / 4, y: point.y - size.height / 4,
                                       width: size.width / 2, height: size.height / 2), animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }
    }
}
#endif
