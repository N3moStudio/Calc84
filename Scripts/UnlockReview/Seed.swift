#if targetEnvironment(simulator)
import XCTest
import UIKit
import CalcCore
@testable import Calc84

@MainActor
final class ExistingLibraryTests: XCTestCase {
    func testSeed() async throws {
        let vault = VaultModel()
        let engine = vault.engine
        guard !(await engine.exists()) else { return XCTFail("Expected empty simulator") }
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let credential = try await engine.credential()
        try await DeviceAccess().enroll(code: "963852", credential: credential)
        let data = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 36)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 48, height: 36))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sample.png")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        var covered = Set<UUID>()
        for i in 0..<74 {
            let name = "Sample-\(i).png"
            let time = Date(timeIntervalSince1970: 1_798_000_000 - Double(i * 3600))
            let items = try await engine.add(file: file, name: name, contentType: "public.png",
                                              details: .init(captured: time), thumbnail: data)
            let photo = try XCTUnwrap(items.first { $0.name == name })
            if i >= 3 { covered.insert(photo.id) }
        }
        let records = try await engine.setPreviewHidden(ids: covered, enabled: true)
        XCTAssertEqual(records.filter(\.visible).count, 74)
        XCTAssertEqual(records.filter { $0.visible && $0.isPreviewHidden }.count, 71)
        _ = try await engine.setDeletionProtection(ids: Set(covered.prefix(4)), enabled: true)
        _ = try await engine.setCloudLock(ids: Set(covered.suffix(3)), enabled: true)
        await engine.lock()
        let folder = URL.applicationSupportDirectory.appendingPathComponent("UpgradeWitness", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(credential.id).write(to: folder.appendingPathComponent("snapshot.json"))
    }
}
#endif
