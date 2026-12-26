import SwiftUI
import CalcCore

/// Only this disposable simulator app exposes its Documents folder in Files.
@main
struct SampleExporter: App {
    var body: some Scene { WindowGroup { SampleView() } }
}

private struct SampleView: View {
    @State private var status = ""
    private let downloads = URL.documentsDirectory.appendingPathComponent("Downloads", isDirectory: true)

    var body: some View {
        VStack {
            Button("Prepare sample files", action: prepare)
            Text(status)
        }
    }

    private func prepare() {
        do {
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let repo = VaultRepository(root: root)
            try repo.create(password: "orchard-rain-test-key")
            _ = try repo.add(data: Data("Rain gauge reading 47".utf8),
                             name: "Orchard-rain-47.txt", contentType: "public.plain-text")
            let archive = downloads.appendingPathComponent("Orchard-sample.calc84backup")
            try repo.exportBackup(to: archive)
            try Data(contentsOf: archive).write(to: downloads.appendingPathComponent("Generic-sample.bin"), options: .atomic)
            try Data("Invalid archive sample".utf8).write(to: downloads.appendingPathComponent("Invalid-sample.calc84backup"))
            try Data("Gauge 52".utf8).write(to: downloads.appendingPathComponent("River-reading-52.txt"))

            // Each later snapshot adds exactly one new document while
            // retaining the previous copies in their original form.
            for name in ["Meadow", "Harbor"] {
                _ = try repo.add(data: Data("Reading at \(name)".utf8),
                                 name: "\(name).txt", contentType: "public.plain-text")
                try repo.exportBackup(to: downloads.appendingPathComponent("\(name)-sample.calc84backup"))
            }
            status = "Saved six samples to Downloads"
        } catch { status = error.localizedDescription }
    }
}
