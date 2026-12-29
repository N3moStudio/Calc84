#if os(iOS)
import Foundation
import Combine
import CalcCore

/// One user-initiated Files selection. Archive credentials never leave this
/// session or enter preferences, diagnostics, UI labels, or resumable jobs.
@MainActor
final class BackupOpening: ObservableObject {
    enum Destination { case setup, library }
    enum Ready {
        case setup(OpenedSetupBackup)
        case library(VerifiedBackup)
    }

    struct Password: Identifiable {
        let id = UUID()
        var text = ""
        var first = Set<UUID>()
    }

    struct File: Identifiable {
        let id: UUID
        let name: String
        let parts: Int
        var quantity: String { parts == 1 ? "1 file" : "\(parts) parts" }
    }

    let files: [File]
    let destination: Destination
    @Published var passwords = [Password()]
    @Published private(set) var retryPassword = ""
    @Published private(set) var attempted = false
    @Published private(set) var working = false
    @Published private(set) var ready = [UUID: Ready]()
    @Published private(set) var checking: UUID?
    @Published private(set) var errors = [UUID: String]()
    @Published private(set) var notice: String?
    private var waiting: [BackupSelection]
    private var operation: Task<Void, Never>?
    private var generation = UUID()
    private var closed = false

    init(_ selections: [BackupSelection], destination: Destination) {
        self.destination = destination
        waiting = selections
        let names = selections.map { selection -> String in
            guard selection.source.urls.count == 1 else { return "Library" }
            let name = (selection.displayName as NSString).deletingPathExtension
            return name.isEmpty ? selection.displayName : name
        }
        var seen = [String: Int]()
        files = zip(names, selections).map { name, selection in
            seen[name, default: 0] += 1
            let label = names.filter { $0 == name }.count > 1 ? "\(name) \(seen[name] ?? 1)" : name
            return File(id: selection.id, name: label, parts: selection.source.urls.count)
        }
    }

    var complete: Bool { !closed && !working && !files.isEmpty && ready.count == files.count }
    var canAdd: Bool { !closed && !attempted && passwords.count < files.count }
    var canOpen: Bool {
        guard !closed, !working, (2...32).contains(files.count), !waiting.isEmpty else { return false }
        return attempted ? !retryPassword.isEmpty : passwords.contains { !$0.text.isEmpty }
    }

    // A SecureField can deliver one final edit after the keyboard has gone.
    // A result belongs only to the retry that was visible when the edit began.
    var retryID: UUID? { attempted && !closed && !working && !complete ? generation : nil }
    func updateRetry(_ text: String, id: UUID) {
        guard retryID == id else { return }
        retryPassword = text
    }

    func add() {
        guard canAdd else { return }
        notice = nil
        passwords.append(Password())
    }

    /// Paste only through the system's explicit Paste action. Preserve spaces,
    /// combining marks and case from old files. Do not partially accept a list.
    func paste(_ values: [String]) {
        guard !closed, !attempted else { return }
        let limit = files.count
        var rows = passwords
        var found = false
        for value in values {
            guard value.utf8.count <= 32 * 1026 else {
                notice = "Paste one password per backup. You can try another if needed."
                return
            }
            for line in value.split(whereSeparator: { $0.isNewline }) {
                let text = String(line)
                found = true
                if rows.contains(where: { $0.text.utf8.elementsEqual(text.utf8) }) { continue }
                if let slot = rows.firstIndex(where: { $0.text.isEmpty }) {
                    rows[slot].text = text
                } else if rows.count < limit {
                    rows.append(Password(text: text))
                } else {
                    notice = "Use up to \(limit) passwords for these backups. You can try another if needed."
                    return
                }
            }
        }
        notice = found ? nil : "Paste one password or recovery key per line."
        if found { passwords = rows }
    }

    func setPriority(_ ids: Set<UUID>, for password: UUID) {
        guard !closed, !attempted, passwords.contains(where: { $0.id == password }) else { return }
        let known = ids.intersection(files.map(\.id))
        for index in passwords.indices {
            if passwords[index].id == password { passwords[index].first = known }
            else { passwords[index].first.subtract(known) }
        }
    }

    func assign(_ ids: Set<UUID>, to password: UUID?) {
        guard !closed, !attempted else { return }
        if let password, let row = passwords.first(where: { $0.id == password }) {
            setPriority(row.first.union(ids), for: password)
        } else if password == nil {
            for index in passwords.indices { passwords[index].first.subtract(ids) }
        }
    }

    private func openOne(_ file: BackupSelection, password: String) async throws -> Ready {
        let directory = TemporaryFiles.directory.appendingPathComponent("review-" + UUID().uuidString, isDirectory: true)
        let engine = VaultEngine(root: directory)
        do {
            switch destination {
            case .setup:
                let stage = try await engine.stageForSetup(from: file.source, password: password)
                try Task.checkCancellation()
                return .setup(OpenedSetupBackup(file: file, root: directory, stage: stage))
            case .library:
                let items = try await engine.restore(from: file.source, password: password)
                try Task.checkCancellation()
                guard items.contains(where: { $0.visible && $0.deletedAt == nil }) else { throw BackupBatch.EmptyBackup() }
                let access = try await engine.credential()
                let spare = await engine.restorationRecoveredMetadata()
                try Task.checkCancellation()
                return .library(VerifiedBackup(root: directory, access: access, engine: engine,
                                               file: file, partial: false, spare: spare))
            }
        } catch {
            await engine.lock()
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func open() {
        guard canOpen else { return }
        let entries = attempted ? [Password(text: retryPassword)] : passwords.filter { !$0.text.isEmpty }
        guard entries.count <= files.count else { return }
        retryPassword = ""; passwords = []
        attempted = true; working = true; notice = nil
        errors = [:]
        let ticket = UUID()
        generation = ticket
        operation = Task {
            defer {
                if ticket == generation { checking = nil; working = false; operation = nil }
            }
            // Matching is scoped to these explicit picks. Staging is serial so
            // two large backups never compete for the same free-space estimate.
            for file in waiting {
                guard generation == ticket, !Task.isCancelled else { return }
                checking = file.id
                do {
                    try StoragePreflight.require(bytes: file.source.size())
                    let assigned = entries.filter { $0.first.contains(file.id) }
                    let others = entries.filter { !$0.first.contains(file.id) }
                    var used = [String]()
                    for entry in assigned + others {
                        try Task.checkCancellation()
                        guard !used.contains(where: { $0.utf8.elementsEqual(entry.text.utf8) }) else { continue }
                        used.append(entry.text)
                        do {
                            let value = try await openOne(file, password: entry.text)
                            guard generation == ticket, !Task.isCancelled else { return }
                            ready[file.id] = value
                            break
                        } catch VaultError.wrongPasswordOrDamaged {
                            // Only an authentication failure can try another
                            // supplied entry. Stop on I/O or structural errors.
                            continue
                        }
                    }
                } catch is CancellationError { return }
                catch {
                    guard generation == ticket, !Task.isCancelled else { return }
                    errors[file.id] = error.localizedDescription
                }
            }
            guard generation == ticket else { return }
            waiting.removeAll { ready[$0.id] != nil }
        }
    }

    func finish() -> [Ready] {
        guard complete else { return [] }
        let ordered = files.compactMap { ready[$0.id] }
        close()
        return ordered
    }

    func close() {
        closed = true; generation = UUID()
        operation?.cancel(); operation = nil; checking = nil
        passwords = []; retryPassword = ""; waiting = []
        working = false; ready = [:]; errors = [:]; notice = nil
    }
}
#endif
