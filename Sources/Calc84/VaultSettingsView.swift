#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CalcCore

// Match the fixed names of nested settings to their top-level destinations.
// Never include account names, file paths or library contents in this list.
extension StudioQuery {
    private static let backupFileActions = "Choose Backup Files Check a Backup"

    var matchesBackups: Bool {
        matches("Backups Create Backup File Password Import Backup \(Self.backupFileActions) Transfer to iPhone Send via AirDrop Space Details " +
                "Add from Backup Review Backup Review Import " +
                "Back Up to Connected Folder Automatic Daily Backup Backup Settings Backup Status Backup Health " +
                "Require Cloud Backup Before Deletion Private Backup Reminders Status & help Backup Help How to Import from Files " +
                "Restore after reinstalling export recovery update updating")
    }
    var matchesCloudCopies: Bool {
        let common = "How Cloud Backups Work Cloud Copies MEGA Koofr sync Never Upload Back Up Now iCloud Drive & Files " +
                     "Allow cellular data Upload mode Manual selection Automatic " +
                     "Restore Items or Test Recovery Test Connection Allow Backups"
        let choose = "Choose Items to Restore"
        let recheck = "Recheck All Remote Files"
        // Don't assemble a local file action from unrelated cloud labels.
        // Provider and task terms can still be combined in any order.
        if matches(Self.backupFileActions) {
            return matches(common) || matches(choose) || matches(recheck)
        }
        return matches("\(common) \(choose) \(recheck)")
    }
    var matchesCloudLock: Bool {
        matches("Cloud Lock block uploads Never Upload")
    }
    var matchesPrivacy: Bool {
        matches("Privacy & Access Code & Recovery Recovery Help Reset Key Change Calculator Code Forgot Your Calculator Code? Replace Recovery Key " +
                "security Private storage Emergency lock access block Double Equals " +
                "Show completed math publicly Live Activity Lock Screen Dynamic Island")
    }
    var matchesAbout: Bool {
        matches("Help About version Support & source " +
                "Recovery Guide Privacy Third-party notices")
    }
    var matchesCalculatorLock: Bool {
        matches("Lock & Return to Calculator")
    }
    var matchesStorageOptimizer: Bool {
        matches("Library Tools Storage Optimizer duplicates space Find Exact Copies") ||
        matches("Largest Items size storage files photos videos")
    }
}

private enum LibraryProtectionDetail {
    static let lock = "Block deletion and new MEGA or Koofr uploads"
    static let cloud = "Block new uploads to MEGA and Koofr"
    static let hide = "Cover thumbnails and ask before viewing"
}

