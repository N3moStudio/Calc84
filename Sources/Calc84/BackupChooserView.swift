#if os(iOS)
import SwiftUI
import CalcCore
import UniformTypeIdentifiers

enum BackupImportTypes {
    static let files: [UTType] = {
        let registered = (BackupFileProbe.extensions + [BackupPartSet.filenameExtension]).flatMap {
            UTType.types(tag: $0, tagClass: .filenameExtension, conformingTo: nil)
        }
        var seen = Set<String>()
        return (registered + [UTType(exportedAs: "studio.n3mo.calc84.backup"), .data, .item])
            .filter { seen.insert($0.identifier).inserted }
    }()
}

/// The form owns this state and its sheet. A recycled Section never owns a picker.
@MainActor
final class BackupInputModel: ObservableObject {
    enum Kind { case file, folder }
    struct Request: Identifiable {
        let id = UUID()
        let kind: Kind
    }
    @Published private(set) var request: Request?
    @Published var isChoosing = false
    @Published private(set) var backup: BackupSelection?
    @Published private(set) var remaining = [BackupSelection]()
    @Published private var missing: BackupSelection.MissingParts?
    var selections: [BackupSelection] { backup.map { [$0] + remaining } ?? [] }
    var hasMissingParts: Bool { missing != nil }
    var missingPartMessage: String? { missing?.message }
    @Published private(set) var folder: BackupSelection?
    @Published private(set) var entries: [URL] = []
    @Published private(set) var working = false
    @Published private(set) var error: String?
    @Published private(set) var notice: String?
    private var preparation: Task<Void, Never>?

    func choose(_ kind: Kind) {
        guard !isChoosing, !working else { return }
        error = nil; notice = nil
        request = Request(kind: kind)
        isChoosing = true
    }
    func picked(_ result: Result<[URL], Error>, for presented: Request) {
        guard request?.id == presented.id else { return }
        isChoosing = false
        request = nil
        switch result {
        case .success(let urls):
            guard let url = urls.first else { selectionCancelled(); return }
            if presented.kind == .folder { browse(BackupSelection(url)) }
            else { prepare(urls.map { BackupSelection($0) }, multiple: false) }
        case .failure(let failure):
            error = failure.localizedDescription
        }
    }
    func pickedCopies(_ copies: [BackupSelection], for presented: Request, multiple: Bool = true) {
        guard request?.id == presented.id, presented.kind == .file else { return }
        isChoosing = false
        request = nil
        guard !copies.isEmpty else { selectionCancelled(); return }
        prepare(copies, multiple: multiple)
    }
    func nextCopy() {
        guard !working, !isChoosing else { return }
        usePrepared(remaining)
    }
    func pickedCopy(_ selection: BackupSelection?, for presented: Request) {
        pickedCopies(selection.map { [$0] } ?? [], for: presented, multiple: false)
    }
    func selectionCancelled() {
        isChoosing = false
        request = nil
        notice = hasMissingParts ? nil : "No file selected."
    }
    func fileSheetClosed() {
        // UIKit can dismiss its sheet before delivering the delegate result. Retain the
        // request identity until the result arrives, or the user starts a newer request.
        if request?.kind == .file && !isChoosing && !hasMissingParts { notice = "No file selected." }
    }
    func cancelPreparation() { preparation?.cancel() }
    func clearSelection() {
        guard !working, !isChoosing else { return }
        usePrepared([])
    }

