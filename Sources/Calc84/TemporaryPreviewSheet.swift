#if os(iOS)
import SwiftUI
import CalcCore

struct TemporaryPreviewStatus: View {
    let access: TemporaryPreviewAccess
    let end: () -> Void
    @Environment(\.calc84Theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(access.mode == .showPreviews ? "Previews visible" : "Prompts paused")
                    .font(.subheadline.weight(.medium))
                if let date = access.endDate {
                    Text("Until \(date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)) or session end")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Until you leave or lock").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button("End Now", action: end).frame(minHeight: 44)
                .accessibilityIdentifier("preview.end")
        }
        .padding(.horizontal).padding(.vertical, 5)
        .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal)
    }
}

struct TemporaryPreviewSheet: View {
    private enum Window { case five, fifteen, hour, session, until }
    let session: UUID
    @EnvironmentObject private var vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calc84Theme) private var theme
    @State private var mode = TemporaryPreviewAccess.Mode.showPreviews
    @State private var duration = Window.fifteen
    @State private var until = Date.now.addingTimeInterval(3_600)
    @State private var invalidDate = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    choice("Show previews", "show", selected: mode == .showPreviews) { mode = .showPreviews }
                    choice("Skip prompts only", "skip", selected: mode == .skipPrompts) { mode = .skipPrompts }
                } footer: {
                    Text(mode == .showPreviews
                         ? "See hidden thumbnails and open snaps without asking."
                         : "Thumbnails stay covered. Tap a snap to open it without asking.")
                }
                Section {
                    choice("5 minutes", "five", selected: duration == .five) { duration = .five }
                    choice("15 minutes", "fifteen", selected: duration == .fifteen) { duration = .fifteen }
                    choice("1 hour", "hour", selected: duration == .hour) { duration = .hour }
                    choice("This session", "session", selected: duration == .session) { duration = .session }
                    choice("Until…", "until", selected: duration == .until) { duration = .until }
                    if duration == .until {
                        DatePicker("End", selection: $until, in: Date.now..., displayedComponents: [.date, .hourAndMinute])
                            .datePickerStyle(.compact)
                            .accessibilityIdentifier("preview.untilDate")
                            .onChange(of: until) { _, _ in invalidDate = false }
                        if invalidDate { Text("Choose a time in the future.").font(.footnote) }
                    }
                } header: { Text("Duration") } footer: {
                    Text("Leaving Calc84 or locking the Library always ends access early. Your Hide Preview settings stay the same.")
                }
            }
            .navigationTitle("Previews")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .showPreviews ? "Show Previews" : "Skip Prompts", action: confirm)
                        .accessibilityIdentifier("preview.confirm")
                        .disabled(vault.busy || !vault.unlocked || vault.generation != session)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .tint(Calc84Palette.color(.accent, theme: theme))
    }

    private func choice(_ label: String, _ id: String, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).foregroundStyle(.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier("preview." + id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func confirm() {
        let date: Date? = switch duration {
        case .five: .now.addingTimeInterval(300)
        case .fifteen: .now.addingTimeInterval(900)
        case .hour: .now.addingTimeInterval(3_600)
        case .session: nil
        case .until: until
        }
        if vault.startPreviewAccess(mode, until: date, generation: session) {
            dismiss()
        } else if duration == .until { invalidDate = true }
    }
}
#endif
