import XCTest
import UIKit
import CalcCore
@testable import Calc84

/// The provider accepts an object but its response arrives after the lock.
/// Cancellation cannot recall bytes that the provider already received.
private actor DelayedUpload: CloudStore {
    private let started: XCTestExpectation
    private let delayedWrite: Int
    private(set) var writes = [String]()
    private var files = [String: Data]()
    init(started: XCTestExpectation, delayedWrite: Int) {
        self.started = started
        self.delayedWrite = delayedWrite
    }
    func size(path: String) async throws -> Int? { files[path]?.count }
    func listPage(prefix: String, after: String?, limit: Int) async throws -> CloudListingPage {
        throw CloudError.configuration
    }
    func upload(file: URL, path: String) async throws {
        files[path] = try Data(contentsOf: file)
        writes.append(path)
        if writes.count == delayedWrite {
            started.fulfill()
            // Return success even if cancelled. The caller must still stop.
            try? await Task.sleep(for: .seconds(20))
        }
    }
    func download(path: String, to url: URL, maximum: Int) async throws {
        guard let data = files[path], data.count <= maximum else { throw CloudError.missing }
        try data.write(to: url, options: .withoutOverwriting)
    }
}

@MainActor
final class CloudInterruptionTests: XCTestCase {
    func testLosingFocusStopsDirectUploadEvenIfProviderReportsLateSuccess() async throws {
        for event in [UIScene.willDeactivateNotification, UIApplication.willResignActiveNotification,
                      UIApplication.protectedDataWillBecomeUnavailableNotification, UIScene.didEnterBackgroundNotification] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let center = NotificationCenter()
            let engine = VaultEngine(root: root.appendingPathComponent("library"))
            _ = try await engine.create(password: "synthetic cloud interruption fixture")
            let credential = try await engine.credential()
            let vault = VaultModel(engine: engine, privacyNotifications: center)
            let data = Data("disposable document".utf8)
            vault.items = try await engine.add(data: data, name: "one.txt", contentType: "public.plain-text")
            vault.unlocked = true
            try await engine.setCloudPolicy(.init(mode: .automatic), provider: .koofr)
            let plan = try await engine.cloudPlan(provider: .koofr)
            let record = try XCTUnwrap(plan.snapshot.records.first)
            let atCatalog = event == UIScene.didEnterBackgroundNotification ||
                event == UIApplication.protectedDataWillBecomeUnavailableNotification
            let attempt = CloudCatalogRetry(directory: root.appendingPathComponent("retry"), provider: .koofr,
                                            connectionID: UUID(), confirmedSnapshotID: nil)
            let started = expectation(description: "Provider received the upload")
            let finished = expectation(description: "Backup stopped")
            let store = DelayedUpload(started: started, delayedWrite: atCatalog ? 2 : 1)
            vault.cloud.start(vault) {
                defer { finished.fulfill() }
                do {
                    _ = try await CloudTransfer.publish(plan, store: store, scratch: root, retry: attempt, progress: { _ in })
                    XCTFail("A late reply must not authorize a checked receipt")
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    XCTFail("Unexpected transfer failure")
                    throw error
                }
            }
            await fulfillment(of: [started], timeout: 10)
            XCTAssertTrue(vault.busy && vault.cloud.running)
            center.post(name: event, object: nil)
            XCTAssertFalse(vault.unlocked)
            XCTAssertTrue(vault.items.isEmpty)
            XCTAssertTrue(vault.busy, "Do not overlap a pending cancellation with another operation")
            await fulfillment(of: [finished], timeout: 5)
            for _ in 0..<100 where vault.busy || vault.cloud.running {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(vault.busy || vault.cloud.running)
            let before = await store.writes
            let object = plan.snapshot.objectPath(record)
            XCTAssertEqual(before, atCatalog ? [object, plan.snapshot.path] : [object])
            center.post(name: UIScene.didActivateNotification, object: nil)
            XCTAssertFalse(vault.unlocked)
            // A new authenticated session can reuse the already received bytes.
            let fresh = VaultEngine(root: root.appendingPathComponent("library"))
            _ = try await fresh.unlock(credential: credential)
            let local = try await fresh.contents(id: record.id)
            XCTAssertEqual(local, data)
            let next = try await fresh.cloudPlan(provider: .koofr)
            let checked = try await CloudTransfer.publish(next, store: store, scratch: root, retry: attempt, progress: { _ in })
            let after = await store.writes
            let expected = atCatalog ? plan.snapshot : next.snapshot
            XCTAssertEqual(checked.snapshotID, expected.id)
            XCTAssertEqual(after, [object, expected.path])
            await fresh.lock()
        }
    }
}