struct VaultSettingsView: View {
    let onViewLibrary: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let query = StudioQuery(search)
        let icons = HomeIcon.allCases.map(\.title).joined(separator: " ")
        let themes = Calc84Theme.allCases.map(\.title).joined(separator: " ")
        let look = query.matches("Appearance display mode monochrome black white theme text spacing interface size ultra extra compact small standard large largest font color app icon \(icons) \(themes)")
        let backups = query.matchesBackups
        let cloud = query.matchesCloudCopies
        let privacy = query.matchesPrivacy
        let hidePreview = query.matches("Hide Preview Hidden thumbnails show temporarily timer skip prompts session")
        let photoLock = query.matches("Photo Lock Locked deletion protection protected")
        let cloudLock = query.matchesCloudLock
        let protection = privacy || hidePreview || photoLock || cloudLock
        let indexing = query.matches("Photo Indexing Search Text OCR words in photos")
        let tools = query.matchesStorageOptimizer
        let about = query.matchesAbout
        let guides = BackupGuide.allCases.filter { $0.matches(query) }
        return ThemedList(directory: true) {
            if look { Section { AppearanceSettingsCard() } }
            if backups || cloud {
                Section {
                    if backups {
                        NavigationLink { BackupSettingsView(onViewLibrary: onViewLibrary) } label: {
                            SettingsRow("Backups", symbol: "externaldrive", detail: "Export, import or check a backup in Files")
                        }
                    }
                    if cloud {
                        NavigationLink { CloudBackupView() } label: {
                            SettingsRow("Cloud Backups", symbol: "cloud", detail: "Choose what to send to MEGA or Koofr")
                        }
                    }
                } header: { StudioHeading("Backup & restore") }
            }
            if protection {
                Section {
                    if privacy {
                        NavigationLink { PrivacyAccessView() } label: {
                            SettingsRow("Code & Recovery", symbol: "key", detail: "Your code, recovery key and = = emergency lock")
                        }
                    }
                    if hidePreview {
                        NavigationLink { PhotoLockView(hiding: true) } label: {
                            SettingsRow("Hide Preview", symbol: "eye.slash", detail: LibraryProtectionDetail.hide)
                        }.accessibilityIdentifier("settings.hidePreview")
                    }
                    if photoLock {
                        NavigationLink { PhotoLockView() } label: {
                            SettingsRow("Photo Lock", symbol: "lock", detail: LibraryProtectionDetail.lock)
                        }.accessibilityIdentifier("settings.photoLock")
                    }
                    if cloudLock {
                        NavigationLink { PhotoLockView(cloudLock: true) } label: {
                            SettingsRow("Cloud Lock", symbol: "icloud.slash", detail: LibraryProtectionDetail.cloud)
                        }.accessibilityIdentifier("settings.cloudLock")
                    }
                } header: { StudioHeading("Privacy") }
            }
            if indexing || tools {
                Section {
                    if indexing {
                        NavigationLink { PrivateSearchSettings(search: vault.textSearch) } label: {
                            SettingsRow("Photo Indexing", symbol: "text.viewfinder", detail: "Search for words in photos on this phone")
                        }.accessibilityIdentifier("settings.textSearch")
                    }
                    if tools {
                        NavigationLink { StorageOptimizerView() } label: {
                            SettingsRow("Library Tools", symbol: "square.on.square", detail: "Find duplicates and large files")
                        }.disabled(vault.busy)
                    }
                } header: { StudioHeading("Library") }
            }
            if !guides.isEmpty || about {
                Section {
                    if query.isEmpty {
                        NavigationLink { BackupHelpSettingsView() } label: {
                            SettingsRow("Backup Help", symbol: "questionmark.circle")
                        }
                    } else {
                        BackupGuideLinks(guides: guides)
                    }
                    if about {
                        NavigationLink { AboutView() } label: { SettingsRow("About", symbol: "info.circle", value: AppBrand.version) }
                    }
                } header: { StudioHeading("Help") }
            }
            if !(look || backups || cloud || protection || indexing || tools || about || !guides.isEmpty) && !query.matchesCalculatorLock {
                ContentUnavailableView.search(text: search).listRowBackground(Color.clear)
                    .accessibilityIdentifier("settings.noResults")
            }
            Section {
                Button("Lock & Return to Calculator", systemImage: "lock") { vault.lock(); dismiss() }
                    .buttonStyle(StudioAction(kind: .secondary, radius: 26))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
            .studioDirectory(title: "Settings", search: $search)
            .presentationDragIndicator(.visible)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly).accessibilityLabel("Done")
                }
            }
            .alert("Couldn’t Complete", isPresented: Binding(get: { vault.message != nil }, set: { if !$0 { vault.message = nil } })) {
                Button("Close", role: .cancel) { vault.message = nil }
            } message: { Text(vault.message ?? "") }
    }
}

