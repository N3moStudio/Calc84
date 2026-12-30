#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

enum BackupCreationDate {
    static func label(_ value: Date?) -> String {
        guard let value else { return "Backup date unavailable" }
        return "Backup created \(value.formatted(date: .abbreviated, time: .shortened))"
    }
}

/// Each file gets a distinct source identity even for two snapshots of the same library.
final class VerifiedBackup: Identifiable, Sendable {
    let id: UUID
    let source: ReviewSource
    let name: String
    let backupCreatedAt: Date?
    let shortDate: String?
    let engine: VaultEngine
    let partial: Bool
    let spare: Bool
    let original: URL?
    init(root: URL, access: VaultCredential, engine: VaultEngine, file: BackupSelection,
         partial: Bool, spare: Bool, backupCreatedAt: Date?) {
        let token = UUID()
        id = token
        source = ReviewSource(id: token, root: root, credential: access)
        name = file.displayName
        // Files can rename or redownload a copy long after the actual export.
        self.backupCreatedAt = backupCreatedAt
        shortDate = backupCreatedAt?.formatted(.dateTime.month(.abbreviated).day())
        self.engine = engine
        self.partial = partial
        self.spare = spare
        original = file.sourceURL
    }
    deinit {
        let staged = engine, folder = source.root
        Task {
            await staged.lock()
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

@MainActor
final class BackupBatch: ObservableObject {
    @Published private(set) var files: [VerifiedBackup] = []
    @Published private(set) var plan: ImportReview?
    @Published private(set) var checking = false
    @Published private(set) var selected = Set<ReviewItemID>()
    @Published private(set) var skip = true
    @Published private(set) var organization: BackupOrganizationPreview?
    @Published private(set) var refreshingOrganization = false
    private var refresh: Task<Void, Never>?
    private var generation = UUID()

    // The engine only prepares details when every match has an active local original.
    // An empty selection by itself never authorizes a change.
    var missingDetails: BackupMissingDetails? {
        guard skip, selected.isEmpty, !checking, !refreshingOrganization else { return nil }
        return plan?.missingDetails
    }

    private static func preview(_ plan: ImportReview, selected: Set<ReviewItemID>,
                                skip: Bool) async -> BackupOrganizationPreview? {
        let work = Task.detached(priority: .userInitiated) {
            plan.organizationPreview(selected: selected, skipDuplicates: skip)
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }

    func append(_ file: VerifiedBackup, to engine: VaultEngine) async throws {
        try await append(contentsOf: [file], to: engine)
    }

    func append(contentsOf additions: [VerifiedBackup], to engine: VaultEngine) async throws {
        guard !checking, !additions.isEmpty else { throw VaultError.changed }
        guard files.count + additions.count <= 32 else { throw BackupPartError.tooManyBackups }
        let token = generation
        checking = true
        defer { if generation == token { checking = false } }
        let next = files + additions
        let updated = try await engine.reviewBackups(next.map(\.source))
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        let sources = Set(updated.incoming.compactMap(\.source))
        guard additions.allSatisfy({ sources.contains($0.id) }) else { throw EmptyBackup() }
        let previous = plan?.incoming ?? []
        let selection = selected.intersection(updated.incoming).union(updated.suggested.subtracting(previous))
        let preview = await Self.preview(updated, selected: selection, skip: skip)
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        refresh?.cancel()
        refreshingOrganization = false
        organization = preview
        selected = selection
        files = next
        plan = updated
    }
    struct EmptyBackup: LocalizedError {
        var errorDescription: String? { "This backup has no active items to import." }
    }
    func setSkipping(_ enabled: Bool) {
        guard !checking, skip != enabled else { return }
        if enabled, let plan {
            selected = Set(plan.matches.compactMap { match in
                guard !match.hasLocal, match.copies.contains(where: { selected.contains($0.id) }) else { return nil }
                return match.copies.first?.id
            })
        }
        skip = enabled
        refreshOrganization()
    }
    func toggle(_ copy: ReviewCopy, in match: ReviewMatch) {
        guard !checking, !copy.local else { return }
        if selected.remove(copy.id) == nil {
            if skip && (match.hasLocal || match.copies.first?.id != copy.id) { return }
            selected.insert(copy.id)
        }
        refreshOrganization()
    }
    private func refreshOrganization() {
        refresh?.cancel()
        guard let plan, !selected.isEmpty else {
            organization = nil
            refreshingOrganization = false
            return
        }
        // Preserve the row's space until the new counts arrive. Never open a
        // preview for an earlier selection, or publish into a cleared review.
        refreshingOrganization = true
        refresh = Task { [weak self, selected, skip] in
            let preview = await Self.preview(plan, selected: selected, skip: skip)
            guard let self, !Task.isCancelled else { return }
            self.organization = preview
            self.refreshingOrganization = false
        }
    }
    func clear() {
        generation = UUID()
        refresh?.cancel(); refresh = nil
        refreshingOrganization = false; organization = nil
        files = []; plan = nil; selected = []; skip = true; checking = false
    }
}

struct BackupReviewGrid: View {
    @ObservedObject var batch: BackupBatch
    let plan: ImportReview
    let engine: VaultEngine
    let add: () -> Void
    let apply: (BackupReviewAction) -> Void
    let cancel: () -> Void
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var vault: VaultModel
    private struct PreviewSession: Identifiable {
        enum Kind { case organization, details }
        let id = UUID()
        let kind: Kind
        let generation: UUID
        let sources: [UUID]
    }
    @State private var previewSession: PreviewSession?
    private var accent: Color { Calc84Palette.color(.accent, theme: theme) }
    @State private var filter = ""
    @State private var newest = true
    private var canvas: Color { Calc84Palette.color(.canvas, theme: theme) }
    private var ink: Color { Calc84Palette.color(.text, theme: theme) }
    private var muted: Color { Calc84Palette.color(.muted, theme: theme) }

    struct Row: Identifiable {
        let id: String
        let startsDay: Bool
        var date: Date?
        var groups: [ReviewMatch]
        var count: Int { groups.reduce(0) { $0 + $1.copies.count } }
        var importing = 0
    }
    private func visible(_ match: ReviewMatch) -> Bool {
        if filter.isEmpty { return true }
        if filter == "Favs" { return match.copies.contains { !$0.local && $0.item.favorite == true } }
        guard let first = match.copies.first, let kind = UTType(first.item.contentType) else { return false }
        return kind.conforms(to: filter == "Videos" ? .movie : .image)
    }
    static func rows(_ matches: [ReviewMatch], columns: Int, selected: Set<ReviewItemID>,
                     calendar: Calendar = .current, visible: (ReviewMatch) -> Bool) -> [Row] {
        var output = [Row]()
        var lastDay: Date?
        var start = 0
        for match in matches where visible(match) {
            let day = calendar.startOfDay(for: match.date)
            if day != lastDay { start = output.count }
            if let last = output.last, day == lastDay, last.count + match.copies.count <= columns {
                output[output.count - 1].groups.append(match)
            } else {
                output.append(Row(id: match.id, startsDay: day != lastDay, groups: [match]))
            }
            // A day can span several rows. Only an independently visible
            // group in the current filter can supply its date.
            if !match.concealedInOverview { output[start].date = day }
            output[start].importing += match.copies.filter { selected.contains($0.id) }.count
            lastDay = day
        }
        return output
    }

    var body: some View {
        GeometryReader { geometry in
            gallery(in: geometry.size)
        }
        .background(canvas.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { sourceMenu }
        }
        .onReceive(vault.privacyInterruption) { _ in previewSession = nil }
        .sheet(item: $previewSession) { session in
            if isCurrent(session) {
                switch session.kind {
                case .organization:
                    if !batch.refreshingOrganization, let preview = batch.organization {
                        BackupOrganizationSheet(preview: preview)
                            .presentationDetents(type.isAccessibilitySize ? [.large] : [.medium, .large])
                            .presentationDragIndicator(.visible)
                    }
                case .details:
                    if let details = batch.missingDetails {
                        BackupRestoreSheet(details: details) {
                            guard isCurrent(session), !vault.busy, batch.missingDetails == details else { return }
                            previewSession = nil
                            apply(.restoreDetails)
                        }
                        .disabled(vault.busy)
                    }
                }
            }
        }
    }

    private func present(_ kind: PreviewSession.Kind) {
        guard phase == .active, vault.unlocked, !vault.busy, previewSession == nil else { return }
        previewSession = PreviewSession(kind: kind, generation: vault.generation, sources: batch.files.map(\.id))
    }

    private func isCurrent(_ session: PreviewSession) -> Bool {
        phase == .active && vault.unlocked && session.generation == vault.generation &&
            session.id == previewSession?.id && session.sources == batch.files.map(\.id)
    }

    private var sourceMenu: some View {
        Menu {
            Button("Add another backup", systemImage: "plus", action: add)
                .disabled(batch.files.count >= 32)
            Section("In this review") {
                ForEach(Array(batch.files.enumerated()), id: \.element.id) { index, file in
                    Text(verbatim: "\(index + 1)  \(file.name)\n\(BackupCreationDate.label(file.backupCreatedAt))")
                }
            }
        } label: {
            Text(batch.files.count == 1 ? "1 backup" : "\(batch.files.count) backups")
                .font(.subheadline.bold()).frame(minHeight: 44)
        }.accessibilityIdentifier("backup.more")
    }

    private func gallery(in size: CGSize) -> some View {
        let columns: Int = type.isAccessibilitySize ? 2 : max(4, Int(size.width / 124))
        let side: CGFloat = max(44, (size.width - CGFloat(columns - 1)) / CGFloat(columns))
        let sections = Self.rows(newest ? plan.matches : Array(plan.matches.reversed()),
                                 columns: columns, selected: batch.selected, visible: visible)
        let stacked = type >= .xxLarge || size.width < 360
        let floating = !type.isAccessibilitySize && size.height >= (stacked ? 420 : 300)
        // Reserve the footer's full height. Thumbnails, source labels
        // and badges should scroll to the edge of the controls, never
        // behind them or into the Home indicator below them.
        return VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    filters
                    if batch.files.count == 1, let file = batch.files.first, vault.unlocked, phase == .active {
                        Text(BackupCreationDate.label(file.backupCreatedAt))
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .accessibilityIdentifier("backup.created")
                    }
                    if let preview = batch.organization, vault.unlocked, phase == .active {
                        BackupOrganizationRow(preview: preview) {
                            if !batch.refreshingOrganization { present(.organization) }
                        }
                        .disabled(batch.refreshingOrganization)
                        .accessibilityHidden(batch.refreshingOrganization)
                    }
                    if sections.isEmpty {
                        ContentUnavailableView("No matching items", systemImage: "photo.on.rectangle",
                            description: Text("Tap the selected filter to show all items."))
                    }
                    ForEach(sections) { row in
                        groupRow(row, columns: columns, side: side)
                    }
                    if !floating { dock(stacked: stacked) }
                }
            }.clipped()
            if floating { dock(stacked: stacked) }
        }
    }

    @ViewBuilder private func groupRow(_ row: Row, columns: Int, side: CGFloat) -> some View {
        if row.startsDay {
            HStack {
                Text(row.date?.formatted(date: .long, time: .omitted) ?? "Hidden")
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                Text("\(row.importing) to import").font(.footnote).foregroundStyle(muted)
            }.padding(.horizontal, 14).frame(minHeight: 44)
        }
        if row.count > columns {
            ScrollView(.horizontal) { strip(row, side: side) }
        } else { strip(row, side: side) }
    }

    private var filters: some View {
        let total = plan.matches.filter { visible($0) }.reduce(0) { $0 + $1.copies.filter { !$0.local }.count }
        let count = Text(total == 1 ? "1 Snap" : "\(total) Snaps").font(.subheadline.weight(.semibold))
        let order = Button {
            newest.toggle()
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.title3).frame(width: 44, height: 44)
        }.accessibilityLabel(newest ? "Sort oldest first" : "Sort newest first")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                count.fixedSize(); Spacer(minLength: 0); filterButtons.fixedSize(); order
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack { count; Spacer(); order }
                ScrollView(.horizontal) { filterButtons.fixedSize() }
            }
        }.foregroundStyle(ink).padding(.horizontal, 14).padding(.vertical, 4)
            .overlay(alignment: .bottom) { Rectangle().fill(ink.opacity(0.12)).frame(height: 0.5) }
    }

    private var filterButtons: some View {
        HStack(spacing: Calc84Layout.filterSpacing) {
            ForEach(["Photos","Videos","Favs"], id: \.self) { label in
                let active = filter == label
                Button { filter = active ? "" : label } label: {
                    Text(label).font(.subheadline.weight(active ? .bold : .medium))
                        .padding(.horizontal, 9).padding(.vertical, 6)
                        .foregroundStyle(Calc84Palette.color(active ? .onAccent : .text, theme: theme))
                        .background(Calc84Palette.color(active ? .accent : .surface, theme: theme), in: Capsule())
                        .overlay { Capsule().strokeBorder(ink.opacity(active ? 0 : 0.22)) }
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(CalcKeyStyle()).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func dock(stacked: Bool) -> some View {
        let skipped = batch.skip ? plan.skippedDuplicateCount(for: batch.selected) : 0
        let actions = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: 6) {
            Toggle(isOn: Binding(get: { batch.skip }, set: batch.setSkipping)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Skip exact duplicates").font(.headline)
                    if !batch.skip {
                        Text("Tap each copy you want to keep.").font(.footnote).foregroundStyle(ink)
                    } else if batch.missingDetails == nil && skipped > 0 {
                        Text(BackupOrganizationPreview.skippedSummary(skipped))
                            .font(.footnote).foregroundStyle(ink)
                    }
                }.fixedSize(horizontal: false, vertical: true)
            }.monochromeSwitch().frame(minHeight: 44).padding(.horizontal, 8)
                .accessibilityIdentifier("backup.skip")
            actions {
                Button(role: .cancel, action: cancel) {
                    Text("Cancel Review").font(.body.weight(.medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .frame(maxWidth: stacked ? .infinity : nil, minHeight: 50)
                        .foregroundStyle(ink).background(ink.opacity(0.1), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).accessibilityIdentifier("backup.cancelReview")
                if batch.missingDetails != nil {
                    Button("See What’s Missing") { present(.details) }
                        .buttonStyle(ImportButtonStyle()).accessibilityIdentifier("backup.seeMissing")
                } else {
                    Button(batch.selected.count == 1 ? "Import 1 item" : "Import \(batch.selected.count) items") {
                        apply(.items)
                    }
                    .buttonStyle(ImportButtonStyle()).accessibilityIdentifier("backup.apply")
                    .disabled(batch.selected.isEmpty)
                }
            }
        }.padding(11)
            .modifier(Calc84Glass(tint: .rose, shape: RoundedRectangle(cornerRadius: 30), interactive: false))
            .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private func strip(_ row: Row, side: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 1) {
            ForEach(row.groups) { group in
                HStack(alignment: .top, spacing: 1) {
                    ForEach(group.copies) { copy in
                        tile(copy, group: group, side: side)
                    }
                }.overlay(alignment: .top) {
                    if group.copies.count > 1 {
                        let local = group.copies.first?.item.deletedAt == nil ? "Already in Library" : "Recently Deleted"
                        Text(group.hasLocal ? local : "Duplicate")
                            .font(.caption.weight(.bold)).foregroundStyle(ink)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(canvas.opacity(0.95), in: Capsule())
                            .padding(.top, 8).allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private func sourceName(_ file: VerifiedBackup, number: Int) -> String {
        if batch.files.count > 1, let date = file.shortDate,
           batch.files.filter({ $0.shortDate == date }).count == 1 {
            return date + " backup"
        }
        return "Backup \(number)"
    }

    private func tile(_ copy: ReviewCopy, group: ReviewMatch, side: CGFloat) -> some View {
        let index = batch.files.firstIndex { $0.id == copy.id.source }
        let source = index.map { sourceName(batch.files[$0], number: $0 + 1) } ?? "Your Library"
        let selected = copy.local || batch.selected.contains(copy.id)
        let locked = copy.local || (batch.skip && group.copies.first?.id != copy.id)
        let kind = UTType(copy.item.contentType)
        let movie = kind?.conforms(to: .movie) == true
        let media = movie || kind?.conforms(to: .image) == true
        let concealed = group.concealedInOverview
        let label = concealed ? (movie ? "Hidden video" : "Hidden photo") : copy.item.overviewName
        let showFavorite = !concealed && group.copies.count == 1 && copy.item.favorite == true
        let height = side / 0.62
        return VStack(alignment: .center, spacing: 0) {
            Button { batch.toggle(copy, in: group) } label: {
                ZStack(alignment: .bottomTrailing) {
                    if concealed {
                        HiddenCover().frame(width: side, height: height)
                    } else if media {
                        LibraryThumbnail(item: copy.item, engine: index.map { batch.files[$0].engine } ?? engine)
                            .frame(width: side, height: height)
                    } else {
                        Image(systemName: "doc.fill").font(.title2).frame(width: side, height: height)
                            .background(Calc84Palette.color(.surface, theme: theme))
                    }
                    if movie && !concealed {
                        Text(duration(copy.item.duration)).font(.caption.bold()).foregroundStyle(.white)
                            .shadow(radius: 2).padding(6).frame(width: side, height: height, alignment: .bottomLeading)
                    }
                    if showFavorite {
                        Image(systemName: "heart.fill").font(.subheadline).foregroundStyle(.white)
                            .padding(5).background(Color(white: 0.18), in: Circle())
                            .padding(4).frame(width: side, height: height, alignment: .topLeading)
                    }
                    Image(systemName: "checkmark").opacity(selected ? 1 : 0)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
                        .frame(width: 22, height: 22)
                        .background(selected ? accent : Color.black.opacity(0.35), in: Circle())
                        .overlay { Circle().strokeBorder(.white, lineWidth: 1) }.shadow(radius: 1).padding(9)
                }.clipped().contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(locked)
                .accessibilityLabel(showFavorite ? "\(label), Favorite, \(source)" : "\(label), \(source)")
                .accessibilityValue(copy.local ? "Kept" : selected ? "Selected" : "Not selected")
            Text(source).fontWeight(selected ? .bold : .medium).foregroundStyle(copy.local ? accent : ink)
                .frame(minHeight: 26).multilineTextAlignment(.center)
            if !media {
                Text(label).lineLimit(3).truncationMode(.middle).multilineTextAlignment(.center)
                    .padding(.horizontal, 6).padding(.vertical, 4)
            }
        }.font(.caption).frame(width: side)
    }

    private func duration(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0, value < Double(Int.max) else { return "Video" }
        return String(format: "%d:%02d", Int(value) / 60, Int(value) % 60)
    }
}
#endif
