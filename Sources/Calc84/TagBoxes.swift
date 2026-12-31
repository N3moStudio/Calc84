#if os(iOS)
import SwiftUI
import CalcCore

/// Use the actual text measurements, including Dynamic Type. The visible
/// capsule is 37 pt high with a full 44 pt tap area.
private struct TagRows: Layout {
    private func rows(width: CGFloat, subviews: Subviews) -> (CGSize, [CGRect]) {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        var used: CGFloat = 0
        var frames = [CGRect]()
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width {
                x = 0
                y += height + 1
                height = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            used = max(used, x + size.width)
            x += size.width + 8
            height = max(height, size.height)
        }
        return (CGSize(width: used, height: y + height), frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = rows(width: proposal.width ?? .greatestFiniteMagnitude, subviews: subviews).0
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = rows(width: bounds.width, subviews: subviews).1
        for (view, frame) in zip(subviews, frames) {
            let point = CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY)
            view.place(at: point, anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

struct TagBoxes: View {
    @Binding var draft: TagDraft
    let saved: [String]
    let count: Int
    let partial: [String: Int]
    let prefix: String
    var title = "Current Tags"
    var removing = false
    var onRemovePartial: ((String) -> Void)?
    @Namespace private var movement
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @FocusState private var entryFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var finding = false
    @State private var query = ""
    @State private var limit = 12
    @State private var note: String?
    @State private var lastMoved: String?

    private var motion: Animation? {
        reduceMotion ? nil : .timingCurve(0.25, 0.04, 0.20, 1, duration: 0.425)
    }
    static let panelColor = Color(uiColor: UIColor { traits in
        if traits.userInterfaceStyle == .dark && traits.accessibilityContrast == .normal {
            return UIColor(red: 28/255, green: 28/255, blue: 30/255, alpha: 1)
        }
        return UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
    })
    private var panel: Color { Self.panelColor }
    private var muted: Color { Color(uiColor: .secondaryLabel) }
    private var selected: Color { scheme == .dark ? Color(white: 0.96) : .black }
    private var unselected: Color { scheme == .dark ? Color(white: 0.19) : Color(white: 0.92) }
    private var matches: [String] {
        draft.suggestions(in: saved, query: query, limit: limit + 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            currentBox
            savedBox
        }
        .onChange(of: query) { _, _ in limit = 12 }
    }

    private var currentBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(draft.current.count.formatted()).font(.subheadline).monospacedDigit().foregroundStyle(muted)
                    .contentTransition(.numericText())
            }.padding(.horizontal, 6)
            VStack(alignment: .leading, spacing: 10) {
                if draft.current.isEmpty {
                    Text("No tags selected").font(.subheadline).foregroundStyle(muted)
                        .frame(minHeight: 44)
                } else {
                    TagRows {
                        ForEach(draft.current, id: \.self) { name in pill(name, chosen: true) }
                    }
                }
                Divider()
                HStack(spacing: 11) {
                    Image(systemName: "tag").foregroundStyle(muted).accessibilityHidden(true)
                    TextField(removing ? "Tag to remove" : "Add a tag", text: Binding(get: { draft.input }, set: { value in
                        draft.input = TagDraft.typing(value)
                        note = nil
                    }))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($entryFocused).submitLabel(.done).onSubmit(submit)
                    .accessibilityIdentifier(prefix + ".field")
                    Button(action: submit) {
                        Image(systemName: "return").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .disabled(draft.input.isEmpty || draft.issue != nil)
                    .accessibilityLabel("Add tag").accessibilityIdentifier(prefix + ".submit")
                }.padding(.leading, 3)
                if let message = draft.issue ?? note {
                    Text(message).font(.footnote).foregroundStyle(muted)
                }
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 7)
            .background(panel, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
        }
        .zIndex(1)
    }

    private var savedBox: some View {
        let options = matches
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Saved Tags").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    withAnimation(motion) {
                        finding.toggle()
                        query = ""
                        searchFocused = finding
                    }
                } label: {
                    Image(systemName: finding ? "xmark" : "magnifyingglass")
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.padding(.vertical, -9)
                .accessibilityLabel(finding ? "Close tag search" : "Search saved tags")
                .accessibilityIdentifier(prefix + ".find")
            }.padding(.leading, 6)
            VStack(alignment: .leading, spacing: 8) {
                if finding {
                    TextField("Find a saved tag", text: $query)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($searchFocused).submitLabel(.done).onSubmit { searchFocused = false }
                        .frame(minHeight: 44).accessibilityIdentifier(prefix + ".search")
                    Divider()
                }
                if options.isEmpty {
                    Text(!query.isEmpty ? "No matching tags" : saved.isEmpty ? "Tags you use will appear here." : "All saved tags added")
                        .foregroundStyle(muted).font(.subheadline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                } else {
                    TagRows {
                        ForEach(options.prefix(limit), id: \.self) { name in
                            if let number = partial[name], let onRemovePartial {
                                pill(name, chosen: false).contextMenu {
                                    Button("Add to All") { toggle(name, chosen: false) }
                                    Button(number == 1 ? "Remove from 1 Snap" : "Remove from \(number) Snaps") { onRemovePartial(name) }
                                }
                            } else {
                                pill(name, chosen: false)
                            }
                        }
                    }
                }
                if options.count > limit {
                    Button("Show More Tags") { withAnimation(motion) { limit += 24 } }.frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(panel, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            Text(helper)
                .font(.footnote).foregroundStyle(muted).padding(.horizontal, 6)
        }
    }

    private var helper: String {
        if removing { return "Choose the tags to remove, then tap the checkmark." }
        if count == 1 { return "Tap a tag to add it. Tap × to take it off this snap." }
        if !partial.isEmpty { return "A fraction shows how many snaps already have a tag. Tap to add it to all, or hold to remove it." }
        return "Tap a tag to add it to all selected snaps. Tap × to remove it."
    }

    private func pill(_ name: String, chosen: Bool) -> some View {
        let members = chosen ? count : partial[name] ?? 0
        return Button { toggle(name, chosen: chosen) } label: {
            HStack(spacing: 6) {
                if !chosen { Image(systemName: "plus").font(.caption.weight(.medium)).opacity(0.75) }
                Text(verbatim: name).font(.subheadline.weight(.medium)).lineLimit(2).truncationMode(.middle)
                if !chosen && members > 0 { Text("\(members)/\(count)").font(.caption2).opacity(0.8) }
                if chosen { Image(systemName: "xmark").font(.caption.weight(.medium)).opacity(0.7) }
            }
            .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 37)
            .foregroundStyle(chosen ? (scheme == .dark ? Color.black : .white) : .primary)
            .background(chosen ? selected : unselected, in: Capsule())
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.08)) }
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(members > 0 ? "\(members) of \(count) tagged" : "")
        .accessibilityHint(chosen ? "Remove from selection" : "Add to selection")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(prefix + (chosen ? ".remove" : ".suggestion"))
        .matchedGeometryEffect(id: name, in: movement)
        .transition(reduceMotion ? .identity : .opacity)
        .zIndex(lastMoved == name ? 1 : 0)
    }

    private func toggle(_ name: String, chosen: Bool) {
        searchFocused = false
        entryFocused = false
        note = nil
        guard chosen || draft.current.count < 32 else { note = "Use up to 32 tags per snap."; return }
        lastMoved = name
        withAnimation(motion) {
            if chosen { draft.remove(name) }
            else { draft.add(name) }
        }
    }

    private func submit() {
        guard draft.issue == nil else { return }
        lastMoved = TagDraft.normalized(draft.input)
        withAnimation(motion) { note = draft.submit() == nil ? nil : "Already in Current Tags" }
        entryFocused = false
    }
}
#endif