struct PrivacyAccessView: View {
    var body: some View {
        ThemedList(directory: true) {
            Section {
                NavigationLink { ChangeCodeView() } label: { SettingsRow("Change Calculator Code", symbol: "lock.rotation") }
                NavigationLink { ReplaceRecoveryKeyView() } label: {
                    SettingsRow("Replace Recovery Key", symbol: "key", detail: "Save and verify a new backup")
                }.accessibilityIdentifier("privacy.replaceKey")
            } header: { StudioHeading("Calculator access") }
            EmergencyAccessSection()
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("On this iPhone").font(.headline)
                    Text("1. Tap AC, then hold =.")
                        .accessibilityLabel("1. Tap Clear all, then use the Hold Equals action.")
                    Text("2. Enter your current recovery key or original password.")
                    Text("3. Choose a new calculator code.")
                }
                .padding(.vertical, 8)
                .fixedSize(horizontal: false, vertical: true)
                NavigationLink { RecoveryKeyHelpView() } label: {
                    SettingsRow("Recovery Help", symbol: "questionmark.circle")
                }
            } header: {
                StudioHeading("Forgot your code?")
            } footer: {
                Text("Older backups still need the key or file password used to create them.")
            }
        }.studioPageTitle("Code & Recovery")
            .contentMargins(.top, 16, for: .scrollContent)
    }
}
struct RecoveryKeyHelpView: View {
    var body: some View {
        ThemedList {
            Section("Recover access on this installation") {
                Text("Clear the calculator with AC and hold Equals. With VoiceOver, use the Hold Equals action.")
                Text("Enter the current recovery key or original password and confirm a new personal code.")
            }
            Section("Restore after reinstalling") {
                Text("To restore your library after reinstalling, you need an encrypted backup and the recovery key or file password used for that backup.")
            }
            Section("Keep your key") {
                Text("Use the latest recovery key saved for this library. If you can still unlock, use Replace Recovery Key to save and verify a new backup. Starting a new library from a backup in version 0.7.0 or later gives it a new key. Earlier restored libraries keep their original key. Updates do not change existing keys.")
                Text("The app does not keep a viewable copy of your recovery key. The old key for a source backup cannot open a newer library created with a different key.")
                Text("Your calculator code opens this installation. It cannot decrypt a backup by itself.")
            }
            Section { Text("Adding items from a different backup keeps this library’s key. The source key only opens the backup you are adding.") }
        }.navigationTitle("Recovery Key").navigationBarTitleDisplayMode(.inline)
    }
}

/// SwiftUI may clear a sheet binding before Files sends its delegate result.
/// The Backups screen keeps this owner until the model retires the request.
/// Holding the delegate does not hold a provider URL or a private session open.
@MainActor
final class BackupSaveSession: NSObject, ObservableObject, Identifiable, UIDocumentPickerDelegate {
    enum Format: Equatable { case file, parts }
    let partCount: Int
    @Published private(set) var format: Format?
    let request: PreparedBackup
    let id: UUID
    private weak var vault: VaultModel?

    init(request: PreparedBackup, vault: VaultModel, partCount: Int = 1) {
        self.partCount = partCount
        self.request = request
        self.id = request.id
        self.vault = vault
        super.init()
        self.format = partCount > 1 ? nil : .file
    }

    private var current: VaultModel? {
        guard let vault, vault.unlocked, request.generation == vault.generation,
              vault.pendingBackup?.id == id else { return nil }
        return vault
    }

    func choose(_ choice: Format) {
        guard format == nil, current != nil else { return }
        format = choice
    }

    private func finish(_ outcome: @autoclosure () -> VaultModel.FilesOutcome) {
        guard let vault = current else { return }
        self.vault = nil
        // Take the security scope inside the actual callback, only for a
        // still-current request. No bookmark or connected folder is changed.
        vault.finishBackupExport(request, outcome: outcome())
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard urls.count == 1, let format else { finish(.failed); return }
        switch format {
        case .file: finish(.picked(urls[0]))
        case .parts: finish(.parts(BackupPartExport(folder: urls[0])))
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(.cancelled)
    }

    // An interactive swipe can close Files without invoking the picker
    // delegate. Retire only this request. A delivered result always wins.
    func presentationEnded() {
        // A choice or folder picker cannot have written any bytes yet.
        finish(format == .file ? .dismissed : .cancelled)
    }
}

private struct BackupSavePicker: UIViewControllerRepresentable {
    let session: BackupSaveSession
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker: UIDocumentPickerViewController
        if session.format == .parts {
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
            picker.title = "Choose Folder, Then Tap Open"
        } else {
            picker = UIDocumentPickerViewController(forExporting: [session.request.url], asCopy: true)
        }
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        picker.delegate = session
        return picker
    }
    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}
}

