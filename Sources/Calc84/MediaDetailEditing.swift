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
struct MediaTagDraft {
    struct Tag: Identifiable {
        let id = UUID()
        var text: String
    }

    let original: [String]
    var tags: [Tag]
    var input = ""

    init(tags: [String]) {
        original = tags
        self.tags = tags.map { Tag(text: $0) }
    }

    static func editable(_ item: VaultItem) -> Bool {
        item.visible && item.deletedAt == nil && !item.isPreviewHidden
    }

    private var typed: [String] { input.components(separatedBy: ",") }
    var query: String { typed.last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    private var values: [String] { tags.map(\.text) + typed }
    var proposed: [String] { LibraryOrganization.names(values, limit: 64) }

    var issue: String? {
        if tags.contains(where: { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return "Enter a tag or tap the minus button to remove it."
        }
        if values.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).count > 64 }) {
            return "Use up to 64 characters per tag."
        }
        if proposed.count > 32 { return "Use up to 32 tags per item." }
        return nil
    }

    var canSave: Bool { issue == nil && proposed != original }

    func suggestions(in saved: [String], limit: Int = 5) -> [String] {
        let existing = Set(proposed)
        let search = query
        return Array(saved.lazy.filter {
            !existing.contains($0) && (search.isEmpty || $0.localizedStandardContains(search))
        }.prefix(limit))
    }

    mutating func add(_ suggestion: String? = nil) {
        guard issue == nil else { return }
        let additions = suggestion.map { Array(typed.dropLast()) + [$0] } ?? typed
        var existing = Set(LibraryOrganization.names(tags.map(\.text), limit: 64))
        let new = LibraryOrganization.names(additions, limit: 64).filter { existing.insert($0).inserted }
        guard existing.count <= 32 else { return }
        tags += new.map { Tag(text: $0) }
        input = ""
    }
}

struct MediaTagEditor: View {
    let id: UUID
    let session: UUID
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MediaTagDraft
    @State private var saved = [String]()
    @State private var limit = 5
    @State private var saving = false
    @State private var failure: String?
    @FocusState private var adding: Bool

    init(item: VaultItem, session: UUID) {
        id = item.id
        self.session = session
        _draft = State(initialValue: MediaTagDraft(tags: item.tags ?? []))
    }

    private var allowed: Bool {
        vault.unlocked && session == vault.generation &&
        vault.items.contains { $0.id == id && MediaTagDraft.editable($0) }
    }

    private var currentTags: some View {
        Section("On This Item") {
            ForEach($draft.tags) { $entry in
                let tag = entry
                HStack(spacing: 8) {
                    TextField("Tag", text: $entry.text)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("media.tags.existing")
                        .frame(minHeight: 44)
                    Button {
                        draft.tags.removeAll { $0.id == tag.id }
                    } label: {
                        Image(systemName: "minus.circle").frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(tag.text)")
                    .accessibilityIdentifier("media.tags.remove")
                }
            }
        }
    }

    @ViewBuilder private var suggestions: some View {
        let matches = draft.suggestions(in: saved, limit: limit + 1)
        if !matches.isEmpty {
            let canChoose = draft.issue == nil && draft.tags.count < 32
            Section("Saved Tags") {
                ForEach(matches.prefix(limit), id: \.self) { name in
                    Button {
                        draft.add(name)
                    } label: {
                        Label(name, systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canChoose)
                    .accessibilityIdentifier("media.tags.suggestion")
                }
                if matches.count > limit {
                    Button("Show More Tags") { limit += 20 }.frame(minHeight: 44)
                }
            }
        }
    }

    var body: some View {
        if allowed {
            ThemedForm {
                Section {
                    TextField("Add tags", text: $draft.input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($adding)
                        .submitLabel(.done).onSubmit {
                            draft.add()
                            adding = false
                        }
                        .accessibilityIdentifier("media.tags.field")
                        .frame(minHeight: 44)
                } footer: {
                    Text(draft.issue ?? "Separate new tags with commas.")
                }
                if !draft.tags.isEmpty { currentTags }
                suggestions
            }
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
            .onChange(of: draft.query) { _, _ in limit = 5 }
            .onChange(of: vault.items) { _, _ in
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
        adding = false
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
