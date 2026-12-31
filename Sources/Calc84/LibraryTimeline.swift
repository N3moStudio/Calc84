#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import CalcCore

/// Session state only. The Library filter and its history belong to the tab,
/// not to the scale at which the current result is being viewed.
struct LibraryTimeline: Equatable {
    enum Level: String, CaseIterable, Identifiable {
        case years = "Years", months = "Months", all = "All"
        var id: Self { self }
    }
    struct Focus: Equatable {
        let request = UUID()
        let item: UUID
    }
    var level: Level = .all
    var compact = false
    var month: Date?
    var focus: Focus?

    mutating func show(_ next: Level, month: Date? = nil, item: UUID? = nil) {
        level = next
        compact = true
        self.month = month
        focus = item.map { Focus(item: $0) }
    }
}

/// The full dock may be expanded in the middle of the grid. It stays
/// expanded until a new movement toward older items crosses the threshold.
struct LibraryDockMotion {
    private var previous: CGFloat?
    private var distance: CGFloat = 0

    mutating func begin(at offset: CGFloat) {
        previous = offset
        distance = 0
    }

    mutating func update(offset: CGFloat, end: CGFloat, newestAtBottom: Bool, compact: Bool) -> Bool? {
        let remaining = newestAtBottom ? end - offset : offset
        let delta = (offset - (previous ?? offset)) * (newestAtBottom ? -1 : 1)
        previous = offset
        if remaining <= 6 {
            distance = 0
            return compact ? false : nil
        }
        if delta < 0 { distance = 0 }
        else { distance += delta }
        if !compact, remaining >= 16, distance >= 5 {
            distance = 0
            return true
        }
        return nil
    }
}

