#if os(iOS)
import SwiftUI
import CalcCore

@MainActor
final class BackupReviewModel: ObservableObject {
    private(set) var root: URL
    private(set) var engine: VaultEngine
    @Published private(set) var items: [VaultItem] = []
    @Published private(set) var credential: VaultCredential?
    @Published private(set) var working = false
    @Published private(set) var error: String?
    @Published private(set) var phase = "Preparing backup…"
    @Published private(set) var canRecover = false
    @Published private(set) var recoveryReport: BackupRecoveryReport?
    @Published private(set) var recoveredMetadata = false
    @Published private(set) var partialRecovery = false
    private(set) var backupCreatedAt: Date?
    private var stagedCredential: VaultCredential?
    private var generation = UUID()
    private var operation: Task<Void, Never>?
    var readyToImport: Bool { !working && credential != nil }
    init() {
        root = TemporaryFiles.directory.appendingPathComponent("review-" + UUID().uuidString, isDirectory: true)
        engine = VaultEngine(root: root)
    }
    func prepare(_ backup: BackupSelection, key: String, recoverIntact: Bool = false) {
        guard !working, credential == nil, recoveryReport == nil else { return }
        let ticket = UUID(); generation = ticket
        working = true; error = nil; canRecover = false; recoveredMetadata = false
        backupCreatedAt = nil; partialRecovery = recoverIntact; phase = "Preparing backup…"
        operation = Task {
            defer { if ticket == generation { working = false; operation = nil }; withExtendedLifetime(backup) {} }
            do {
                try StoragePreflight.require(bytes: backup.source.size())
                phase = recoverIntact ? "Authenticating recoverable files…" : "Checking the recovery key and authenticating every file…"
                let restored: [VaultItem]
                let report: BackupRecoveryReport?
                let spare: Bool
                let created: Date?
                if recoverIntact {
                    guard case .single(let file) = backup.source else { throw VaultError.invalidBackup }
                    let recovered = try await engine.restoreRecoverable(from: file, password: key)
                    restored = recovered.items; report = recovered
                    spare = recovered.metadataRecovered
                    created = recovered.backupCreatedAt
                } else {
                    restored = try await engine.restore(from: backup.source, password: key)
                    report = nil
                    spare = await engine.restorationRecoveredMetadata()
                    created = await engine.restoredBackupCreatedAt()
                }
                try Task.checkCancellation()
                let access = try await engine.credential()
                try Task.checkCancellation()
                guard ticket == generation else { return }
                recoveredMetadata = spare
                backupCreatedAt = created
                items = restored.filter { $0.visible && $0.deletedAt == nil }
                if let report {
                    // A forensic scan never starts import by itself. Hold its
                    // credential privately until the user accepts these counts.
                    stagedCredential = access; recoveryReport = report
                } else { credential = access }
            } catch {
                await engine.lock()
                try? FileManager.default.removeItem(at: root)
                guard ticket == generation, !Task.isCancelled else { return }
                self.error = error.localizedDescription
                if case .single(let file) = backup.source {
                    canRecover = (try? Calc84BackupArchive.hasSignature(file)) == true
                }
            }
        }
    }
    func confirmRecovery() {
        guard !working, recoveryReport != nil, !items.isEmpty, let stagedCredential else { return }
        self.stagedCredential = nil; recoveryReport = nil
        credential = stagedCredential
    }
    func takeVerified(file: BackupSelection) -> VerifiedBackup? {
        guard !working, let credential else { return nil }
        let staged = VerifiedBackup(root: root, access: credential, engine: engine, file: file,
                                    partial: partialRecovery, spare: recoveredMetadata,
                                    backupCreatedAt: backupCreatedAt)
        root = TemporaryFiles.directory.appendingPathComponent("review-" + UUID().uuidString, isDirectory: true)
        engine = VaultEngine(root: root)
        items = []; self.credential = nil; canRecover = false; backupCreatedAt = nil
        return staged
    }
    func clear() {
        generation = UUID(); let ticket = generation
        operation?.cancel(); items = []; credential = nil; stagedCredential = nil
        recoveryReport = nil; canRecover = false; error = nil; working = true
        backupCreatedAt = nil; recoveredMetadata = false; partialRecovery = false
        let pending = operation, engine = engine, root = root
        operation = Task {
            await pending?.value
            await engine.lock()
            try? FileManager.default.removeItem(at: root)
            if ticket == generation { working = false; operation = nil }
        }
    }

}

