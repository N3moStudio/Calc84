#if os(iOS)
import SwiftUI

/// Only the open status sheet needs to redraw for each capture. Never retain
/// filenames, previews, timestamps or identifiers in a progress update.
@MainActor
final class CameraSaveMonitor: ObservableObject {
    enum Phase { case needsCode, checking, finishing, retry, complete }
    @Published private(set) var phase: Phase = .needsCode
    @Published private(set) var progress = CameraInbox.Progress(total: 0)
    private(set) var saved = 0
    private(set) var empty = 0

    func reset() {
        saved = 0
        empty = 0
        progress = .init(total: 0)
        phase = .needsCode
    }

    func begin() {
        progress = .init(total: 0)
        phase = .checking
    }

    func update(_ next: CameraInbox.Progress) {
        guard phase == .checking else { return }
        saved += max(0, next.saved - progress.saved)
        empty += max(0, next.empty - progress.empty)
        progress = next
    }

    func settle(incomplete: Bool = false, waiting: Bool = false) {
        if incomplete { phase = .retry }
        else if waiting { phase = .finishing }
        else { phase = .complete }
    }
}

struct CameraSavesView: View {
    @ObservedObject var monitor: CameraSaveMonitor
    @EnvironmentObject private var vault: VaultModel

    private var title: String {
        switch monitor.phase {
        case .needsCode: "Unlock to Check"
        case .checking: "Saving to Library"
        case .finishing: "Finishing Capture"
        case .retry: "Some Saves Need Attention"
        case .complete: monitor.empty > 0 ? "Check Interrupted Captures" : "All Caught Up"
        }
    }

    private var symbol: String {
        switch monitor.phase {
        case .needsCode: "lock"
        case .checking, .finishing: "arrow.down.circle"
        case .retry: "exclamationmark.circle"
        case .complete: monitor.empty > 0 ? "exclamationmark.circle" : "checkmark.circle"
        }
    }

    @ViewBuilder private var detail: some View {
        let batch = monitor.progress
        switch monitor.phase {
        case .needsCode:
            Text("Lock your library and open it with your code to check camera saves.")
        case .checking:
            if batch.total > 0 {
                ProgressView(value: Double(batch.checked), total: Double(batch.total))
                Text("\(batch.checked) of \(batch.total) checked")
            } else {
                ProgressView().accessibilityLabel("Checking camera saves")
            }
        case .finishing:
            Text("The camera is finishing a file. Calc84 will try again when it’s ready.")
        case .retry:
            if batch.failed > 0 { Text("\(batch.failed) still pending") }
            Text("Check free space and try again. Calc84 also checks pending files the next time you unlock. An interrupted recording may be incomplete.")
        case .complete:
            if monitor.saved > 0 {
                Text(monitor.saved == 1 ? "1 capture saved to your library." : "\(monitor.saved) captures saved to your library.")
            } else if monitor.empty == 0 {
                Text("No camera saves are waiting.")
            }
        }
        if monitor.empty > 0 {
            Text(monitor.empty == 1 ? "One capture ended before any data was written." :
                     "\(monitor.empty) captures ended before any data was written.")
        }
    }

    var body: some View {
        ThemedList {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Label(title, systemImage: symbol).font(.headline)
                        .accessibilityIdentifier("cameraSaves.status")
                    detail.font(.subheadline).foregroundStyle(.secondary)
                }.padding(.vertical, 8)
                if monitor.phase == .retry {
                    Button("Try Again") { vault.retryCameraSaves() }
                        .disabled(vault.busy).accessibilityIdentifier("cameraSaves.retry")
                }
            } footer: {
                Text("Camera photos and videos go into your library with previews hidden. Open the library with your code to resume a save.")
            }
            Section {
                NavigationLink { BackupStatusSettingsView() } label: {
                    SettingsRow("Backup Status", symbol: "externaldrive")
                }
                NavigationLink { PhotoLockView(cloudLock: true) } label: {
                    SettingsRow("Cloud Lock", symbol: "icloud.slash")
                }
            } footer: {
                Text("Once saved, camera shots are included in a full Files backup. Cloud Lock starts on. Turn it off for any shots you want to upload to MEGA or Koofr.")
            }
        }
        .navigationTitle("Camera Saves")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
