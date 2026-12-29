#if os(iOS)
import SwiftUI
import CalcCore

/// Appears in the unlocked Library only while there is unfinished work.
struct PhotoImportBanner: View {
    @EnvironmentObject private var vault: VaultModel
    @State private var confirmingStop = false
    @State private var confirmingIssue: VaultModel.PhotoImportIssue?
    let resume: (UUID) -> Void

    @ViewBuilder var body: some View {
        if let batch = vault.photoProgress, batch.total > batch.completed {
            let left = batch.total - batch.completed
            let reselect = vault.photoReselectionRequired
            let hint = left == 1 ? "Select the last item in Photos" : "Select the last \(left) in Photos"
            ImportStatusCard(
                title: "\(batch.completed) of \(batch.total) saved",
                detail: reselect ? hint : "\(left) left to import",
                actionTitle: reselect ? "Select Photos" : "Continue",
                action: { resume(batch.id) },
                stop: { confirmingStop = true }
            )
            .alert("Stop Import?", isPresented: $confirmingStop) {
                Button("Stop Import", role: .destructive) { vault.stopPhotoImport(id: batch.id) }
                Button("Keep Importing", role: .cancel) {}
            } message: {
                Text("Saved copies stay in Library. Originals stay in Photos. You can select the remaining items again later.")
            }
        } else if let issue = vault.photoImportIssue {
            VStack(alignment: .leading, spacing: 0) {
                ImportStatusCard(
                    title: "Can’t read the import list",
                    detail: "Saved copies are still in Library.",
                    actionTitle: "Retry",
                    action: { vault.resolvePhotoImportIssue(issue) },
                    stop: nil
                )
                if case .unreadable = issue {
                    Button {
                        confirmingIssue = issue
                    } label: {
                        Text("Set Aside Unfinished Selection")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .padding(.horizontal, 16)
                    .alert("Set Aside Selection?", isPresented: Binding(
                        get: { confirmingIssue == issue },
                        set: { if !$0 { confirmingIssue = nil } }
                    )) {
                        Button("Set Aside", role: .destructive) {
                            vault.resolvePhotoImportIssue(issue, setAside: true)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The damaged list will be kept separately. Choose any missing items in Photos again. Saved copies and originals stay where they are.")
                    }
                }
            }
        }
    }
}

private struct ImportStatusCard: View {
    @Environment(\.calc84Theme) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let detail: String
    let actionTitle: String
    let action: () -> Void
    let stop: (() -> Void)?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    summary.fixedSize()
                    Spacer(minLength: 0)
                    controls.fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                summary
                controls
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 16)
        .padding(.trailing, stop == nil ? 16 : 8)
        .padding(.vertical, 12)
        .background(Calc84Palette.color(.surface, theme: theme), in: RoundedRectangle(cornerRadius: 20))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout.weight(.semibold))
                .foregroundStyle(Calc84Palette.color(.text, theme: theme))
            Text(detail).font(.footnote)
                .foregroundStyle(Calc84Palette.color(.muted, theme: theme))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            Button(action: action) {
                Text(actionTitle)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Calc84Palette.color(.onAccent, theme: theme))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(Calc84Palette.color(.accent, theme: theme), in: Capsule())
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("photos.resumeImport")
            if let stop {
                Button(action: stop) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Calc84Palette.color(.secondary, theme: theme))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Stop Import")
                .accessibilityHint("Asks for confirmation. Keeps saved copies and originals.")
                .accessibilityIdentifier("photos.requestStopImport")
            }
        }
        .buttonStyle(.plain)
    }
}
#endif