struct BackupImportView: View {
    @Binding private var preparedSelections: [BackupSelection]
    let onViewLibrary: () -> Void

    init(preparedSelections: Binding<[BackupSelection]> = .constant([]), onViewLibrary: @escaping () -> Void) {
        _preparedSelections = preparedSelections
        self.onViewLibrary = onViewLibrary
    }
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var shared: SharedBackupModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @StateObject private var input = BackupInputModel()
    @StateObject private var review = BackupReviewModel()
    @StateObject private var batch = BackupBatch()
    @State private var started = false
    @State private var secret = BackupFileKey()
    @FocusState private var keyFocused: Bool
    @State private var openingGroup = false
    @State private var comparison: Task<Void, Never>?
    @State private var result: BackupImportResult?
    @State private var usedReceipt: URL?
    @State private var removeReceived = false
    @State private var importError: String?
    @State private var resultNotice: String?
    @State private var restoredSummary: String?

    private var canEnterKey: Bool {
        secret.matches(input.readySingleID) && !shared.working && !review.working
            && review.recoveryReport == nil && vault.unlocked && !vault.busy
    }

    private var canReviewSelection: Bool { canEnterKey && !secret.text.isEmpty }

    private func reviewSelection(recoverIntact: Bool = false) {
        guard canReviewSelection, let backup = input.backup, let key = secret.key(for: backup) else { return }
        keyFocused = false
        review.prepare(backup, key: key, recoverIntact: recoverIntact)
        secret.text = ""
    }

