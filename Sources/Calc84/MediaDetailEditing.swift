#if os(iOS)
import AVFoundation
import CalcCore
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Read the original already prepared by the viewer. A preview may be a
/// thumbnail, so neither its pixel size nor the grid's size is authoritative.
struct MediaFileFacts: Equatable, Sendable {
    var resolution: String?
    var duration: Double?

    static func read(_ url: URL, type: String) async -> Self {
        guard url.isFileURL, !Task.isCancelled, let content = UTType(type) else { return Self() }
        if content.conforms(to: .image) {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? Int,
                  let height = info[kCGImagePropertyPixelHeight] as? Int else { return Self() }
            let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
            return Self(resolution: pixels(width, height, swapped: (5...8).contains(orientation)))
        }
        guard content.conforms(to: .movie) else { return Self() }
        let movie = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
        let seconds = try? await movie.load(.duration).seconds
        var result = Self(duration: seconds)
        guard !Task.isCancelled, let track = try? await movie.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform),
              let width = Int(exactly: size.width.rounded()),
              let height = Int(exactly: size.height.rounded()) else { return result }
        result.resolution = pixels(width, height, swapped: abs(transform.b) > abs(transform.a))
        return result
    }

    static func pixels(_ width: Int, _ height: Int, swapped: Bool) -> String? {
        guard width > 0, height > 0 else { return nil }
        return swapped ? "\(height) × \(width)" : "\(width) × \(height)"
    }
}

/// Only the new-entry field accepts comma-separated input. A saved label
/// such as "Paris, France" is always edited or removed as one tag.
struct MediaTagEditor: View {
    let id: UUID
    let session: UUID
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: TagDraft
    @State private var saved = [String]()
    @Environment(\.calc84Theme) private var theme
    @State private var saving = false
    @State private var failure: String?

    init(item: VaultItem, session: UUID) {
        id = item.id
        self.session = session
        _draft = State(initialValue: TagDraft(tags: item.tags ?? []))
    }

    private var allowed: Bool {
        vault.unlocked && session == vault.generation &&
        vault.items.contains { $0.id == id && TagDraft.editable($0) }
    }

    var body: some View {
        if allowed {
            ScrollView {
                TagBoxes(draft: $draft, saved: saved, count: 1, partial: [:], prefix: "media.tags")
                    .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 40)
            }
            .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
            .disabled(saving)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Tags").navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(saving)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(saving || vault.busy || !draft.canSave)
                        .accessibilityIdentifier("media.tags.save")
                }
            }
            .onChange(of: vault.items) { previous, updated in
                if updated.count > previous.count && updated.starts(with: previous) { return }
                // A suggestion's only source may have been concealed.
                saved.removeAll()
                if !saving { dismiss() }
            }
            .task {
                let snapshot = vault.items
                let worker = Task.detached(priority: .userInitiated) { LibraryOrganization.reusableTags(in: snapshot) }
                let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, allowed, snapshot == vault.items else { return }
                saved = result
            }
            .alert("Couldn’t Save Tags", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK") { failure = nil }
            } message: { Text(failure ?? "") }
        }
    }

    private func save() {
        guard allowed, !saving, !vault.busy, draft.canSave else { return }
        let updated = draft.proposed
        saving = true
        Task {
            guard allowed else { return }
            let success = await vault.replaceTags(id: id, expected: draft.original, tags: updated)
            guard allowed else { return }
            if success { dismiss() }
            else {
                saving = false
                failure = vault.message ?? "Check the current tags and try again."
                vault.message = nil
            }
        }
    }
}
#endif
