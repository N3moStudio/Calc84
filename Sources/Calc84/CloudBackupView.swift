#if os(iOS)
import SwiftUI
import CalcCore

struct CloudBackupView: View {
    var restoring = false
    var setup: Binding<SetupSession>? = nil
    @Environment(\.calc84Theme) private var theme
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var textSize
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @AppStorage("cloudUseCellular") private var cellular = true
    var body: some View {
        ThemedList {
            Section {
                if restoring {
                    Text("Choose a service below. You also need the saved library’s recovery key. Signing in alone can’t unlock your backup.")
                        .foregroundStyle(Calc84Palette.color(.muted))
                } else {
                    Label(cloud.phase, systemImage: "lock.icloud")
                        .font(.headline).padding(.vertical, 6)
                }
                if cloud.running {
                    if let progress = cloud.progress { ProgressView(value: progress) }
                    else { ProgressView() }
                    Button("Pause") { cloud.pause() }
                }
                if let error = cloud.error { Text(error).font(.subheadline).foregroundStyle(Calc84Palette.color(.muted)) }
            } header: {
                if restoring {
                    Text("Bring your memories back")
                        .font(.title2.bold()).textCase(nil)
                        .foregroundStyle(Calc84Palette.color(.text))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("cloud.recoveryHeading")
                }
            }
            if !restoring {
                Section {
                    Button { cloud.backup(vault: vault) } label: {
                        Label("Back Up Now", systemImage: "icloud.and.arrow.up")
                            .labelStyle(.titleAndIcon)
                            .font(.body.weight(.semibold))
                            .frame(minHeight: 52)
                    }
                    .buttonStyle(StudioAction(accent: Calc84Palette.color(.accent, theme: theme),
                                              ink: Calc84Palette.color(.onAccent, theme: theme), radius: 26))
                    .disabled(vault.busy || cloud.backupConnections.isEmpty)
                    .accessibilityLabel("Back Up Now")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("Back Up Now uses only approved accounts and their selected items.")
                }
            }
            Section("Your services") {
                ForEach(CloudProvider.backupProviders) { provider in
                    NavigationLink {
                        CloudProviderView(provider: provider, restoring: restoring, setup: setup)
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 12) {
                                Image(systemName: "icloud.and.arrow.down")
                                    .foregroundStyle(Calc84Palette.color(.accent))
                                    .frame(width: 32).accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(provider.title).font(.headline)
                                        .foregroundStyle(Calc84Palette.color(.accent))
                                    Text(restoring ? (cloud.connected.contains(provider) ? "Find & Restore a Backup" : "Connect to Find Backups") : summary(provider))
                                        .font(.subheadline).foregroundStyle(Calc84Palette.color(.muted))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }.frame(minHeight: 52)
                            if let date = cloud.receipt(for: provider)?.saved {
                                Text(date, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(Calc84Palette.color(.muted))
                            }
                        }.padding(.vertical, 5)
                    }.accessibilityIdentifier("cloud.service." + provider.title)
                        .accessibilityHint(restoring ? "Open sign-in and recovery options for " + provider.title : "Open backup options for " + provider.title)
                }
            }
            if !restoring {
                Section {
                    NavigationLink {
                        ConnectedBackupFolderSettings()
                    } label: {
                        SettingsRow("iCloud Drive & Files", symbol: "folder", detail: "Connect a folder for full backups")
                    }
                } footer: {
                    Text("Folder backups include the whole library. The Files provider controls sync and cellular data.")
                }
                Section("When to back up") {
                    Toggle("Allow cellular data", isOn: $cellular)
                        .monochromeSwitch()
                        .onChange(of: cellular) { _, _ in cloud.connectionChanged() }
                }.disabled(vault.busy)
                Section {
                    NavigationLink { CloudCopyHelpView() } label: { SettingsRow("How Cloud Backups Work", symbol: "questionmark.circle") }
                }
            }
        }
        .navigationTitle(restoring ? "Cloud Recovery" : "Cloud Backups")
        .navigationBarTitleDisplayMode(restoring || heightClass == .compact || textSize >= .xxLarge ? .inline : .large)
        .onAppear { cloud.refresh() }
    }
    private func summary(_ provider: CloudProvider) -> String {
        guard cloud.connected.contains(provider) else { return "Not connected" }
        guard cloud.backupConnections.contains(provider) else { return "Connected · review account to allow backups" }
        guard let receipt = cloud.receipt(for: provider), receipt.saved != nil else { return "Connected · first backup needed" }
        return receipt.needsBackup ? "Changes waiting for backup" : "Latest backup completed"
    }
}