/// Keep a single sheet and delegate through the format choice and Files.
struct BackupSaveSheet: View {
    @ObservedObject var session: BackupSaveSession
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.calc84Theme) private var theme
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 270

    var body: some View {
        if session.format != nil {
            BackupSavePicker(session: session)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    Text("Save Backup").font(.headline)
                    Text(session.request.archive.usesFilePassword
                         ? "\(session.partCount) files · 1 password" : "\(session.partCount) files · 1 recovery key")
                        .font(.title2.bold()).padding(.top, 8)
                    VStack(spacing: 4) {
                        Text("Save all \(session.partCount) parts in the same folder.")
                        Text("You’ll need every part on your new iPhone.")
                    }
                    .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
                    Button("Save All \(session.partCount) Parts") { session.choose(.parts) }
                        .buttonStyle(ImportButtonStyle())
                        .accessibilityIdentifier("backup.saveAllParts")
                        .padding(.top, 8)
                    Button { session.choose(.file) } label: {
                        Text("Keep One File")
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("backup.keepOneFile")
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 8)
                .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            }
            .scrollBounceBehavior(.basedOnSize)
            .presentationDragIndicator(.visible)
            .presentationBackground(Calc84Palette.color(.canvas, theme: theme))
            .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(max(270, height)), .large])
        }
    }
}

/// An empty library can finish exporting before the Create Backup screen
/// finishes popping. SwiftUI's onAppear runs before that animation completes.
/// Wait for this particular destination to be back on screen before offering
/// Files. An interrupted back gesture must not present over the next screen.
struct BackupSaveVisibility: UIViewControllerRepresentable {
    let changed: (Bool) -> Void

    final class Observer: UIViewController {
        var changed: ((Bool) -> Void)?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            changed?(true)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            changed?(false)
        }
    }

    func makeUIViewController(context: Context) -> Observer {
        let observer = Observer()
        observer.changed = changed
        return observer
    }

    func updateUIViewController(_ observer: Observer, context: Context) { observer.changed = changed }

    static func dismantleUIViewController(_ observer: Observer, coordinator: ()) { observer.changed = nil }
}

