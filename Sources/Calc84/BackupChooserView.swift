#if os(iOS)
import SwiftUI
import CalcCore
import UniformTypeIdentifiers

enum BackupImportTypes {
    static let files: [UTType] = {
        let registered = BackupFileProbe.extensions.flatMap {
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
            else { prepare(url) }
        case .failure(let failure):
            error = failure.localizedDescription
        }
    }
    @Published private(set) var remaining = [BackupSelection]()
    func pickedCopies(_ copies: [BackupSelection], for presented: Request) {
        guard request?.id == presented.id else { return }
        remaining = Array(copies.dropFirst()) + remaining
        pickedCopy(copies.first, for: presented)
    }
    func nextCopy() {
        guard !working, !isChoosing else { return }
        clearSelection()
        guard !remaining.isEmpty else { return }
        let next = remaining.removeFirst()
        prepare(next.url, scope: next)
    }
    func pickedCopy(_ selection: BackupSelection?, for presented: Request) {
        guard request?.id == presented.id else { return }
        isChoosing = false
        guard let selection else { selectionCancelled(); return }
        request = nil
        prepare(selection.url, scope: selection)
    }
    func selectionCancelled() {
        isChoosing = false
        request = nil
        notice = "No file selected."
    }
    func fileSheetClosed() {
        // UIKit can dismiss its sheet before delivering the delegate result. Retain the
        // request identity until the result arrives, or the user starts a newer request.
        if request?.kind == .file && !isChoosing { notice = "No file selected." }
    }
    func cancelPreparation() { preparation?.cancel() }
    func clearSelection() {
        guard !working, !isChoosing else { return }
        request = nil
        backup = nil; folder = nil; entries = []; error = nil; notice = nil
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
        backup = selection; entries = []; folder = nil; error = nil; notice = nil
    }
    func prepare(_ url: URL, scope: BackupSelection? = nil, displayName: String? = nil) {
        guard !working else { return }
        // A failed replacement must never leave the previous archive actionable
        // under the newly selected filename/error.
        backup = nil; working = true; error = nil; notice = nil
        let access = scope ?? BackupSelection(url); let parent = folder
        preparation = Task {
            defer { working = false }
            let worker = Task.detached(priority: .userInitiated) {
                defer { withExtendedLifetime(access) {}; withExtendedLifetime(parent) {} }
                return try BackupSelection.backupFile(access, displayName: displayName)
            }
            do {
                let value = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                usePrepared(value)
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
    var body: some View {
        Section {
            Button("Choose Backup File", systemImage: "doc") { input.choose(.file) }
                .buttonStyle(ImportButtonStyle())
                .accessibilityIdentifier("backup.chooseFile")
            if let backup = input.backup {
                Label(backup.displayName, systemImage: "doc.badge.checkmark")
                    .font(.subheadline).textSelection(.enabled)
                Text("Backup selected. Enter its original recovery key below.")
                    .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                StorageEstimateView(bytes: Int64((try? backup.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
            }
            if input.working { ProgressView("Preparing backup…") }
            if let error = input.error { Text(error).foregroundStyle(Calc84Palette.color(.muted)).accessibilityIdentifier("backup.error") }
            if let notice = input.notice { Text(notice).font(.footnote).foregroundStyle(Calc84Palette.color(.muted)).accessibilityIdentifier("backup.pickerNotice") }
        } header: { Text("Encrypted Backup") } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("Choose a backup file from Files.")
                Text("Sharing from Files is also available.")
            }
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
            FilesImportPicker(allowsMultipleSelection: multiple) { copies in
                input.pickedCopies(copies, for: presented)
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