    var body: some View {
        // The cleanup below belongs to the whole route. Group would attach
        // it to each child, including the form we replace while comparing.
        ZStack {
            if let result {
                ContentUnavailableView {
                    Label(restoredSummary == nil ? "Added to Your Library" : "Details Restored",
                          systemImage: "checkmark.circle")
                } description: {
                    if let restoredSummary {
                        Text(restoredSummary)
                    } else {
                        let count = result.added == 1 ? "1 item added" : "\(result.added) items added"
                        Text("\(count) · \(result.skipped) left out\nYour current recovery key stays the same.")
                    }
                    if let resultNotice { Text(resultNotice) }
                } actions: {
                    Button("View Library", action: onViewLibrary)
                        .buttonStyle(ImportButtonStyle())
                        .frame(maxWidth: 320)
                }
                .foregroundStyle(Calc84Palette.color(.text, theme: theme))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea())
            } else if batch.checking || vault.importing {
                VStack(spacing: 14) {
                    let work = restoredSummary == nil ? "Importing selected items…" : "Restoring details…"
                    ProgressView(batch.checking ? "Comparing original files…" : work)
                    if vault.importing { Text("Keep Calc84 open until the import finishes.").font(.footnote) }
                }
            } else if let plan = batch.plan, input.backup == nil, !input.hasMissingParts, !input.working, input.error == nil {
                BackupReviewGrid(batch: batch, plan: plan, engine: vault.engine,
                                 add: { input.choose(.file) }, apply: importPreparedBackup,
                                 cancel: { batch.clear(); input.clearSelection() })
                    .disabled(vault.busy)
            } else {
                ThemedForm {
                    if (!batch.files.isEmpty || !input.remaining.isEmpty) && !input.hasMissingParts {
                        Section {
                            Text("\(batch.files.count) ready · \(input.remaining.count) more waiting")
                            Button(input.remaining.isEmpty ? "Back to Review" : "Skip This File") {
                                secret = BackupFileKey(); review.clear(); input.nextCopy()
                            }.disabled(review.working || input.working)
                        }
                    }
                    Section("Backup File") {
                        Button(input.hasMissingParts ? "Add Missing Parts" : "Choose Backup Files", systemImage: "doc") {
                            input.choose(.file)
                        }.buttonStyle(ImportButtonStyle())
                            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                            .accessibilityHint("Select one or more encrypted backups to review before importing.")
                            .disabled(input.working || review.working || review.recoveryReport != nil || vault.busy)
                        if let missing = input.missingPartMessage {
                            Text(missing).font(.subheadline).accessibilityIdentifier("backup.missingParts")
                            Button("Start Over") { input.clearSelection() }.disabled(input.working || input.isChoosing)
                        }
                        if input.selections.count > 1 {
                            Button("Open Backups") { openSelection() }
                                .accessibilityIdentifier("backup.openMultiple")
                                .disabled(input.working || vault.busy || input.isChoosing)
                            Button("Clear Selection") { input.clearSelection() }.disabled(input.working || input.isChoosing)
                        } else if let backup = input.backup {
                            Label(backup.displayName, systemImage: "doc.badge.checkmark").font(.subheadline)
                        }
                        if let entry = shared.entry {
                            Button("Use Received Backup") { receiveBackup() }
                                .disabled(input.working || review.working || review.recoveryReport != nil || vault.busy)
                            Text(entry.displayName).font(.caption)
                        }
                    }
                    if !review.readyToImport && input.remaining.isEmpty && !input.hasMissingParts {
                        Section {
                            SecureField("Backup key or file password", text: input.passwordField($secret),
                                        prompt: Text("Key or password").foregroundColor(Calc84Palette.color(.muted, theme: theme)))
                                .accessibilityLabel("Backup key or file password")
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .focused($keyFocused).submitLabel(.done)
                                .onSubmit { keyFocused = false }
                                .disabled(!canEnterKey)
                            Button("Review Backup") { reviewSelection() }
                                .buttonStyle(ImportButtonStyle()).disabled(!canReviewSelection)
                            if review.canRecover {
                                Button("Recover Intact Files") { reviewSelection(recoverIntact: true) }
                                    .disabled(!canReviewSelection)
                                Text("Re-enter the key or password to check for intact files. You’ll review what can be recovered before anything is added.")
                                    .font(.footnote).fixedSize(horizontal: false, vertical: true)
                            }
                        } header: { Text("Open this backup") } footer: {
                            Text("Enter the recovery key or password used to create this file. Review the items before adding them.")
                        }
                    }
                    if let report = review.recoveryReport, !review.working {
                        Section("Recovery Results") {
                            Text("\(review.items.count.formatted()) intact active items can be added.")
                            Text("\(report.skippedItemCount.formatted()) items unavailable · \(report.damagedResourceCount.formatted()) resources failed verification")
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                            Text("This recovers verified intact files, not necessarily the complete library. The source backup stays unchanged.")
                                .font(.footnote).fixedSize(horizontal: false, vertical: true)
                            Button("Import Intact Items") { review.confirmRecovery() }
                                .disabled(review.items.isEmpty || vault.busy)
                            Button("Cancel Recovery", role: .cancel) { review.clear() }
                        }
                    }
                    if shared.working || input.working || review.working || vault.importing {
                        Section {
                            OperationProgressView(title: vault.importing ? "Importing Backup" : review.working ? "Checking Backup" : "Receiving Backup",
                                detail: vault.importing ? vault.status : review.working ? review.phase : "Preparing the selected copy…",
                                progress: vault.importing && vault.progress > 0 ? vault.progress : nil)
                        }
                    }
                    if let error = shared.error ?? input.error ?? review.error, error != input.missingPartMessage {
                        Section { OperationFailureLabel(message: error).accessibilityIdentifier("backup.reviewError") }
                    }
                    if let notice = input.notice {
                        Section { Text(notice).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                    }
                    if shared.entry != nil {
                        Section { Button("Remove Received Copy", role: .destructive) { removeReceived = true }
                            .disabled(input.working || review.working || review.recoveryReport != nil || vault.busy) }
                    }
                }
            }
        }
        .navigationTitle(batch.plan != nil && input.backup == nil && result == nil ? "Review Import" : "Add from Backup")
        .navigationBarBackButtonHidden(true)
        .backupPicker(input, multiple: true)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) {
            Button(vault.importing ? "Cancel Import" : review.working ? "Cancel Check" : "Close") {
                if vault.importing { vault.cancelImport() } else { dismiss() }
            }
        } }
        .interactiveDismissDisabled(vault.importing)
        .task {
            guard !started else { return }
            started = true
            if !preparedSelections.isEmpty, input.backup == nil {
                // Transfer owners out of the previous navigation screen. In
                // particular, don't keep a second 25 GB set until import ends.
                input.usePrepared(preparedSelections)
                preparedSelections = []
            } else if input.backup == nil, let entry = shared.entry {
                usedReceipt = entry.url; input.prepare(entry.url, displayName: entry.displayName)
            }
        }
        .onChange(of: review.readyToImport) { _, ready in
            guard ready, let file = input.backup, secret.matches(file.id),
                  let stage = review.takeVerified(file: file) else { return }
            compare([stage])
        }
        .onChange(of: input.backup?.id) { _, id in
            keyFocused = false
            secret = BackupFileKey(id)
            review.clear()
        }
        .onChange(of: input.automaticGroupID) { _, id in
            if id != nil { openSelection() }
        }
        .sheet(isPresented: $openingGroup) {
            OpenBackupsView(files: input.selections, destination: .library) { session in
                guard openingGroup, vault.unlocked, !vault.busy, input.readyGroupID != nil else { return }
                let opened = session.finish(matching: input.selections)
                guard !opened.isEmpty, opened.count + batch.files.count <= 32 else { return }
                let stages: [VerifiedBackup] = opened.compactMap {
                    if case .library(let verified) = $0 { return verified }
                    return nil
                }
                guard stages.count == opened.count else { return }
                compare(stages)
            }
        }
        .onChange(of: shared.entry?.url) { _, _ in
            if !openingGroup && input.selections.isEmpty && !input.hasMissingParts { receiveBackup() }
        }
        .onReceive(vault.privacyInterruption) { _ in clearReview() }
        .onChange(of: vault.unlocked) { _, unlocked in
            if !unlocked { clearReview(); dismiss() }
        }
        .onDisappear {
            if !input.isChoosing && !openingGroup {
                if vault.importing { vault.cancelImport() }
                clearReview()
            }
        }
        .confirmationDialog("Remove received copy?", isPresented: $removeReceived, titleVisibility: .visible) {
            Button("Remove Received Copy", role: .destructive) { input.clearSelection(); usedReceipt = nil; shared.discard() }
        } message: { Text("The original in Files is unchanged. You can choose it again with the Files picker.") }
        .alert("Couldn’t Add Backup", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("Close", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "") }
    }
    private func openSelection() {
        guard !openingGroup, input.beginOpeningGroup() else { return }
        guard input.selections.count + batch.files.count <= 32 else {
            importError = BackupPartError.tooManyBackups.localizedDescription
            return
        }
        openingGroup = true
    }

    private func compare(_ files: [VerifiedBackup]) {
        let ticket = vault.generation
        let selected = input.backup?.id
        comparison?.cancel()
        comparison = Task {
            guard !Task.isCancelled, ticket == vault.generation, vault.unlocked else { return }
            do {
                try await batch.append(contentsOf: files, to: vault.engine)
                guard !Task.isCancelled, ticket == vault.generation,
                      vault.unlocked, input.backup?.id == selected else { return }
                input.clearSelection()
            } catch is CancellationError {
            } catch {
                if vault.unlocked && ticket == vault.generation { importError = error.localizedDescription }
            }
        }
    }

    private func clearReview() {
        comparison?.cancel(); comparison = nil
        openingGroup = false; keyFocused = false; secret = BackupFileKey()
        batch.clear(); review.clear(); input.invalidate()
        result = nil; resultNotice = nil; restoredSummary = nil
    }

    private func importPreparedBackup(_ action: BackupReviewAction) {
        guard vault.unlocked, !vault.busy, !batch.checking, let plan = batch.plan else { return }
        switch action {
        case .items:
            guard !batch.selected.isEmpty else { return }
        case .restoreDetails:
            guard let details = batch.missingDetails else { return }
            restoredSummary = details.restoredSummary
        }
        let files = batch.files
        let partial = files.contains(where: \.partial), spareMetadata = files.contains(where: \.spare)
        let all = batch.skip ? batch.selected == plan.suggested : batch.selected == plan.incoming
        vault.addReviewed(plan, selected: batch.selected, skip: batch.skip, action: action) { value in
            defer { withExtendedLifetime(files) {} }
            switch value {
            case .success(let added):
                result = added
                if partial {
                    resultNotice = "Only the intact files you approved were recovered. Keep the original backup for any further recovery and create a fresh backup of this library."
                } else if spareMetadata {
                    resultNotice = "The backup’s spare catalog was used successfully. Create a fresh backup of this library."
                }
                // Keep a damaged received backup available for another recovery
                // attempt. A partial recovery must not silently discard it.
                if action == .items, all, !partial, let usedReceipt, shared.entry?.url == usedReceipt,
                   files.contains(where: { $0.original == usedReceipt }) { shared.discard() }
                batch.clear(); review.clear()
            case .failure(let error):
                restoredSummary = nil
                importError = error.localizedDescription
            }
        }
    }
    private func receiveBackup() {
        guard input.request == nil, !input.working, !review.working, review.recoveryReport == nil, !vault.busy, let entry = shared.entry else { return }
        usedReceipt = entry.url; input.prepare(entry.url, displayName: entry.displayName)
    }
}
#endif