struct CloudCopyHelpView: View {
    var body: some View {
        ThemedList {
            Section("Transfers") {
                Text("Keep the app open and unlocked while transferring. Locking pauses the job. Tap Back Up Now to resume. Completed files are reused.")
                Text("The first upload includes a download check. Full recovery tests also download everything and need free space on your phone.")
            }
            Section("Your choices") {
                Text("In Manual selection, choose items for each service, then tap Back Up Now.")
                Text("Automatic mode backs up all eligible items after changes while the app is open and unlocked.")
                Text("Photo Lock and Never Upload block new uploads. Copies already in the cloud stay there.")
            }
            Section("Cloud Lock") {
                Text("Open Cloud Lock in Settings, or hold a photo in Library and tap Protect. Cloud Lock stops new uploads to both services. It leaves Photo Lock unchanged.")
                Text("A full backup in Files keeps the photos and their locks. Make a new copy after changing a lock.")
            }
            Section("Saved copies") {
                Text("Calc84 keeps older recovery catalogs and files. They can use extra cloud space. Changes from two phones aren’t merged.")
            }
        }.navigationTitle("How Cloud Backups Work").navigationBarTitleDisplayMode(.inline)
    }
}

private struct ConnectionTestButton: View {
    let provider: CloudProvider
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @State private var destination: CloudUploadDestination?

    var body: some View {
        Button("Test Connection") { destination = cloud.destinationForReview(provider) }
            .disabled(vault.busy || !vault.unlocked)
            .accessibilityIdentifier("cloud.test." + provider.rawValue)
            .alert("Test \(provider.title)?",
                   isPresented: Binding(get: { destination != nil }, set: { if !$0 { destination = nil } }),
                   presenting: destination) { target in
                Button("Test Connection") { cloud.testConnection(target, vault: vault) }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text("\(target.email)\n\nCalc84 will upload, read back and remove a small encrypted sample. No library items are included. An interruption may leave the sample in your account.")
            }
    }
}

struct CloudProviderView: View {
    let provider: CloudProvider
    var restoring = false
    var setup: Binding<SetupSession>? = nil
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @State private var email = ""
    @State private var password = ""
    @State private var appKey = ""
    @State private var code = ""
    @State private var disconnecting = false
    @State private var review: CloudUploadDestination?
    var body: some View {
        ThemedList {
            if !cloud.connected.contains(provider) {
                Section {
                    TextField("Email", text: $email).keyboardType(.emailAddress).textContentType(.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField(provider == .koofr ? "App password" : "Password", text: $password)
                        .textContentType(.password).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if provider == .koofr {
                        Text("Generate an app password for Calc84 in Koofr under Preferences → Password → App passwords. Keep your main password private.")
                            .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                        Link("How to Create an App Password", destination: URL(string: "https://koofr.eu/help/linking-koofr-with-desktops/how-to-generate-an-application-specific-password-in-koofr/")!)
                    }
                    if provider == .mega {
                        TextField("Verification code, if enabled", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                        SecureField("MEGA developer app key", text: $appKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Link("Register a MEGA App Key", destination: URL(string: "https://mega.nz/sdk")!)
                        Text("A developer app key identifies this app; it is different from your MEGA recovery key. Never enter your MEGA recovery key here.")
                            .font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    }
                    Button("Connect \(provider.title)") {
                        cloud.connect(provider, email: email, password: password, appKey: appKey, code: code, vault: vault)
                        password = ""; code = ""; appKey = ""
                    }.disabled(vault.busy || email.isEmpty || password.isEmpty || (provider == .mega && appKey.isEmpty))
                } header: { Text("Connect your account") } footer: { Text("Sign-in goes directly to \(provider.title). Credentials stay in this phone’s Keychain and are not included in backups.") }
            } else {
                Section {
                    Label("Connected", systemImage: "checkmark.circle")
                    if !restoring {
                        if cloud.backupConnections.contains(provider) {
                            Button("Back Up to \(provider.title)") { cloud.backup(vault: vault, only: provider) }.disabled(vault.busy)
                            ConnectionTestButton(provider: provider)
                            Button("Recheck All Remote Files") { cloud.backup(vault: vault, only: provider, verifyAll: true) }.disabled(vault.busy)
                        } else {
                            Text("Uploads are paused. Check your saved choices below before allowing this account to receive backups.")
                                .foregroundStyle(Calc84Palette.color(.muted))
                            Button("Allow Backups") { review = cloud.destinationForReview(provider) }
                                .disabled(vault.busy || !vault.unlocked)
                                .accessibilityIdentifier("cloud.review." + provider.rawValue)
                        }
                    }
                    NavigationLink(restoring ? "Find & Restore a Backup" : "Restore Items or Test Recovery") {
                        CloudRestoreView(provider: provider, testOnly: !restoring, setup: setup)
                    }.disabled(vault.busy)
                    Button("Disconnect", role: .destructive) { disconnecting = true }.disabled(vault.busy)
                }
            }
            if !restoring {
                CloudPolicySection(provider: provider)
            }
            if cloud.connected.contains(provider) || cloud.running || cloud.error != nil {
                Section {
                    Text(cloud.phase)
                    if cloud.running { ProgressView(); Button("Pause") { cloud.pause() } }
                    if let error = cloud.error { Text(error).font(.subheadline).foregroundStyle(Calc84Palette.color(.muted)) }
                }
            }
            Section("Your encrypted copy") {
                Text("Calc84 saves encrypted files and recovery catalogs under c84/v1. A backup does not sync changes back to this phone or delete older copies.")
                Text("Keep your Calc84 recovery key separately. The cloud service cannot use your calculator code to recover this library.")
                if provider == .mega {
                    Text("MEGA’s transfer allowance can delay downloads or verification. If you hit a limit, wait and retry; your previous backup remains available.")
                }
            }
        }
        .navigationTitle(provider.title).navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onDisappear { password = ""; code = ""; appKey = ""; review = nil }
        .alert("Allow backups to \(provider.title)?",
               isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } }),
               presenting: review) { destination in
            Button("Allow Backups") { cloud.approve(destination, vault: vault) }
            Button("Cancel", role: .cancel) {}
        } message: { destination in
            Text(approvalMessage(destination))
        }
        .confirmationDialog("Disconnect \(provider.title)?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { cloud.disconnect(provider) }
        } message: { Text("Removes this phone’s saved sign-in. Files already backed up are not deleted.") }
    }

