#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CalcCore

/// Menu actions belong to this page, including when the user changes pages
/// during a long operation. Copy leaves the vault, Duplicate stays inside it.
struct MediaViewerMenu: View {
    let item: VaultItem
    let session: UUID
    @ObservedObject var asset: MediaPreviewAsset
    let details: () -> Void
    let adjust: () -> Void
    let albums: () -> Void
    let lock: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @State private var prompt: Choice?
    @State private var work: Task<Void, Never>?
    @State private var feedback: String?
    @State private var clearFeedback: Task<Void, Never>?

    private enum Choice {
        case copy, duplicate, reveal, error(String)
        var title: String {
            switch self {
            case .copy: "Copy Photo?"
            case .duplicate: "Duplicate This Snap?"
            case .reveal: "Show Preview?"
            case .error: "Couldn’t Finish"
            }
        }
        var action: String? {
            switch self {
            case .copy: "Copy"
            case .duplicate: "Duplicate"
            case .reveal: "Show"
            case .error: nil
            }
        }
        var message: String {
            switch self {
            case .copy:
                "A still image without location or other metadata will be on this phone’s clipboard for one minute. Apps you paste into can keep it."
            case .duplicate:
                "The new copy keeps the same albums, tags and protections. It uses additional space in your Library."
            case .reveal:
                "This turns off Hide Preview for this snap, including after you lock the Library."
            case .error(let message): message
            }
        }
    }

    private var current: Bool {
        vault.unlocked && session == vault.generation && asset.item.id == item.id &&
        vault.items.contains(item) && item.visible && (!item.isPreviewHidden || asset.revealed)
    }
    private var copyAllowed: Bool {
        !item.isPreviewHidden && item.deletedAt == nil &&
            UTType(item.contentType)?.conforms(to: .image) == true &&
            vault.permitsOverview(item.id, generation: session)
    }

    var body: some View {
        Menu {
            if work != nil {
                Button("Cancel", systemImage: "xmark") { work?.cancel() }
            } else if item.deletedAt == nil {
                if item.supportsConcealment {
                    ControlGroup {
                        if copyAllowed {
                            Button("Copy", systemImage: "doc.on.doc") { prompt = .copy }
                                .disabled(asset.url == nil)
                        }
                        Button("Duplicate", systemImage: "plus.square.on.square") { prompt = .duplicate }
                        Button(item.isPreviewHidden ? "Show" : "Hide",
                               systemImage: item.isPreviewHidden ? "eye" : "eye.slash") {
                            if item.isPreviewHidden { prompt = .reveal }
                            else { setHidden(true) }
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    .disabled(vault.busy || !current)
                    Divider()
                }
                Button("Albums & Tags", systemImage: "rectangle.stack.badge.plus", action: albums)
                    .disabled(vault.busy || !current)
                if item.supportsConcealment {
                    Button("Date & Location", systemImage: "calendar", action: adjust)
                        .disabled(vault.busy || !current)
                }
            }
            Button("Details", systemImage: "info.circle", action: details)
                .disabled(work != nil)
            Divider()
            Button("Lock & Return to Calculator", systemImage: "lock.fill", action: lock)
        } label: {
            Group {
                if work != nil { ProgressView().tint(.white) }
                else { Image(systemName: feedback == nil ? "ellipsis" : "checkmark") }
            }
            .font(.system(size: 20, weight: .medium))
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Snap Options")
        .accessibilityValue(feedback ?? (work != nil ? "Working" : ""))
        .photoSafetyAlert(prompt?.title ?? "", isPresented: Binding(
            get: { prompt != nil && current }, set: { if !$0 { prompt = nil } }),
            presenting: prompt, action: { $0.action }, message: { $0.message }, perform: perform)
        .onDisappear {
            work?.cancel()
            clearFeedback?.cancel()
            feedback = nil
            prompt = nil
        }
    }

    private func setHidden(_ hidden: Bool) {
        guard current, !vault.busy else { return }
        work = Task { @MainActor in
            defer { work = nil }
            guard !Task.isCancelled, current else { return }
            if !(await vault.setPreviewHidden([item.id], enabled: hidden)), current, !Task.isCancelled {
                prompt = .error("Hide Preview didn’t change. Please try again.")
            }
        }
    }

    private func perform(_ choice: Choice) {
        guard current, work == nil, !vault.busy else { return }
        if case .reveal = choice { setHidden(false); return }
        work = Task { @MainActor in
            defer { work = nil }
            do {
                try Task.checkCancellation()
                guard current, !vault.busy else { return }
                switch choice {
                case .copy:
                    guard copyAllowed, let source = asset.url else { return }
                    let data = try await clipboardImage(from: source)
                    try Task.checkCancellation()
                    guard current, copyAllowed, asset.url == source, UIApplication.shared.applicationState == .active else { return }
                    UIPasteboard.general.setItems([[UTType.jpeg.identifier: data]],
                        options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(60)])
                    announce("Photo copied")
                case .duplicate:
                    try await vault.duplicate(item, generation: session)
                    if current, !Task.isCancelled { announce("Duplicate added to Library") }
                case .reveal, .error: return
                }
            } catch {
                guard current, !Task.isCancelled else { return }
                prompt = .error(error.localizedDescription)
            }
        }
    }

    private func clipboardImage(from source: URL) async throws -> Data {
        let url = try TemporaryFiles.fresh(extension: "jpg")
        let encoding = Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: url) }
            try Task.checkCancellation()
            try PrivatePhotoCopy.make(from: source, to: url)
            try Task.checkCancellation()
            return try Data(contentsOf: url)
        }
        return try await withTaskCancellationHandler { try await encoding.value } onCancel: { encoding.cancel() }
    }

    private func announce(_ message: String) {
        clearFeedback?.cancel()
        feedback = message
        UIAccessibility.post(notification: .announcement, argument: message)
        clearFeedback = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            feedback = nil
        }
    }
}
#endif
