import SwiftUI
@testable import CalcCore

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
            Button("Prepare backup pair", action: preparePair)
            Text(status)
        }
    }

    private func preparePair() {
        do {
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            for (name, password, file) in [("Family", "orchard-family-test", "Picnic.txt"),
                                           ("School", "orchard-school-test", "Timetable.txt")] {
                let repo = VaultRepository(root: root.appendingPathComponent(name))
                try repo.create(password: password)
                _ = try repo.add(data: Data("Sample for \(name)".utf8), name: file, contentType: "public.plain-text")
                try repo.exportBackup(to: downloads.appendingPathComponent(name + ".calc84backup"))
            }
            if CommandLine.arguments.contains("--numbered-backup") {
                // Keep both originals. Exercise the production splitter with a
                // tiny test-only part size and predictable names in Files.
                let archive = downloads.appendingPathComponent("Family.calc84backup")
                let size = try BackupArchiveSource.single(archive).size()
                guard let id = UUID(uuidString: "84C0FFEE-0000-4000-8000-000000000001") else {
                    throw VaultError.invalidBackup
                }
                let parts = try BackupPartSet.split(archive, into: downloads, partBytes: (size + 2) / 3, id: id)
                guard parts.urls.count == 3 else { throw VaultError.invalidBackup }
            }
            status = "Saved two backups to Downloads"
        } catch { status = error.localizedDescription }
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

            // Meadow establishes an album on the receiving phone. Harbor adds
            // one document to both that album and a new album in another folder.
            func place(_ album: String, in folder: String) throws {
                try repo.changeFolder(.create(folder))
                guard let id = try repo.albumDirectory().folders.first(where: { $0.name == folder })?.id else {
                    throw VaultError.missing
                }
                try repo.changeFolder(.move([album], to: id))
            }
            let meadow = try repo.add(data: Data("Reading at Meadow".utf8),
                                      name: "Meadow.txt", contentType: "public.plain-text")
            try repo.organize(ids: [meadow.id], albums: ["Garden"], tags: [], mode: .add)
            try place("Garden", in: "Personal")
            let meadowArchive = downloads.appendingPathComponent("Meadow-sample.calc84backup")
            try repo.exportBackup(to: meadowArchive)

            let harbor = try repo.add(data: Data("Reading at Harbor".utf8),
                                      name: "Harbor.txt", contentType: "public.plain-text")
            try repo.organize(ids: [harbor.id], albums: ["Garden", "Coast"], tags: ["beach", "Beach"], mode: .add)
            try place("Coast", in: "trip")
            try repo.exportBackup(to: downloads.appendingPathComponent("Harbor-sample.calc84backup"))

            if ProcessInfo.processInfo.arguments.contains("--include-vacation") {
                // Start with the same two originals as Meadow. Only their
                // memberships, tags and one deletion lock should be missing.
                let vacation = VaultRepository(root: root.appendingPathComponent("vacation"))
                try vacation.restore(from: meadowArchive, password: "orchard-rain-test-key")
                try vacation.organize(ids: Set(vacation.items.map(\.id)), albums: ["Vacation"],
                                      tags: ["sunset"], mode: .add)
                try vacation.setDeletionProtection(ids: [meadow.id], enabled: true)
                try vacation.exportBackup(to: downloads.appendingPathComponent("Vacation-sample.calc84backup"))
                status = "Saved seven samples to Downloads"
            } else {
                status = "Saved six samples to Downloads"
            }
        } catch { status = error.localizedDescription }
    }
}