    private func approvalMessage(_ destination: CloudUploadDestination) -> String {
        let policy = vault.cloudPreferences[provider]
        let count = policy.itemIDs(in: vault.items).count
        let scope = policy.mode == .automatic
            ? "Automatic backup can start now with \(count) eligible items and include future imports."
            : "Manual backup includes \(count) selected items when you tap Back Up."
        return "\(destination.email)\n\n\(scope) Never Upload exclusions still apply."
    }
}

struct CloudRestoreView: View {
    let provider: CloudProvider
    let testOnly: Bool
    var setup: Binding<SetupSession>? = nil
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @State private var selected: CloudSnapshotSummary?
    @State private var review: CloudRecoveryReview?
    @State private var visit = UUID()
    @State private var recovery = ""
    @State private var code = ""
    @State private var repeatCode = ""
    @FocusState private var focusedField: SetupInputField?
    var body: some View {
        ThemedList {
            Section {
                Text(testOnly ? "Choose individual items or albums to add, or test an entire backup without changing your library." : "Start a new library from a cloud backup. Your photos and dates are copied under a fresh key. The original cloud backup keeps its old key.")
                Button("Find Backups") { selected = nil; cloud.findBackups(provider, vault: vault) }.disabled(vault.busy)
            }
            Section("Saved backups") {
                ForEach(cloud.snapshots, id: \.path) { record in
                    Button { if selected != record { recovery = "" }; selected = record } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(record.created, format: .dateTime.year().month().day().hour().minute())
                                Text("Library " + String(record.vaultID.uuidString.prefix(8))).font(.caption).foregroundStyle(Calc84Palette.color(.muted))
                            }
                            Spacer()
                            if selected == record {
                                Image(systemName: "checkmark").accessibilityLabel("Selected")
                            }
                        }.frame(minHeight: 44)
                    }.disabled(vault.busy)
                }
            }
            if cloud.nextPage != nil {
                Button("Next Page of Backups") { selected = nil; cloud.findBackups(provider, vault: vault, next: true) }.disabled(vault.busy)
            }
            if let selected, cloud.snapshots.contains(selected) {
                if !testOnly, let setup { NewRecoveryKeySection(setup: setup, focus: $focusedField).disabled(vault.busy) }
                Section {
                    SecureField("Source backup’s recovery key", text: $recovery).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focusedField, equals: .sourceRecovery)
                    if testOnly {
                        Button("Choose Items to Restore") {
                            focusedField = nil
                            let currentVisit = visit
                            cloud.reviewItems(selected, provider: provider, recovery: recovery, vault: vault) { result in
                                guard currentVisit == visit, selected == self.selected else { return }
                                review = result
                            }
                            recovery = ""
                        }.disabled(vault.busy || recovery.isEmpty)
                            .accessibilityIdentifier("cloud.reviewItems")
                        Text("Review downloads the encrypted catalog. You’ll see the download size unless you select a hidden item.")
                            .font(.footnote)
                    }
                    if testOnly { Text("Full recovery test").font(.headline) }
                    StorageEstimateView(bytes: selected.bytes)
                    if !testOnly {
                        SecureField("New calculator code", text: $code).keyboardType(.numberPad)
                            .focused($focusedField, equals: .calculatorCode)
                        SecureField("Confirm calculator code", text: $repeatCode).keyboardType(.numberPad)
                            .focused($focusedField, equals: .codeConfirmation)
                    }
                    Button(testOnly ? "Test Recovery" : "Create Library from Backup") {
                        focusedField = nil
                        cloud.restore(selected, provider: provider, recovery: recovery, code: code, vault: vault, testOnly: testOnly,
                                      newRecovery: testOnly ? nil : setup?.wrappedValue.recovery)
                        recovery = ""; code = ""; repeatCode = ""
                    }.disabled(vault.busy || recovery.isEmpty || (!testOnly && (setup?.wrappedValue.canCreate != true || !VaultCode.valid(code) || code != repeatCode)))
                    if !testOnly, let issue = setup?.wrappedValue.recoveryConfirmationIssue ?? SetupSession.calculatorCodeIssue(code, confirmation: repeatCode) {
                        Text(issue).font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
                    }
                } header: { Text("Unlock the source backup") } footer: {
                    Text(testOnly ? "Test Recovery checks the entire backup with its existing key. It does not add items or change any key."
                         : "Keep both keys: the old key for the source, and the new key for future backups.")
                }
            }
            Section {
                Text(cloud.phase)
                if cloud.running { ProgressView(); Button("Pause") { cloud.pause() } }
                if let error = cloud.error { Text(error).foregroundStyle(Calc84Palette.color(.muted)) }
            }
        }
        .navigationTitle(testOnly ? "Restore or Test" : "Restore Library").navigationBarTitleDisplayMode(.inline)
        .modifier(SetupKeyboard(focus: $focusedField))
        .onAppear { selected = nil; cloud.snapshots = []; cloud.nextPage = nil }
        .sheet(item: $review) { value in
            if let selected, testOnly, vault.unlocked {
                CloudRecoveryPicker(review: value, summary: selected, provider: provider)
            }
        }
        .onChange(of: vault.unlocked) { _, unlocked in
            if !unlocked { review = nil; recovery = ""; visit = UUID() }
        }
        .onDisappear { recovery = ""; code = ""; repeatCode = ""; review = nil; visit = UUID() }
    }
}

