#if os(iOS)
import SwiftUI
import CalcCore

struct ImportedOriginal {
    let vaultID: UUID
    let source: PhotoOriginal
}

enum PhotoOriginalRetentionReason: String, CaseIterable, Sendable {
    case additionalResources, removalUnavailable, sourceUnavailable, copyUnavailable

    var explanation: String {
        switch self {
        case .additionalResources: "Photos edits or additional versions need the original."
        case .removalUnavailable: "Photos doesn’t allow this original to be deleted."
        case .sourceUnavailable: "The original couldn’t be identified in Photos."
        case .copyUnavailable: "The saved copy couldn’t be matched to its original."
        }
    }
}

struct PhotoImportReview: Identifiable {
    let id = UUID()
    let imported: Int
    let requested: Int
    let originals: [ImportedOriginal]
    let retainedReasons: [PhotoOriginalRetentionReason]
    let importError: String?
    var backupProof: PhotoBackupProof? = nil
    var acknowledgementOnly = false
    var originalCount: Int { Set(originals.map { $0.source.identifier }).count }
    var keptCount: Int { imported - originals.count }
    var repeatedOriginalCount: Int { originals.count - originalCount }
}

/// Deletion rechecks committed copies before requesting Photos confirmation.
struct PhotoImportReviewView: View {
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @AppStorage(PhotoBackupProof.preference) private var requireBackup = false
    let review: PhotoImportReview
    let close: () -> Void
    @State private var error: String?
    @State private var deleting = false
    @State private var destination: CloudUploadDestination?
    @State private var showingCloud = false

    var body: some View {
        VStack(spacing: 20) {
            if review.acknowledgementOnly {
                Text("Originals Kept").font(.title2.bold())
                Text("Photos didn’t complete the deletion. Your imported copies are still in this library.")
                    .multilineTextAlignment(.center)
            } else {
                Text("\(review.imported.formatted()) \(review.imported == 1 ? "Snap Imported" : "Snaps Imported")")
                    .font(.title2.bold()).multilineTextAlignment(.center)
            }
            if review.imported < review.requested {
                let missing = review.requested - review.imported
                Text("\(missing) \(missing == 1 ? "item wasn't" : "items weren't") imported. Originals stay in Photos.")
                    .font(.subheadline).foregroundStyle(Calc84Palette.color(.muted))
            }
            if let importError = review.importError {
                Text(importError).font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
            }
            if review.keptCount > 0 {
                Text("Originals for \(review.keptCount.formatted()) imported \(review.keptCount == 1 ? "item will" : "items will") stay in Photos.")
                    .font(.subheadline).multilineTextAlignment(.center)
                DisclosureGroup("Why originals are staying") {
                    ForEach(PhotoOriginalRetentionReason.allCases, id: \.self) { reason in
                        let count = review.retainedReasons.filter { $0 == reason }.count
                        if count > 0 {
                            Text("\(count.formatted()) — \(reason.explanation)")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.font(.footnote).foregroundStyle(Calc84Palette.color(.muted))
            }
            if review.repeatedOriginalCount > 0 {
                Text("\(review.originals.count.formatted()) imported copies share \(review.originalCount.formatted()) \(review.originalCount == 1 ? "original" : "originals") in Photos.")
                    .font(.footnote).foregroundStyle(Calc84Palette.color(.muted)).multilineTextAlignment(.center)
            }
            if review.originalCount > 0 {
                if requireBackup {
                    backupControls
                } else {
                    Text("\(review.originalCount.formatted()) \(review.originalCount == 1 ? "original can" : "originals can") be removed from Photos.")
                        .font(.body).multilineTextAlignment(.center)
                }
                Text("Deleting from Photos also deletes from devices using iCloud Photos.")
                    .font(.footnote).foregroundStyle(Calc84Palette.color(.muted)).multilineTextAlignment(.center)
            }
            if deleting { ProgressView(vault.status) }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Button(review.acknowledgementOnly || review.originalCount > 0 ? "Keep Originals" : "Done", action: close)
                .buttonStyle(ImportButtonStyle()).disabled(vault.busy)
            if review.originalCount > 0 && (!requireBackup || vault.checkedDestination(for: review) != nil) {
                Button(role: .destructive) {
                    deleting = true
                    error = nil
                    Task {
                        error = await vault.deleteImportedOriginals(review)
                        deleting = false
                    }
                } label: {
                    Text("Delete \(review.originalCount.formatted()) \(review.originalCount == 1 ? "Original" : "Originals")")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.bordered).tint(.red)
                    .disabled(vault.busy)
                    .accessibilityIdentifier("import.deleteOriginals")
            }
        }.padding(24).frame(maxWidth: 360)
            .background(Calc84Palette.color(.surface), in: RoundedRectangle(cornerRadius: 26))
            .disabled(deleting).accessibilityAddTraits(.isModal)
            .sheet(isPresented: $showingCloud) {
                NavigationStack {
                    CloudBackupView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingCloud = false } } }
                }
            }
            .alert("Back up and verify?", isPresented: Binding(get: { destination != nil },
                    set: { if !$0 { destination = nil } }), presenting: destination) { choice in
                Button("Back Up and Verify") {
                    error = nil
                    Task { error = await vault.backUpBeforeRemovingOriginals(review, destination: choice) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { choice in
                Text(scope(for: choice))
            }
    }

    @ViewBuilder private var backupControls: some View {
        if cloud.running {
            ProgressView(cloud.phase, value: cloud.progress)
            Button("Pause") { cloud.pause() }
        } else if let provider = vault.checkedDestination(for: review) {
            Label("Checked these originals in \(provider.title)", systemImage: "checkmark.shield")
        } else {
            Text("Keep the originals until one cloud backup includes every item you plan to remove.")
                .font(.subheadline).multilineTextAlignment(.center)
            ForEach(CloudProvider.allCases) { provider in
                if cloud.backupConnections.contains(provider) {
                    if review.includingOriginals(in: vault.cloudPreferences[provider]) != nil {
                        Button("Back Up and Check in \(provider.title)") {
                            destination = cloud.destinationForReview(provider)
                        }.buttonStyle(.bordered).disabled(vault.busy)
                    } else {
                        Text("Never Upload excludes one or more originals from \(provider.title).").font(.footnote)
                    }
                }
            }
            if let notice = cloud.error { Text(notice).font(.footnote) }
            Button("Manage Cloud Backups") { showingCloud = true }.disabled(vault.busy)
        }
    }

    private func scope(for choice: CloudUploadDestination) -> String {
        let policy = vault.cloudPreferences[choice.provider]
        let count = review.includingOriginals(in: policy)?.itemIDs(in: vault.items).count ?? 0
        let change = policy.mode == .manual ? "Add these originals to your manual selection. " : ""
        return "\(choice.provider.title) · \(choice.email)\n\n\(change)Back up and download all \(count) eligible items to check them. This can use data. Deleting originals is a separate step."
    }
}
#endif
