#if os(iOS)
import SwiftUI
import CalcCore

private func storageSize(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

struct StorageOptimizerView: View {
    @EnvironmentObject private var vault: VaultModel
    @EnvironmentObject private var cloud: CloudBackupModel
    @State private var report: LibraryStorageReport?
    @State private var error: String?
    @State private var measurement = UUID()

    var body: some View {
        ThemedList {
            Section {
                NavigationLink {
                    ExactCopiesView()
                } label: {
                    SettingsRow("Find Exact Copies", symbol: "square.on.square",
                                detail: "Compare originals on this device and choose which copies to keep.")
                }.disabled(vault.busy || !vault.unlocked)
            } footer: {
                if vault.busy { Text("Wait for the current library operation to finish before scanning.") }
            }
            if let report {
                ForEach(CloudProvider.backupProviders) { provider in
                    let policy = vault.cloudPreferences[provider]
                    let forecast = CloudStorageForecast(items: vault.items, report: report, policy: policy,
                                                        receipt: cloud.receipt(for: provider), libraryID: cloud.libraryID)
                    ProviderForecast(provider: provider, forecast: forecast, emptyLibrary: vault.items.isEmpty,
                                     automatic: policy.mode == .automatic,
                                     approved: cloud.backupConnections.contains(provider))
                }
                let copies = AutomaticFolderBackups.retainedCount
                let payload = report.resourceBytes.values.reduce(Int64(0), +)
                Section {
                    LabeledContent("One full copy", value: storageSize(payload))
                    LabeledContent("\(copies) automatic copies", value: storageSize(payload * Int64(copies)))
                    LabeledContent("During replacement", value: storageSize(payload * Int64(copies + 1)))
                } header: {
                    Text("iCloud Drive & Files")
                } footer: {
                    Text("Estimated encrypted file sizes include Recently Deleted and all cloud exclusions. The folder needs room for a new copy before rotating older ones. Catalogs, manual saves and delayed cleanup can require additional space.")
                }
            } else if let error {
                Section {
                    Text(error)
                    Button("Retry Measurement") { measurement = UUID() }
                }
            } else {
                ProgressView("Measuring encrypted files…")
            }
        }
        .navigationTitle("Storage Optimizer").navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear { cloud.refresh() }
        .onChange(of: vault.items) { _, _ in report = nil; measurement = UUID() }
        .task(id: measurement) {
            let ticket = vault.generation
            error = nil
            do {
                let result = try await vault.engine.storageReport()
                guard !Task.isCancelled, vault.unlocked, ticket == vault.generation else { return }
                report = result
            } catch {
                guard !Task.isCancelled, vault.unlocked, ticket == vault.generation else { return }
                self.error = error.localizedDescription
            }
        }
    }
}

private struct ProviderForecast: View {
    let provider: CloudProvider
    let forecast: CloudStorageForecast
    let emptyLibrary: Bool
    let automatic: Bool
    let approved: Bool
    @State private var freeGB = ""
    @Environment(\.locale) private var locale

    var body: some View {
        Section {
            if !approved {
                Label("Planning only. Uploads are off.", systemImage: "icloud.slash")
                    .font(.subheadline)
            }
            if forecast.missingCount > 0 {
                Text("Couldn’t measure all selected files. Check the library before relying on a forecast.")
            } else if emptyLibrary {
                Text("Add photos or files to your library to estimate storage.")
            } else if forecast.eligibleCount == 0 {
                Text(automatic
                     ? "No eligible items. Review your settings for \(provider.title) under Cloud Copies."
                     : "No eligible items. In Cloud Copies, open \(provider.title) and tap Choose Items.")
            } else {
                LabeledContent("Outside last backup", value: storageSize(forecast.pendingBytes))
                LabeledContent("Imported in 30 days", value: storageSize(forecast.recentBytes))
                LabeledContent("Free space (GB)") {
                    TextField("Enter GB", text: $freeGB).multilineTextAlignment(.trailing)
                        .keyboardType(.decimalPad).accessibilityLabel("\(provider.title) free space in GB")
                }
                if !freeGB.isEmpty {
                    Text(estimate).font(.headline).accessibilityIdentifier("storage.forecast." + provider.rawValue)
                }
            }
        } header: {
            Text("\(provider.title) forecast")
        } footer: {
            if forecast.eligibleCount > 0 && forecast.missingCount == 0 {
                Text("Enter the free space shown in \(provider.title). The estimate reserves space for items outside the last completed backup, then uses 30 days of \(automatic ? "eligible" : "manually selected") imports. Catalogs, other files and unusual import batches can change the result. This value stays on this screen.")
            }
        }
    }

    private var estimate: String {
        guard let bytes = CloudStorageForecast.bytes(fromGB: freeGB, locale: locale) else {
            return "Enter a nonnegative number in GB."
        }
        switch forecast.estimate(freeBytes: bytes) {
        case .incomplete: return "Storage estimate unavailable."
        case .shortfall(let amount): return "About \(storageSize(amount)) more needed for the next backup."
        case .full: return "No room left for additional files."
        case .noRecentActivity: return "No recent imports to estimate a growth rate."
        case .days(let days):
            if days < 1 { return "Less than one day of space left." }
            if days >= 3650 { return "Over 10 years at this rate." }
            if days >= 60 { return "About \(Int((days / 30).rounded())) months left." }
            let whole = Int(days.rounded())
            return "About \(whole) \(whole == 1 ? "day" : "days") left."
        }
    }
}

enum CopyReviewLabel {
    static func policy(_ policy: CloudBackupPolicy, item: VaultItem) -> String {
        switch BackupSelectionSummary.Exclusion(item, policy: policy) {
        case .neverUpload: return "Never Upload"
        case .photoLock: return "paused by Photo Lock"
        case nil: return policy.includes(item) ? "eligible" : "not selected"
        }
    }

    static func title(_ item: VaultItem, number: Int, covered: Bool) -> String {
        guard covered else { return item.overviewName }
        let kind = item.isVideoPreview ? "video" : "photo"
        return item.isPreviewHidden ? "Copy \(number) · Hidden \(kind)" : "Copy \(number) · Matches a hidden \(kind)"
    }
}

private struct ExactCopiesView: View {
    @EnvironmentObject private var vault: VaultModel
    @State private var review: DuplicateReview?
    @State private var request: UUID? = UUID()
    @State private var scanning = false
    @State private var notice: String?
    @State private var selected = Set<UUID>()
    @State private var confirming = false
    @State private var preview: VaultItem?

    var body: some View {
        ThemedList {
            if let review, !review.groups.isEmpty {
                Section {
                    if let bytes = review.overviewSavings {
                        LabeledContent("Possible savings", value: storageSize(bytes))
                    } else {
                        Text("If one preview is hidden, all matching copies are covered here. Tap a cover to review a copy. Sizes stay hidden.")
                    }
                    if let bytes = review.overviewSavings(for: selected) {
                        LabeledContent("Selected", value: storageSize(bytes))
                    } else {
                        LabeledContent("Selected", value: selected.count.formatted())
                    }
                } footer: {
                    Text("Original bytes match, including Live Photo motion. Dates, favorites, albums, tags and backup choices stay with each copy. Keep at least one per group. Only permanent deletion frees space.")
                }
                ForEach(review.groups) { group in
                    duplicateSection(group, review: review)
                }
            } else if scanning {
                Section {
                    ProgressView("Checking originals and motion…")
                    Button("Cancel Scan", role: .cancel) { request = nil }
                        .disabled(request == nil)
                }
            } else {
                Section {
                    if let notice {
                        Text(notice)
                    } else if review != nil {
                        Label("No exact copies found", systemImage: "checkmark.circle")
                    }
                    Button("Scan Again") { request = UUID() }.disabled(vault.busy)
                }
            }
        }
        .navigationTitle("Exact Copies").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !selected.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear Selection") { selected = [] }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Move \(selected.count) to Recently Deleted", role: .destructive) {
                        confirming = true
                    }.disabled(vault.busy || !vault.unlocked)
                }
            }
        }
        .photoSafetyAlert("Move \(selected.count) selected copies to Recently Deleted?",
                          isPresented: $confirming, presenting: selected, action: { _ in "Move" }, message: { ids in
            guard let review else { return "You can restore these items from Recently Deleted." }
            let space = review.overviewSavings(for: ids).map {
                "You can recover about \(storageSize($0)) after permanently deleting these copies."
            } ?? "You can restore these copies from Recently Deleted."
            return space + " The copies you keep retain their own backup settings. Older cloud backups stay unchanged."
        }) { ids in
            if ids == selected { move() }
        }
        .sheet(item: $preview) { item in
            if let group = review?.groups.first(where: { $0.copies.contains(item) }) {
                if group.coversPreviews && group.copies.contains(where: { !$0.isPreviewHidden }) {
                    // Swiping into a normally visible copy would bypass the group's cover.
                    CoveredCopyPreview(item: item, generation: vault.generation)
                } else {
                    LargestItemPreview(items: group.copies, initial: item.id)
                }
            }
        }
        .onChange(of: vault.items) { _, _ in
            clear()
            notice = "The library changed. Scan again for current matches."
        }
        .onChange(of: vault.unlocked) { _, unlocked in if !unlocked { clear() } }
        .task(id: request) {
            if let request, review == nil || review?.groups.isEmpty == true {
                await scan(request)
            }
        }
    }

    private func duplicateSection(_ group: DuplicateReview.Match, review: DuplicateReview) -> some View {
        let remaining = group.copies.filter { !selected.contains($0.id) }.count
        return Section {
            ForEach(Array(group.copies.enumerated()), id: \.element.id) { offset, copy in
                let keeper = remaining == 1 && !selected.contains(copy.id)
                let title = CopyReviewLabel.title(copy, number: offset + 1, covered: group.coversPreviews)
                HStack(spacing: 12) {
                    Button { preview = copy } label: {
                        Group {
                            if group.coversPreviews { HiddenCover() }
                            else { LibraryThumbnail(item: copy, engine: vault.engine) }
                        }
                        .frame(width: 60, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.borderless).accessibilityLabel("Preview \(title)")
                    Toggle(isOn: choice(copy.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).fixedSize(horizontal: false, vertical: true)
                            if !group.coversPreviews {
                                Text(copy.added, format: .dateTime.year().month().day().hour().minute()).font(.caption)
                                Text(storageSize(review.savings(for: [copy.id]))).font(.caption)
                                if copy.favorite == true { Label("Favorite", systemImage: "heart.fill").font(.caption) }
                                if !copy.albumNames.isEmpty { Text(copy.albumNames.joined(separator: ", ")).font(.caption) }
                                if let tags = copy.tags, !tags.isEmpty { Text(tags.joined(separator: ", ")).font(.caption) }
                                Text(backupSummary(copy)).font(.caption)
                            }
                            if copy.isDeletionProtected { Label("Protected", systemImage: "lock.fill").font(.caption) }
                            else if keeper { Text("Keep one copy").font(.caption.bold()) }
                        }
                    }.disabled(keeper || copy.isDeletionProtected || vault.busy)
                    .accessibilityHint("Select this copy to move it to Recently Deleted.")
                }
            }
        } header: {
            if let bytes = group.overviewSavings {
                Text("\(group.copies.count) copies · up to \(storageSize(bytes))")
            } else {
                Text("\(group.copies.count) copies")
            }
        }
    }

    private func backupSummary(_ item: VaultItem) -> String {
        CloudProvider.backupProviders.map { provider in
            let policy = vault.cloudPreferences[provider]
            return provider.title + " " + CopyReviewLabel.policy(policy, item: item)
        }.joined(separator: " · ")
    }

    private func choice(_ id: UUID) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { value in
            if value { selected.insert(id) } else { selected.remove(id) }
        })
    }

    private func clear() {
        selected = []; review = nil; preview = nil; confirming = false; request = nil
    }

    @MainActor private func scan(_ id: UUID) async {
        guard !vault.busy, vault.unlocked else { notice = "Wait for the current operation, then scan again."; return }
        let ticket = vault.generation
        let token = vault.beginOperation()
        scanning = true; notice = nil; review = nil; selected = []
        defer { scanning = false; vault.endOperation(token) }
        do {
            let matches = try await vault.engine.duplicates()
            try Task.checkCancellation()
            let report = try await vault.engine.storageReport()
            try Task.checkCancellation()
            guard vault.unlocked, ticket == vault.generation, request == id else { return }
            review = try DuplicateReview(groups: matches, items: vault.items, report: report)
        } catch {
            guard vault.unlocked, ticket == vault.generation else { return }
            notice = Task.isCancelled ? "Scan canceled. No items changed." : error.localizedDescription
        }
    }

    private func move() {
        let ticket = vault.generation
        Task { @MainActor in
            guard vault.unlocked, !vault.busy, ticket == vault.generation, let review else { return }
            do {
                let items = try review.itemsToMove(selected, current: vault.items)
                await vault.updateMany(items, deleted: true)
            } catch {
                clear()
                notice = "The selection changed. Scan again before moving any copies."
            }
        }
    }
}

/// A visible item that matches a hidden copy also needs consent in this context.
/// Actual hidden items still use MediaBrowser's own visit and playback guards.
private struct CoveredCopyPreview: View {
    let item: VaultItem
    let generation: UUID
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var visit: RevealVisit?

    private var current: Bool {
        vault.unlocked && vault.generation == generation && vault.items.contains(item)
    }

    var body: some View {
        let approval = RevealVisit(itemID: item.id, generation: generation)
        if !current {
            HiddenCover().ignoresSafeArea()
        } else if item.isPreviewHidden || vault.revealForSession || visit == approval {
            LargestItemPreview(items: [item], initial: item.id)
        } else {
            RevealPrompt(video: item.isVideoPreview, accept: { remember in
                guard current, vault.permitsOverview(item.id, generation: generation) else { return }
                if remember { vault.rememberReveal(generation: generation) }
                visit = approval
            }, cancel: { dismiss() })
        }
    }
}
#endif