struct CloudItemStatusView: View {
    let item: VaultItem
    @EnvironmentObject private var cloud: CloudBackupModel
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var vault: VaultModel
    var body: some View {
        ThemedList {
            Section {
                Text(item.overviewName).font(.headline)
                if item.isDeletionProtected {
                    Text("Photo Lock blocks uploads to both services. Your saved choices apply again when you unlock this item.")
                        .font(.footnote)
                }
            }
            ForEach(CloudProvider.backupProviders) { provider in
                Section(provider.title) {
                    Text(cloud.itemStatus(item, provider: provider))
                    Toggle("Never upload to " + provider.title, isOn: Binding(
                        get: { vault.cloudPreferences[provider].blocked.contains(item.id) },
                        set: { value in
                            var policy = vault.cloudPreferences[provider]
                            if value { policy.blocked.insert(item.id); policy.selected.remove(item.id) }
                            else { policy.blocked.remove(item.id) }
                            Task { _ = await vault.saveCloudPolicy(policy, provider: provider) }
                        })).monochromeSwitch().disabled(vault.busy || item.deletedAt != nil)
                        .accessibilityIdentifier("backup.never." + provider.rawValue)
                    if vault.cloudPreferences[provider].mode == .manual {
                        Toggle("Include in manual backup", isOn: Binding(
                            // Cloud Lock preserves manual choices. Show only what can upload now.
                            get: { vault.cloudPreferences[provider].includes(item) },
                            set: { value in
                                var policy = vault.cloudPreferences[provider]
                                if value { policy.selected.insert(item.id) } else { policy.selected.remove(item.id) }
                                Task { _ = await vault.saveCloudPolicy(policy, provider: provider) }
                            })).monochromeSwitch()
                            .disabled(vault.busy || item.isDeletionProtected || item.deletedAt != nil || vault.cloudPreferences[provider].blocked.contains(item.id))
                            .accessibilityIdentifier("backup.manual." + provider.rawValue)
                    }
                    if let date = cloud.verifiedCopyDate(item, provider: provider) {
                        LabeledContent("Backup saved") { Text(date, format: .dateTime.month().day().hour().minute()) }
                    }
                }
            }
            Section { Text("Never Upload blocks future copies. Earlier copies stay in your account. Turning it off can resume automatic uploads. The saved date reflects the last completed backup, even if you later deleted it online.") }
        }.navigationTitle("Backup Status").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { cloud.refresh() }
    }
}
#endif
