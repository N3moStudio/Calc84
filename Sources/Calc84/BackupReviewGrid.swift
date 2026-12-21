#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

/// Each file gets a distinct source identity even for two snapshots of the same library.
final class VerifiedBackup: Identifiable, Sendable {
    let id: UUID
    let source: ReviewSource
    let name: String
    let engine: VaultEngine
    let partial: Bool
    let spare: Bool
    let original: URL?
    init(root: URL, access: VaultCredential, engine: VaultEngine, file: BackupSelection, partial: Bool, spare: Bool) {
        let token = UUID()
        id = token
        source = ReviewSource(id: token, root: root, credential: access)
        name = file.displayName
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
    private var generation = UUID()
    func append(_ file: VerifiedBackup, to engine: VaultEngine) async throws {
        guard !checking else { throw VaultError.changed }
        let token = generation
        checking = true
        defer { if generation == token { checking = false } }
        let next = files + [file]
        let updated = try await engine.reviewBackups(next.map(\.source))
        try Task.checkCancellation()
        guard generation == token else { throw CancellationError() }
        guard updated.incoming.contains(where: { $0.source == file.id }) else { throw EmptyBackup() }
        let previous = plan?.incoming ?? []
        selected = selected.intersection(updated.incoming).union(updated.suggested.subtracting(previous))
        files = next
        plan = updated
    }
    struct EmptyBackup: LocalizedError {
        var errorDescription: String? { "This backup has no active items to import." }
    }
    func setSkipping(_ enabled: Bool) {
        if enabled, let plan { selected = plan.limitingDuplicates(selected) }
        skip = enabled
    }
    func toggle(_ copy: ReviewCopy, in match: ReviewMatch) {
        guard !copy.local else { return }
        if selected.remove(copy.id) != nil { return }
        if skip && (match.hasLocal || match.copies.contains { selected.contains($0.id) }) { return }
        selected.insert(copy.id)
    }
    func clear() {
        generation = UUID()
        files = []; plan = nil; selected = []; skip = true; checking = false
    }
}

struct BackupReviewGrid: View {
    @ObservedObject var batch: BackupBatch
    let plan: ImportReview
    let engine: VaultEngine
    let add: () -> Void
    let apply: () -> Void
    let cancel: () -> Void
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var type
    private var accent: Color { Calc84Palette.color(.accent, theme: theme) }
    private var columns: Int { type.isAccessibilitySize ? 2 : 4 }

    private struct Row: Identifiable {
        let id: String
        let date: Date?
        var groups: [ReviewMatch]
        var count: Int { groups.reduce(0) { $0 + $1.copies.count } }
    }
    private func rows() -> [Row] {
        var output = [Row]()
        let calendar = Calendar.current
        var lastDay: Date?
        for match in plan.matches {
            let day = calendar.startOfDay(for: match.date)
            if let last = output.last, day == lastDay, last.count + match.copies.count <= columns {
                output[output.count - 1].groups.append(match)
            } else {
                output.append(Row(id: match.id, date: day == lastDay ? nil : day, groups: [match]))
            }
            lastDay = day
        }
        return output
    }

    var body: some View {
        GeometryReader { size in
            let side = max(44, (size.size.width - 32 - CGFloat(columns - 1) * 6) / CGFloat(columns))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack { summary; Spacer(); addButton }
                        VStack(alignment: .leading) { summary; addButton }
                    }
                    ForEach(Array(batch.files.enumerated()), id: \.element.id) { index, file in
                        Text("\(index + 1)  \(file.name)").font(.caption).foregroundStyle(.secondary)
                            .lineLimit(2).truncationMode(.middle)
                    }
                    ForEach(rows()) { row in
                        if let date = row.date {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .font(.headline).padding(.top, 4).accessibilityAddTraits(.isHeader)
                        }
                        if row.count > columns {
                            ScrollView(.horizontal) { strip(row, side: side) }
                        } else { strip(row, side: side) }
                    }
                    Button("Cancel Review", role: .cancel, action: cancel).frame(minHeight: 44)
                }.padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Toggle("Skip exact duplicates", isOn: Binding(get: { batch.skip }, set: batch.setSkipping))
                    .font(.subheadline.weight(.semibold)).tint(accent)
                    .accessibilityIdentifier("backup.skip")
                if batch.selected.isEmpty {
                    Text("Nothing selected. Turn off skipping to keep extra copies.").font(.footnote)
                }
                Button(batch.selected.count == 1 ? "Import 1 item" : "Import \(batch.selected.count) items", action: apply)
                    .buttonStyle(ImportButtonStyle()).accessibilityIdentifier("backup.apply")
                    .disabled(batch.selected.isEmpty)
            }.padding(14)
                .modifier(Calc84Glass(tint: .rose, shape: RoundedRectangle(cornerRadius: 26), interactive: false))
                .padding(.horizontal, 12).padding(.bottom, 4)
        }
    }

    private var summary: some View {
        Text(batch.files.count == 1 ? "1 backup" : "\(batch.files.count) backups")
            .font(.title3.bold()).fixedSize(horizontal: true, vertical: false)
    }
    private var addButton: some View {
        Button("Add another", systemImage: "plus", action: add)
            .frame(minHeight: 44).accessibilityIdentifier("backup.more").disabled(batch.files.count >= 32)
    }
    private func strip(_ row: Row, side: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(row.groups) { group in
                ForEach(group.copies) { copy in
                    tile(copy, group: group, side: side)
                }
            }
        }
    }
    private func tile(_ copy: ReviewCopy, group: ReviewMatch, side: CGFloat) -> some View {
        let index = batch.files.firstIndex { $0.id == copy.id.source }
        let source = index.map { "Backup \($0 + 1)" } ?? (copy.item.deletedAt == nil ? "Already in Library" : "Recently Deleted")
        let selected = copy.local || batch.selected.contains(copy.id)
        let locked = copy.local || (batch.skip && !selected && (group.hasLocal || group.copies.contains { batch.selected.contains($0.id) }))
        let kind = UTType(copy.item.contentType)
        let movie = kind?.conforms(to: .movie) == true
        let media = movie || kind?.conforms(to: .image) == true
        return VStack(alignment: .leading, spacing: 4) {
            Button { batch.toggle(copy, in: group) } label: {
                ZStack(alignment: .topTrailing) {
                    if media {
                        LibraryThumbnail(item: copy.item, engine: index.map { batch.files[$0].engine } ?? engine)
                            .frame(width: side, height: side)
                    } else {
                        Image(systemName: "doc.fill").font(.title2).frame(width: side, height: side)
                            .background(Calc84Palette.color(.surface, theme: theme))
                    }
                    if movie {
                        Image(systemName: "play.fill").font(.caption).foregroundStyle(.white)
                            .shadow(radius: 2).padding(7).frame(width: side, height: side, alignment: .bottomLeading)
                    }
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21, weight: .semibold)).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, copy.local ? Color.green : accent)
                        .background(.black.opacity(0.22), in: Circle()).shadow(radius: 2).padding(5)
                }.clipShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).disabled(locked)
                .accessibilityLabel("\(copy.item.name), \(source)")
                .accessibilityValue(copy.local ? "Kept" : selected ? "Selected" : "Not selected")
            if !media { Text(copy.item.name).lineLimit(3).truncationMode(.middle) }
            if group.copies.count > 1 {
                Text(source).fontWeight(.semibold)
                if !copy.local && (group.hasLocal || group.copies.first?.id != copy.id) {
                    Text("Duplicate").foregroundStyle(.secondary)
                }
            }
        }.font(.caption2).frame(width: side, alignment: .leading)
    }
}
#endif
