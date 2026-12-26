#if os(iOS)
import SwiftUI
import CalcCore

struct AboutView: View {
    @EnvironmentObject private var vault: VaultModel
    var body: some View {
        ThemedList {
            Section { Calc84Identity() }
            Section("Storage") {
                LabeledContent("Originals and resources", value: ByteCountFormatter.string(fromByteCount: vault.items.reduce(0) { $0 + Int64($1.byteCount) }, countStyle: .file))
                LabeledContent("Stored resources", value: "\(vault.items.count) / \(VaultLimits.itemCount)")
                Text("Thumbnails and Live Photo videos each count as a resource. Keep a checked backup and its recovery key outside this app.")
            }
            Section("Help") {
                Link(destination: AppBrand.support) { SettingsRow("Support & source", symbol: "arrow.up.right.square") }
                NavigationLink {
                    ThemedList {
                        Section {
                            Text("Enter your calculator code and hold Equals to open your library.")
                            Text("Before updating or removing Calc84, save a backup outside the app. Use Check a Backup to verify the file and key. Keep them in separate safe places.")
                            Text("On a fresh install, tap AC and hold Equals. For a file, turn on Start from Existing Backups. For MEGA or Koofr, tap Restore from Cloud.")
                            Text("Use the recovery key or original password for that backup. You can still open older backup formats.")
                        }
                    }
                        .navigationTitle("Recovery Guide").navigationBarTitleDisplayMode(.inline)
                } label: { SettingsRow("Recovery guide", symbol: "arrow.counterclockwise") }
                NavigationLink {
                    ThemedList {
                        Section {
                            Text("Calc84 encrypts your library on this phone. You don’t need a Calc84 account. The app doesn’t collect analytics.")
                            Text("Optional cloud backups send encrypted files to your MEGA or Koofr account. These providers receive account and connection information under their own policies.")
                            Text("Exported originals are unencrypted and may include location. Calc84 allows screenshots.")
                            Text("Keep your recovery key somewhere safe. The developer can’t reset it for you.")
                        }
                    }
                        .navigationTitle("Privacy").navigationBarTitleDisplayMode(.inline)
                } label: { SettingsRow("Privacy", symbol: "hand.raised") }
                NavigationLink { NoticesView() } label: { SettingsRow("Third-party notices", symbol: "doc.text") }
            }
        }.navigationTitle("About").navigationBarTitleDisplayMode(.inline)
    }
}
private struct NoticesView: View {
    private let project = [
        "Calc84-Source-License": "Calc84 Source License 1.0",
        "Calc84-Legacy-MIT": "Original MIT license",
        "Calc84-Notice": "Credits and scope"
    ]

    private var documents: [URL] {
        guard let root = Bundle.module.resourceURL?.appendingPathComponent("Resources") else { return [] }
        return ["ThirdParty", "NativeSettingsKit"].flatMap { directory -> [URL] in
            let base = root.appendingPathComponent(directory)
            let files = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil)) ?? []
            return files.filter { ["txt", "md"].contains($0.pathExtension.lowercased()) }
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func name(_ file: URL) -> String {
        let key = file.deletingPathExtension().lastPathComponent
        if let label = project[key] { return label }
        switch key {
        case "MediaInfo-readable": return "MediaInfo"
        case "Elsepin-MIT": return "Native Settings Kit · MIT"
        case "Elsepin-New-Additions": return "Native Settings Kit · Additions"
        default: return key
        }
    }

    private func row(_ file: URL) -> some View {
        NavigationLink {
            NoticeText(file: file, title: name(file))
        } label: {
            Text(name(file))
        }
    }

    var body: some View {
        let files = documents
        let local = files.filter { project[$0.deletingPathExtension().lastPathComponent] != nil }
        let dependencies = files.filter { project[$0.deletingPathExtension().lastPathComponent] == nil }
        ThemedList {
            Section("Calc84 by N3mo Studio") {
                Text("Calc84 is source-available. You can use, study, edit, fork and share covered work for free. Keep the license, notices and credits. You cannot sell or charge for access to covered work, including modified copies, subscriptions and paid bundles.")
                Text("Suggested credit is “Based on Calc84 by N3mo Studio.”")
                Text("The original MIT grant through ad8af8d allows commercial redistribution of earlier MIT material with its notices. Third-party components, website materials and brand artwork have separate terms.")
                ForEach(local, id: \.self) { file in row(file) }
                if local.count != project.count {
                    Text("Some project notices are missing from this build. Check the source before redistributing.")
                }
            }
            Section("Third-party notices") {
                ForEach(dependencies, id: \.self) { file in row(file) }
                if dependencies.isEmpty {
                    Text("Component notices are missing from this build. Check the source before redistributing.")
                }
            }
        }.navigationTitle("Notices").navigationBarTitleDisplayMode(.inline)
    }
}

private struct NoticeText: View {
    let file: URL
    let title: String
    @State private var contents: String?

    var body: some View {
        ScrollView {
            if let contents {
                Text(verbatim: contents).font(.footnote).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            } else {
                ProgressView("Opening notice")
            }
        }
        .settingsScreen().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .task(id: file) {
            let url = file
            let text = await Task.detached(priority: .userInitiated) {
                try? String(contentsOf: url, encoding: .utf8)
            }.value
            guard !Task.isCancelled else { return }
            contents = text ?? "Unable to read this notice. Check the source before redistributing."
        }
    }
}
#endif