struct BackupSettingsView: View {
    let onViewLibrary: () -> Void
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.calc84Theme) private var theme
    @AppStorage("backupFolderName") private var folderName = "Not connected"
    @AppStorage("privateBackupReminders") private var reminders = true
    // This screen owns exports; the visible Connected Folder page owns its folder picker.
    @State private var activeExport: BackupSaveSession?
    @State private var sheet: BackupSaveSession?
    @State private var creatingBackup = false
    @State private var visible = false
    var body: some View {
        ThemedList(directory: true) {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    BackupUpdateGuidance().padding(.horizontal, 16)
                    // A NavigationLink in a grouped list draws a disclosure row
                    // instead of the primary action. Push on the existing stack.
                    Button {
                        creatingBackup = true
                    } label: {
                        Label("Create Backup", systemImage: "square.and.arrow.down")
                            .labelStyle(.titleAndIcon)
                            .font(.body.weight(.semibold))
                            .frame(minHeight: 52)
                    }
                    .buttonStyle(StudioAction(accent: Calc84Palette.color(.accent, theme: theme),
                                              ink: Calc84Palette.color(.onAccent, theme: theme), radius: 26))
                    .disabled(vault.busy || !vault.unlocked)
                    .accessibilityLabel("Create Backup")
                    .accessibilityHint("Save to Files with your recovery key or a file password.")
                }
                .accessibilityElement(children: .contain)
                .padding(.vertical, 8)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            } footer: {
                if let bytes = try? StorageBudget.archivePreparation(vault.items) {
                    StorageEstimateView(bytes: bytes, copies: 1)
                }
            }
            BackupActivitySection()
            Section {
                NavigationLink { BackupImportView(onViewLibrary: onViewLibrary) } label: {
                    SettingsRow("Import Backup", symbol: "plus", detail: "Add items to this library")
                }.disabled(vault.busy)
                NavigationLink { RecoveryTestView() } label: {
                    SettingsRow("Check a Backup", symbol: "checkmark.shield", detail: "Open a file without importing it")
                }.disabled(vault.busy)
                NavigationLink { OfflineTransferView(onViewLibrary: onViewLibrary) } label: {
                    SettingsRow("Send via AirDrop", symbol: "square.and.arrow.up", detail: "Send an encrypted backup to another iPhone")
                }.disabled(vault.busy)
            } header: { StudioHeading("Other actions") }
            Section {
                NavigationLink {
                    ConnectedBackupFolderSettings()
                } label: { SettingsRow("Connected Folder", symbol: "folder", detail: folderName) }
                Toggle(isOn: $reminders) {
                    SettingsRow("Backup Reminders", symbol: "bell", detail: "Only inside your unlocked library")
                }
                .monochromeSwitch()
                .accessibilityIdentifier("backup.reminders")
            } header: { StudioHeading("Backup Settings") }
            Section {
                NavigationLink { BackupStatusSettingsView() } label: {
                    SettingsRow("Backup Status", symbol: "checkmark.shield", detail: "Review copies in Files, MEGA and Koofr")
                }
                NavigationLink { BackupHelpSettingsView() } label: {
                    SettingsRow("Backup Help", symbol: "questionmark.circle", detail: "Guides to saving, importing and recovery")
                }
            } header: {
                StudioHeading("Status & help")
            } footer: {
                Text("Full backups in Files include hidden, locked and recently deleted items. Keep your key or file password separate.")
            }
        }
        .studioPageTitle("Backups")
        .navigationDestination(isPresented: $creatingBackup) { CreateFileBackupView() }
        .contentMargins(.top, 16, for: .scrollContent)
        .background {
            BackupSaveVisibility { visible = $0 }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: readyBackupID) {
            guard let id = readyBackupID, !Task.isCancelled else { return }
            presentReadyBackup(id)
        }
        .sheet(item: $sheet, onDismiss: {
            guard sheet == nil, let owner = activeExport else { return }
            Task { @MainActor in
                await Task.yield()
                owner.presentationEnded()
            }
        }) { session in
            BackupSaveSheet(session: session)
        }
        .onChange(of: vault.pendingBackup?.id) { _, next in
            if activeExport?.id != next { activeExport = nil; sheet = nil }
        }
        .onChange(of: vault.unlocked) { _, unlocked in
            if !unlocked { activeExport = nil; sheet = nil }
        }
    }

    private var readyBackupID: UUID? {
        guard visible, !creatingBackup, vault.unlocked,
              let request = vault.pendingBackup, request.generation == vault.generation else { return nil }
        return request.id
    }

    private func presentReadyBackup(_ id: UUID) {
        guard readyBackupID == id, sheet == nil, let request = vault.pendingBackup,
              activeExport?.id != id else { return }
        // Decide from the completed encrypted archive, never the library estimate.
        guard let count = try? BackupPartSet.partCount(for: BackupArchiveSource.single(request.url).size()) else {
            vault.finishBackupExport(request, outcome: .failed)
            return
        }
        let owner = BackupSaveSession(request: request, vault: vault, partCount: count)
        activeExport = owner
        sheet = owner
    }
}
#endif