    private func browse(_ scope: BackupSelection) {
        folder = scope; entries = []; error = nil; notice = nil; working = true
        preparation = Task {
            defer { working = false }
            let worker = Task.detached(priority: .userInitiated) {
                defer { withExtendedLifetime(scope) {} }
                var coordinationError: NSError?
                var result: Result<[URL], Error>?
                NSFileCoordinator().coordinate(readingItemAt: scope.url, options: [], error: &coordinationError) { url in
                    result = Result { try BackupFileProbe.files(in: url) }
                }
                if let coordinationError { throw coordinationError }
                guard let result else { throw CocoaError(.fileReadUnknown) }
                return try result.get()
            }
            do {
                let files = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation(); entries = files
            } catch {
                if !Task.isCancelled { self.error = "Couldn’t read this folder. " + error.localizedDescription }
            }
        }
    }
    func usePrepared(_ selection: BackupSelection) {
        usePrepared([selection])
    }
    func usePrepared(_ selections: [BackupSelection]) {
        request = nil; missing = nil
        remaining = Array(selections.dropFirst())
        backup = selections.first; entries = []; folder = nil; error = nil; notice = nil
    }
    func prepare(_ url: URL, scope: BackupSelection? = nil, displayName: String? = nil) {
        prepare([scope ?? BackupSelection(url)], multiple: false, displayName: displayName)
    }
    private func prepare(_ copies: [BackupSelection], multiple: Bool, displayName: String? = nil) {
        guard !working, !isChoosing else { return }
        // Invalidate the old selection before the worker can fail or be cancelled.
        backup = nil; remaining = []; working = true; error = nil; notice = nil
        let parent = folder, previous = missing
        preparation = Task {
            defer { working = false; preparation = nil }
            let worker = Task.detached(priority: .userInitiated) {
                defer { withExtendedLifetime(parent) {} }
                if let displayName, copies.count == 1 {
                    return [try BackupSelection.backupFile(copies[0], displayName: displayName)]
                }
                return try BackupSelection.prepareCopies(copies, adding: previous)
            }
            do {
                let groups = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                guard !groups.isEmpty else { throw VaultError.invalidBackup }
                guard multiple || groups.count == 1 else {
                    throw MediaBridge.failure("Choose one backup or all the parts of one backup.")
                }
                // Publish the queue in one step, only after every selected set is complete.
                usePrepared(groups)
            } catch let incomplete as BackupSelection.MissingParts {
                guard !Task.isCancelled else { return }
                missing = incomplete
                error = incomplete.message
            } catch {
                if !Task.isCancelled {
                    self.error = "Couldn’t prepare this backup. Your original file is unchanged. " + error.localizedDescription
                }
            }
        }
    }
}

struct BackupInputSection: View {
    @ObservedObject var input: BackupInputModel
    var enabled = true
    var multiple = false
    private var chooseTitle: String {
        if input.hasMissingParts { return "Add Missing Parts" }
        return multiple ? "Choose Backup Files" : "Choose Backup File"
    }
    var body: some View {
        Section {
            Button(chooseTitle, systemImage: "doc") { input.choose(.file) }
                .buttonStyle(ImportButtonStyle())
                .accessibilityIdentifier("backup.chooseFile")
            if let message = input.missingPartMessage {
                Text(message).font(.subheadline).accessibilityIdentifier("backup.missingParts")
                Button("Start Over") { input.clearSelection() }
            }
            if let backup = input.backup {
                let count = input.selections.count
                Label(count == 1 ? backup.displayName : "\(count) backups", systemImage: "doc.badge.checkmark")
                    .font(.subheadline).textSelection(.enabled)
                if count == 1 {
                    Text("Enter this backup’s recovery key or file password below.")
                        .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                }
                StorageEstimateView(bytes: input.selections.reduce(0) { $0 + ((try? $1.source.size()) ?? 0) })
            }
            if input.working { ProgressView("Preparing backup…") }
            if let error = input.error, error != input.missingPartMessage {
                Text(error).foregroundStyle(Calc84Palette.color(.muted)).accessibilityIdentifier("backup.error")
            }
            if let notice = input.notice { Text(notice).font(.footnote).foregroundStyle(Calc84Palette.color(.muted)).accessibilityIdentifier("backup.pickerNotice") }
        } header: { Text(multiple ? "Encrypted Backups" : "Encrypted Backup") } footer: {
            Text(multiple ? "Select all backups and numbered parts together." : "Choose one backup or all its parts. Your original stays in Files.")
        }.disabled(input.working || !enabled)
    }
}

/// Attach once to the Form, outside conditional sections and rows.
private struct BackupPickerPresentation: ViewModifier {
    @ObservedObject var input: BackupInputModel
    var multiple: Bool
    func body(content: Content) -> some View {
        let request = input.request
        let folder = Binding(get: { input.isChoosing && input.request?.kind == .folder },
                             set: { if input.request?.kind == .folder { input.isChoosing = $0 } })
        let file = Binding<BackupInputModel.Request?>(get: {
            input.isChoosing && input.request?.kind == .file ? input.request : nil
        }, set: { value in
            if value == nil, let request, input.request?.id == request.id { input.isChoosing = false }
        })
        content.fileImporter(isPresented: folder, allowedContentTypes: [.folder],
                             allowsMultipleSelection: false) { result in
            if let request { input.picked(result, for: request) }
        } onCancellation: {
            if let request, input.request?.id == request.id { input.selectionCancelled() }
        }
        .fileDialogBrowserOptions(.displayFileExtensions)
        .sheet(item: file, onDismiss: input.fileSheetClosed) { presented in
            FilesImportPicker(allowsMultipleSelection: true) { copies in
                input.pickedCopies(copies, for: presented, multiple: multiple)
            }
            .ignoresSafeArea()
        }
        .onDisappear { input.cancelPreparation() }
    }
}
extension View {
    func backupPicker(_ input: BackupInputModel, multiple: Bool = false) -> some View {
        modifier(BackupPickerPresentation(input: input, multiple: multiple))
    }
}
#endif