struct LibraryTimelineDock: View {
    @Binding var state: LibraryTimeline
    let search: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.calc84Theme) private var theme
    @Namespace private var selection

    var body: some View {
        Calc84GlassGroup {
            HStack(spacing: 10) {
                round("photo.on.rectangle.fill", name: "Expand Library", id: "library.expandDock") {
                    withAnimation(motion) { state.compact = false }
                }
                HStack(spacing: 0) {
                    ForEach(LibraryTimeline.Level.allCases) { level in
                        segment(level)
                    }
                }
                .padding(4)
                .frame(maxWidth: 320)
                .modifier(Calc84Glass(tint: .clear, shape: Capsule(), interactive: false))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("library.timeline")
                round("magnifyingglass", name: "Search", id: "library.timelineSearch", action: search)
            }
        }
        .font(.subheadline.weight(.semibold))
        .dynamicTypeSize(.xSmall ... .xxxLarge)
        .foregroundStyle(Calc84Palette.color(.text, theme: theme))
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.34) }

    private func round(_ symbol: String, name: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3.weight(.semibold))
                .frame(width: 52, height: 52).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(Calc84Glass(tint: .clear, shape: Circle()))
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    private func segment(_ level: LibraryTimeline.Level) -> some View {
        let selected = state.level == level
        return Button {
            guard !selected else { return }
            withAnimation(motion) { state.show(level) }
        } label: {
            Text(level.rawValue)
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .background {
                    if selected {
                        Capsule().fill(.primary.opacity(0.17))
                            .matchedGeometryEffect(id: "period", in: selection)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("library.timeline." + level.rawValue.lowercased())
    }
}

/// The grid stays mounted underneath this layer. Switching back to All keeps
/// the exact offset unless the user drills down through a particular day.
struct LibraryHighlightsLayer: View {
    @Binding var state: LibraryTimeline
    let sections: [LibrarySection]
    let revision: UUID
    let source: LibraryDateSource
    let newestFirst: Bool
    let session: UUID
    let leadingDate: Date?
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.calc84Theme) private var theme
    @State private var cached: LibraryHighlights?
    @State private var loaded: UUID?

    private var overview: Bool { state.level != .all }
    private var valid: Bool { vault.unlocked && vault.generation == session }

    var body: some View {
        ZStack {
            if overview, valid {
                Calc84Palette.color(.canvas, theme: theme).ignoresSafeArea()
                if loaded == revision, let cached {
                    if cached.months.isEmpty {
                        ContentUnavailableView {
                            Label("No Visible Highlights", systemImage: "photo.on.rectangle")
                        } description: {
                            Text("Choose All to see the full grid. Covered previews stay private.")
                        } actions: {
                            Button("Show All") { state.show(.all) }
                        }
                    } else {
                        let annual = state.level == .years
                        cards(annual ? cached.years : cached.months, annual: annual)
                            .id(state.level)
                            .transition(transition)
                    }
                } else {
                    ProgressView().accessibilityLabel("Preparing highlights")
                }
            }
        }
        .allowsHitTesting(overview && valid)
        .task(id: valid && (overview || state.compact) ? revision : nil) {
            guard valid else { cached = nil; loaded = nil; return }
            guard (overview || state.compact), loaded != revision else { return }
            let worker = Task.detached(priority: .userInitiated) { [sections, source] in
                LibraryHighlights(sections: sections, source: source) { value in
                    guard let type = UTType(value) else { return false }
                    return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video)
                }
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard !Task.isCancelled, valid else { return }
            cached = result
            loaded = revision
        }
        .onChange(of: vault.unlocked) { _, unlocked in
            if !unlocked { cached = nil; loaded = nil }
        }
    }

    private var transition: AnyTransition {
        reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.96))
    }

    private func cards(_ groups: [LibraryHighlights.Group], annual: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: annual ? 24 : 26) {
                    ForEach(groups) { group in
                        if vault.permitsOverview(group.cover.id, generation: session) {
                            block(group, annual: annual).id(group.id)
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 80)
            }
            .scrollIndicators(.hidden)
            .highlightAnchor(newestFirst: newestFirst)
            .accessibilityIdentifier(annual ? "library.years" : "library.months")
            .onAppear {
                guard let date = state.month ?? leadingDate else { return }
                let component: Calendar.Component = annual ? .year : .month
                guard let candidate = groups.first(where: {
                    Calendar.current.isDate($0.id, equalTo: date, toGranularity: component)
                }) else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { reader.scrollTo(candidate.id, anchor: .center) }
            }
        }
    }

    private func block(_ group: LibraryHighlights.Group, annual: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !annual {
                Text(group.id.formatted(.dateTime.month(.abbreviated).year()))
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            }
            tile(group.cover, annual: annual, hero: true)
            if !annual, !group.others.isEmpty {
                HStack(spacing: 6) {
                    ForEach(group.others) { choice in
                        if vault.permitsOverview(choice.id, generation: session) {
                            tile(choice, annual: false, hero: false)
                        }
                    }
                }
            }
        }
    }

    private func tile(_ choice: LibraryHighlights.Tile, annual: Bool, hero: Bool) -> some View {
        let title = choice.day.formatted(annual ? .dateTime.year() : .dateTime.day())
        return Button {
            guard valid, vault.permitsOverview(choice.id, generation: session) else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.38)) {
                if annual { state.show(.months, month: choice.day) }
                else { state.show(.all, item: choice.id) }
            }
        } label: {
            Color.clear
                .aspectRatio(hero ? (annual ? 1.35 : 1.5) : 1, contentMode: .fit)
                .overlay { LibraryThumbnail(item: choice.item, engine: vault.engine, size: hero ? .grid : .album) }
                .overlay { LinearGradient(colors: [.black.opacity(0.52), .clear], startPoint: .top, endPoint: .center) }
                .overlay(alignment: .topLeading) {
                    Text(title).font(annual ? .title2.bold() : .subheadline.bold())
                        .foregroundStyle(.white).shadow(radius: 2)
                        .padding(hero ? 14 : 9)
                }
                .clipShape(RoundedRectangle(cornerRadius: hero ? 12 : 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(annual ? title : choice.day.formatted(date: .long, time: .omitted))
        .accessibilityHint(annual ? "Show months in this year." : "Show this day in the library.")
        .accessibilityIdentifier(annual ? "library.yearCover" : "library.dayCover")
    }
}

private extension View {
    @ViewBuilder func highlightAnchor(newestFirst: Bool) -> some View {
        if #available(iOS 18.0, *) {
            defaultScrollAnchor(newestFirst ? .top : .bottom, for: .initialOffset)
                .defaultScrollAnchor(.top, for: .alignment)
        } else {
            defaultScrollAnchor(.top)
        }
    }
}
#endif
