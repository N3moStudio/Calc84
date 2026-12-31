import XCTest
import Combine
import UIKit
import CalcCore
@testable import Calc84

@MainActor
final class LibraryContentStoreTests: XCTestCase {
    func testHiddenLivePhotoAndStillHaveTheSameExportAndDeletionNotices() throws {
        let still = try item("seed.jpg", metadata: ["previewHidden": true])
        var paired = still
        paired.companionID = UUID()
        let visible = try item("other.jpg")
        var live = visible
        live.companionID = UUID()
        let generation = UUID()
        for permanent in [false, true] {
            let normal = LibraryDeletion(items: [still], generation: generation, permanently: permanent)
            let hidden = LibraryDeletion(items: [paired], generation: generation, permanently: permanent)
            XCTAssertEqual(normal.title, hidden.title)
            XCTAssertEqual(normal.detail, hidden.detail)
            XCTAssertFalse(hidden.title.contains("Live"))
        }
        XCTAssertTrue(LibraryDeletion(items: [live], generation: generation, permanently: false).title.contains("Live Photo"))
        XCTAssertFalse(ExportMediaView.showsLivePhotoGuidance([visible]))
        XCTAssertTrue(ExportMediaView.showsLivePhotoGuidance([live]))
        XCTAssertTrue(ExportMediaView.showsLivePhotoGuidance([visible, still]))
        XCTAssertTrue(ExportMediaView.showsLivePhotoGuidance([visible, paired]))
    }

    func testAlbumEditorHidesTagsAndMembershipsForMixedAndHiddenSelections() throws {
        typealias Summary = AlbumTagEditor.SelectionSummary
        let photo = try item("seed.jpg", metadata: ["album": "Garden", "tags": ["flower", "day"]])
        let visible = try item("sky.jpg", metadata: ["albums": ["Garden", "Sky"], "tags": ["day"]])
        let movie = try item("seed.mov", type: "com.apple.quicktime-movie",
                             metadata: ["previewHidden": true, "albums": ["Garden"], "tags": ["hidden-movie"]])
        let hidden = try item("seed.png", metadata: ["previewHidden": true, "tags": ["hidden-photo"]])
        let library = [photo, visible, movie, hidden]
        let summary = try XCTUnwrap(Summary(ids: [photo.id, visible.id], items: library))
        XCTAssertEqual(summary.tags, ["day", "flower"])
        XCTAssertEqual(summary.tagCounts, ["day": 2, "flower": 1])
        XCTAssertEqual(summary.memberships, ["Garden": 2, "Sky": 1])
        XCTAssertNil(Summary(ids: [movie.id], items: library))
        XCTAssertNil(Summary(ids: [movie.id, hidden.id], items: library))
        XCTAssertNil(Summary(ids: [photo.id, movie.id], items: library))
        XCTAssertNil(Summary(ids: [photo.id, UUID()], items: library))
    }

    func testAlbumEditorExplainsOnlyUnchangedVisibleMemberships() throws {
        typealias Summary = AlbumTagEditor.SelectionSummary
        let first = try item("one.jpg", metadata: ["album": "Coast", "tags": ["day", "sun, sea", "beach"]])
        let second = try item("two.jpg", metadata: ["albums": ["Coast", "Garden"], "tags": ["day", "sun, sea"]])
        let visible = [first, second]
        let summary = try XCTUnwrap(Summary(ids: [first.id, second.id], items: visible))
        func reason(_ mode: OrganizationMode, albums: [String] = [], tags: [String] = []) -> String? {
            summary.unchangedReason(albums: LibraryOrganization.names(albums),
                                    tags: LibraryOrganization.names(tags, limit: 64), mode: mode)
        }

        XCTAssertEqual(reason(.add, albums: [" Coast ", "Coast"]), "Every selected snap is already in this album.")
        XCTAssertEqual(reason(.add, tags: ["sun, sea"]), "Every selected snap already has this tag.")
        XCTAssertEqual(reason(.remove, albums: ["Other"]), "No selected snaps are in this album.")
        XCTAssertEqual(reason(.remove, tags: ["rain"]), "No selected snaps have this tag.")
        XCTAssertNotNil(reason(.add, albums: ["Coast"], tags: ["day", "sun, sea"]))
        XCTAssertNotNil(reason(.remove, albums: ["Other"], tags: ["rain", "snow"]))
        XCTAssertNil(reason(.add, albums: ["  "], tags: [""]))
        XCTAssertNil(reason(.remove))
        // Matching is case-sensitive. Partial memberships, new labels and
        // mixed drafts still have work to do even if one choice is redundant.
        XCTAssertNil(reason(.add, albums: ["coast"], tags: ["day"]))
        XCTAssertNil(reason(.add, albums: ["Coast"], tags: ["day", "Day"]))
        XCTAssertNil(reason(.add, tags: ["day", "rain"]))
        XCTAssertNil(reason(.add, albums: ["Garden"], tags: ["day"]))
        XCTAssertNil(reason(.add, albums: ["Coast"], tags: ["beach"]))
        XCTAssertNil(reason(.remove, albums: ["Garden"], tags: ["rain"]))
        XCTAssertNil(reason(.remove, albums: ["Other"], tags: ["beach"]))
        let one = try XCTUnwrap(Summary(ids: [first.id], items: visible))
        XCTAssertNotNil(one.unchangedReason(albums: [], tags: ["beach"], mode: .add))
        let covered = try item("hidden.jpg", metadata: ["previewHidden": true, "albums": ["Coast"], "tags": ["day"]])
        for ids: Set<UUID> in [[covered.id], [first.id, covered.id]] {
            let privateSelection = Summary(ids: ids, items: visible + [covered])
            XCTAssertNil(privateSelection?.unchangedReason(albums: ["Coast"], tags: ["day"], mode: .add))
            XCTAssertNil(privateSelection?.unchangedReason(albums: ["Other"], tags: ["rain"], mode: .remove))
        }
    }

    func testAlbumSnapPickerShowsOnlyEligibleOriginalsAndKeepsCoveredChoicesHidden() throws {
        let covered = try item("private.jpg", metadata: ["previewHidden": true, "captured": 3])
        let filed = try item("other.jpg", metadata: ["albums": ["Sky"], "captured": 2])
        let unfiled = try item("walk.mov", type: "com.apple.quicktime-movie")
        let library = [unfiled, filed, covered,
                       try item("legacy.jpg", metadata: ["album": "Garden"]),
                       try item("member.jpg", metadata: ["albums": ["Sky", "Garden"]]),
                       try item("trashed.jpg", metadata: ["deletedAt": 1]),
                       try item("video.mov", metadata: ["isCompanion": true]),
                       try item("preview.jpg", metadata: ["isThumbnail": true]),
                       try item("staged.jpg", metadata: ["pendingImport": true])]
        let choices = AlbumSnapPicker.Choices(library, excluding: "Garden")
        XCTAssertEqual(choices.ids, [unfiled.id, filed.id, covered.id])
        let ordered = choices.sections.flatMap(\.items)
        XCTAssertEqual(ordered.map(\.id), [covered.id, filed.id, unfiled.id])
        XCTAssertEqual(ordered.first?.isPreviewHidden, true)
    }

    func testAlbumSnapPickerCommitsOnlyCurrentSelectionsAndKeepsLocksAndTags() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults.standard
        let keys = ["libraryNeedsBackup"] + CloudProvider.backupProviders.map { "cloudReceipt." + $0.rawValue }
        let prior = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, prior) { defaults.set(value, forKey: key) } }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let first = try await engine.add(data: Data([1]), name: "one.jpg", contentType: "public.jpeg")
        let id = try XCTUnwrap(first.first?.id)
        _ = try await engine.add(data: Data([2]), name: "two.jpg", contentType: "public.jpeg")
        _ = try await engine.organize(ids: [id], albums: ["Sky"], tags: ["sun"], mode: .add)
        _ = try await engine.setPreviewHidden(ids: [id], enabled: true)
        let vault = VaultModel(engine: engine, privacyNotifications: NotificationCenter())
        vault.albumPreferences = try await engine.setAlbumPreference(.init(pinned: true), name: "Garden")
        vault.items = try await engine.setDeletionProtection(ids: [id], enabled: true)
        vault.unlocked = true
        defer { vault.lock() }
        let ticket = vault.generation
        let before = vault.items
        let ids = Set(before.map(\.id))
        XCTAssertEqual(ids.count, 2)
        for (selection, album, generation) in [(ids, "Garden", UUID()), (ids, "Missing", ticket),
                                              (ids.union([UUID()]), "Garden", ticket), (ids, "Sky", ticket)] {
            let saved = await AlbumSnapPicker.add(selection, to: album, generation: generation, vault: vault)
            XCTAssertFalse(saved)
            XCTAssertEqual(vault.items, before)
        }
        let saved = await AlbumSnapPicker.add(ids, to: "Garden", generation: ticket, vault: vault)
        XCTAssertTrue(saved)
        XCTAssertEqual(Set(vault.items.map(\.id)), ids)
        XCTAssertTrue(AlbumSnapPicker.Choices(vault.items, excluding: "Garden").ids.isEmpty)
        XCTAssertEqual(vault.albumPreferences["Garden"]?.pinned, true)
        let protected = try XCTUnwrap(vault.items.first { $0.id == id })
        XCTAssertEqual(protected.albumNames, ["Sky", "Garden"])
        XCTAssertEqual(protected.tags, ["sun"])
        XCTAssertTrue(protected.isPreviewHidden && protected.isDeletionProtected)
        XCTAssertTrue(defaults.bool(forKey: "libraryNeedsBackup"))
    }

    func testAlbumEditorCanOrganizeTheEntireMixedSelectionWithoutUnhiding() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let first = try await engine.add(data: Data([1]), name: "seed.mov", contentType: "com.apple.quicktime-movie")
        let movieID = try XCTUnwrap(first.first?.id)
        _ = try await engine.add(data: Data([2]), name: "seed.jpg", contentType: "public.jpeg")
        let items = try await engine.setPreviewHidden(ids: [movieID], enabled: true)
        let ids = Set(items.map(\.id))
        XCTAssertEqual(ids.count, 2)
        for mode in [OrganizationMode.add, .remove] {
            let updated = try await engine.organize(ids: ids, albums: ["Garden"], tags: ["day"], mode: mode)
            XCTAssertEqual(Set(updated.map(\.id)), ids)
            XCTAssertEqual(updated.filter(\.isPreviewHidden).map(\.id), [movieID])
            XCTAssertNil(AlbumTagEditor.SelectionSummary(ids: ids, items: updated))
            for entry in updated {
                XCTAssertEqual(entry.albumNames, mode == .add ? ["Garden"] : [])
                XCTAssertEqual(entry.tags ?? [], mode == .add ? ["day"] : [])
            }
        }
    }

    func testIdleIndexBatchesKeepGridStableAndChangedQueriesDropStaleSelections() async throws {
        let a = try item("one"), b = try item("two")
        let items = [a, b]
        let store = LibraryContentStore()
        var query = LibraryQuery(filter: "All", search: "", dateSource: .captured, newestFirst: true)
        await store.update(items: items, query: query)?.value
        let initial = store.revision
        await store.update(items: items, query: query, recognizedText: [a.id: "garden"])?.value
        XCTAssertEqual(store.revision, initial)
        query.search = "garden"
        await store.update(items: items, query: query)?.value
        XCTAssertNotEqual(store.revision, initial)
        let chosen: Set<UUID> = [a.id, b.id]
        XCTAssertEqual(store.visibleSelection(chosen), [a.id])
        await store.update(items: items, query: query, recognizedText: [:])?.value
        XCTAssertTrue(store.visibleSelection(chosen).isEmpty)
        // A change to metadata or OCR with the same IDs must replace its old
        // search hits. Reordering items cannot move text to the wrong photo.
        var tagged = b
        tagged.tags = ["Gárden"]
        await store.update(items: [tagged, a], query: query)?.value
        XCTAssertEqual(store.visible.map(\.id), [b.id])
        await store.update(items: [a, b], query: query, recognizedText: [a.id: "garden"])?.value
        XCTAssertEqual(store.visible.map(\.id), [a.id])
        query.search = "  "
        await store.update(items: items, query: query)?.value
        XCTAssertEqual(store.visibleSelection(chosen), chosen)
        await store.update(items: items, query: query, recognizedText: [b.id: "garden"])?.value
        query.search = "garden"
        await store.update(items: items, query: query)?.value
        XCTAssertEqual(store.visible.map(\.id), [b.id])
        query.search = ""
        query.filter = LibrarySmartAlbum.unprotected.route
        query.unprotected = chosen
        await store.update(items: items, query: query)?.value
        XCTAssertEqual(store.visibleSelection(chosen), chosen)
        query.unprotected = [b.id]
        await store.update(items: items, query: query)?.value
        XCTAssertEqual(store.visibleSelection(chosen), [b.id])
    }

    func testSearchAlbumResultsRequireMatchingNamesAndUncoveredMembers() async throws {
        let hit = try item("one.jpg", metadata: ["albums": ["Côast", "Beach"]])
        let tag = try item("two.jpg", metadata: ["albums": ["Trip"], "tags": ["coast"]])
        let covered = try item("hidden.jpg", metadata: ["albums": ["Coast private"], "previewHidden": true])
        let deleted = try item("deleted.jpg", metadata: ["albums": ["Coast old"], "deletedAt": 1])
        let store = LibraryContentStore()
        let query = LibraryQuery(filter: "All", search: "coast", dateSource: .captured, newestFirst: true)
        await store.update(items: [hit, tag, covered, deleted], query: query)?.value
        XCTAssertEqual(store.matchedAlbums, ["Côast": [hit]])
        XCTAssertEqual(Set(store.visible.map(\.id)), [hit.id, tag.id])
        let pending = store.update(items: [covered], query: query)
        XCTAssertTrue(store.matchedAlbums.isEmpty)
        await pending?.value
        XCTAssertTrue(store.matchedAlbums.isEmpty)
        XCTAssertTrue(store.visible.isEmpty)
    }

    func testNewSearchConcealmentAndLockDiscardLateResults() async throws {
        let photo = try item("garden")
        let store = LibraryContentStore()
        var query = LibraryQuery(filter: "All", search: "garden", dateSource: .captured, newestFirst: true)
        let cancelled = store.update(items: [photo], query: query)
        store.cancelPendingSearch()
        await cancelled?.value
        XCTAssertTrue(store.visible.isEmpty)
        await store.update(items: [photo], query: query)?.value
        XCTAssertEqual(store.visible.map(\.id), [photo.id])

        let first = store.update(items: [photo], query: query, recognizedText: [photo.id: "tree"])
        query.search = "beach"
        let second = store.update(items: [photo], query: query)
        await first?.value
        await second?.value
        XCTAssertTrue(store.visible.isEmpty)
        XCTAssertFalse(store.isSearching)

        query.search = "garden"
        let pending = store.update(items: [photo], query: query)
        let hidden = try item("garden", metadata: ["previewHidden": true])
        let concealed = store.update(items: [hidden], query: query)
        XCTAssertTrue(store.visible.isEmpty)
        await pending?.value
        await concealed?.value
        XCTAssertTrue(store.visible.isEmpty)

        let last = store.update(items: [photo], query: query)
        store.update(items: [], query: query, recognizedText: [:])
        await last?.value
        XCTAssertTrue(store.visible.isEmpty)
        XCTAssertTrue(store.sections.isEmpty)
        XCTAssertFalse(store.isSearching)
    }

    func testOnDevicePhotoTextSearchFindsSyntheticImageAndClearsOnHideAndLock() async throws {
        @MainActor func png(_ words: String) -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let size = CGSize(width: 1600, height: 480)
            return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let text = NSAttributedString(string: words, attributes: [
                    .font: UIFont.systemFont(ofSize: 144, weight: .semibold), .foregroundColor: UIColor.black
                ])
                text.draw(at: CGPoint(x: (size.width - text.size().width) / 2, y: (size.height - text.size().height) / 2))
            }
        }

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults.standard
        let keys = [LibraryTextSearch.enabledKey, "libraryNeedsBackup"]
            + CloudProvider.backupProviders.map { "cloudReceipt." + $0.rawValue }
        let prior = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, prior) { defaults.set(value, forKey: key) } }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let vault = VaultModel(engine: engine)
        vault.unlocked = true
        defer { if vault.unlocked { vault.lock() } }
        let first = try await engine.add(data: png("Orchard Garden"), name: "01.png", contentType: "public.png")
        let target = try XCTUnwrap(first.first?.id)
        // Keep another indexed photo visible so lock must clear a nonempty index.
        vault.items = try await engine.add(data: png("Mountain Lake"), name: "02.png", contentType: "public.png")
        let control = try XCTUnwrap(vault.items.first { $0.id != target }?.id)
        let index = vault.textSearch
        let store = LibraryContentStore()
        let query = LibraryQuery(filter: "All", search: "orchard", dateSource: .captured, newestFirst: true)
        await store.update(items: vault.items, query: query)?.value
        XCTAssertTrue(store.visible.isEmpty)

        index.scan(vault: vault)
        guard index.running else { return XCTFail("Photo indexing did not start") }
        for _ in 0..<600 where index.running { try await Task.sleep(nanoseconds: 100_000_000) }
        guard !index.running, index.error == nil else { return XCTFail("Photo indexing did not finish successfully") }
        await store.update(items: vault.items, query: query, recognizedText: index.index.entries)?.value
        XCTAssertTrue(store.visible.map(\.id) == [target], "Only the image containing the word should match")

        guard await vault.setPreviewHidden([target], enabled: true) else { return XCTFail("Could not hide the photo") }
        XCTAssertTrue(vault.items.contains { $0.id == target && $0.isPreviewHidden })
        XCTAssertTrue(index.index.entries[target] == nil)
        // The grid may receive the visibility change before its cached text updates.
        await store.update(items: vault.items, query: query)?.value
        XCTAssertTrue(store.visible.isEmpty)
        await store.update(items: vault.items, query: query, recognizedText: index.index.entries)?.value
        XCTAssertTrue(store.visible.isEmpty)
        XCTAssertTrue(index.index.entries[control]?.isEmpty == false)
        vault.lock()
        XCTAssertTrue(index.index.entries.isEmpty)
        XCTAssertFalse(index.index.enabled)
        XCTAssertFalse(index.running)
    }

    func testUnreadablePhotosWaitForRetryWithoutBlockingNewImports() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = LibraryTextSearch.enabledKey
        let prior = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(prior, forKey: key) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let vault = VaultModel(engine: engine)
        vault.unlocked = true
        let index = vault.textSearch
        // Malformed fixtures exercise real decryption and ImageIO failure,
        // without depending on recognized words or a particular language.
        vault.items = try await engine.add(data: Data([1]), name: "one.jpg", contentType: "public.jpeg")
        var reads = 0
        let observation = index.$status.sink { if $0.hasPrefix("Reading photo ") { reads += 1 } }
        defer { observation.cancel() }
        @MainActor func settle() async throws {
            for _ in 0..<200 where index.running { try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertFalse(index.running)
            XCTAssertNil(index.error)
        }

        index.scan(vault: vault)
        try await settle()
        XCTAssertEqual(reads, 1)
        for _ in 0..<3 {
            await vault.refreshLibraryExtras()
            try await settle()
        }
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(index.status.contains("Index New Photos to retry"))
        vault.items = try await engine.add(data: Data([2]), name: "two.jpg", contentType: "public.jpeg")
        index.resumeWhenIdle(vault: vault)
        try await settle()
        XCTAssertEqual(reads, 2)
        index.scan(vault: vault)
        try await settle()
        XCTAssertEqual(reads, 4)
        let saved = try await engine.searchIndex()
        XCTAssertTrue(saved.entries.isEmpty)

        index.lock()
        await index.load(vault: vault)
        try await settle()
        XCTAssertEqual(reads, 6)
    }

    func testManualIndexingPauseSurvivesReopeningSettingsUntilExplicitResumeOrLock() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = VaultEngine(root: root)
        _ = try await engine.create(password: VaultCode.generateRecovery())
        let vault = VaultModel(engine: engine)
        vault.items = try await engine.add(data: Data([1]), name: "pending.jpg", contentType: "public.jpeg")
        vault.unlocked = true
        let index = vault.textSearch
        index.scan(vault: vault)
        XCTAssertTrue(index.running)
        index.pauseForSession()
        for _ in 0..<100 where index.running { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(index.running)
        await index.load(vault: vault)
        index.resumeWhenIdle(vault: vault)
        XCTAssertTrue(index.pausedByUser)
        XCTAssertFalse(index.running)
        index.scan(vault: vault)
        XCTAssertFalse(index.pausedByUser)
        index.pauseForSession()
        XCTAssertTrue(index.pausedByUser)
        vault.lock()
        XCTAssertFalse(index.pausedByUser)
    }

    func testNotInAnAlbumFiltersSearchAndExcludesDeletedAndInternalItems() async throws {
        let unfiled = try item("Trip photo")
        let explicitlyUnfiled = try item("Receipt", metadata: ["albums": [String]()])
        let legacyFiled = try item("Trip legacy", metadata: ["album": "Travel"])
        let filed = try item("Trip filed", metadata: ["albums": ["Travel", "Favorites"]])
        let deleted = try item("Trip deleted", metadata: ["deletedAt": 1])
        let companion = try item("Trip companion", metadata: ["isCompanion": true])
        let thumbnail = try item("Trip thumbnail", metadata: ["isThumbnail": true])
        let pending = try item("Trip pending", metadata: ["pendingImport": true])
        let items = [unfiled, explicitlyUnfiled, legacyFiled, filed, deleted, companion, thumbnail, pending]
        let store = LibraryContentStore()
        var query = LibraryQuery(filter: LibraryQuery.notInAnAlbum, search: "", dateSource: .captured, newestFirst: true)

        await store.update(items: items, query: query)?.value
        XCTAssertEqual(Set(store.visible.map(\.id)), [unfiled.id, explicitlyUnfiled.id])

        query.search = "Trip"
        await store.update(items: items, query: query)?.value
        XCTAssertEqual(store.visible.map(\.id), [unfiled.id])

        query.filter = "All"
        await store.update(items: items, query: query)?.value
        XCTAssertEqual(Set(store.visible.map(\.id)), [unfiled.id, legacyFiled.id, filed.id])
    }

    func testSmartAlbumCountsMatchRoutesForActiveOriginalsOnly() throws {
        let today = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 12, hour: 12)))
        let captured = try XCTUnwrap(Calendar.current.date(byAdding: .year, value: -1, to: today))
        let old = try item("IMG_1.png", metadata: ["isScreenshot": true, "captured": captured.timeIntervalSinceReferenceDate])
        let byName = try item("Screen Shot 2015.png")
        let falseMatch = try item("Screenshot of a sunset.jpg", metadata: ["isScreenshot": false])
        let movie = try item("trip.mov", type: "com.apple.quicktime-movie", bytes: 100_000_000)
        let document = try item("book.pdf", type: "com.adobe.pdf", bytes: 99_999_999)
        let removed = try item("Screenshot.png", metadata: ["deletedAt": 5])
        let hidden = try item("Screenshot.png", metadata: ["isThumbnail": true])
        let privateClip = try item("private.mov", type: "com.apple.quicktime-movie",
                                   metadata: ["previewHidden": true, "capturedByMe": true, "captured": captured.timeIntervalSinceReferenceDate])
        let privateShot = try item("Screenshot.png", metadata: ["previewHidden": true])
        let items = [old, byName, falseMatch, movie, document, removed, hidden, privateClip, privateShot]
        var query = LibraryQuery(filter: "All", search: "", dateSource: .imported, newestFirst: true,
                                 albumDay: today, unprotected: [old.id, movie.id, removed.id, privateClip.id], includeSmartCounts: true)
        let store = LibraryContentStore()
        store.update(items: items, query: query)
        let expected: [LibrarySmartAlbum: Set<UUID>] = [
            .screenshots: [old.id, byName.id], .videos: [movie.id], .capturedByMe: [privateClip.id],
            .anniversary: [old.id], .unprotected: [old.id, movie.id, privateClip.id]
        ]
        for group in LibrarySmartAlbum.allCases {
            XCTAssertEqual(store.smartCounts[group], expected[group]?.count)
            query.filter = group.route
            store.update(items: items, query: query)
            XCTAssertEqual(Set(store.visible.map(\.id)), expected[group])
        }
        query.filter = LibrarySmartAlbum.unprotected.route
        query.unprotected = []
        store.update(items: items, query: query)
        XCTAssertTrue(store.visible.isEmpty)
        query.filter = LibrarySmartAlbum.anniversary.route
        query.albumDay = captured
        store.update(items: items, query: query)
        XCTAssertTrue(store.visible.isEmpty)
        XCTAssertNil(LibrarySmartAlbum(route: "album:Videos"))
        XCTAssertNil(LibrarySmartAlbum(route: "smart:large"))
        query.filter = "Hidden"
        store.update(items: items, query: query)
        XCTAssertEqual(Set(store.visible.map(\.id)), [privateClip.id, privateShot.id])
        XCTAssertTrue(store.visible.allSatisfy(\.isPreviewHidden))
        XCTAssertNil(LibrarySmartAlbum(route: "smart:documents"))
        query.manualOrder = [privateShot.id, privateClip.id]
        store.update(items: items, query: query)
        XCTAssertEqual(store.sections.count, 1)
        XCTAssertEqual(store.sections.first?.items.map(\.id), query.manualOrder)
        query.manualOrder?.reverse()
        store.update(items: items, query: query)
        XCTAssertEqual(store.sections.first?.items.map(\.id), query.manualOrder)
    }

    func testAlbumDirectoryReusesMembershipsAndHonorsOrderAndCoverChanges() throws {
        let later = try item("later.jpg", metadata: ["albums": ["Garden", "Trip"], "albumOrder": [2, 1]])
        let earlier = try item("earlier.jpg", metadata: ["albums": ["Garden"], "albumOrder": [1], "favorite": true])
        let unfiled = try item("unfiled.jpg")
        let removed = try item("deleted.jpg", metadata: ["albums": ["Old"], "deletedAt": 5, "favorite": true])
        let internalFile = try item("copy.jpg", metadata: ["albums": ["Old"], "isThumbnail": true])
        let items = [later, earlier, unfiled, removed, internalFile]
        let store = LibraryContentStore()
        var query = LibraryQuery(filter: "All", search: "", dateSource: .captured, newestFirst: true,
                                 includeSmartCounts: true)
        XCTAssertNil(store.albumMemberships(matching: []))
        XCTAssertNil(store.activeSmartCounts)
        store.update(items: items, query: query)
        let directory = try XCTUnwrap(store.albumMemberships(matching: items))
        XCTAssertEqual(directory.count, 3)
        XCTAssertEqual(directory.favoriteCount, 1)
        XCTAssertEqual(directory.names, ["Garden", "Trip"])
        XCTAssertNotNil(store.activeSmartCounts)
        let automatic = directory.cover(named: "Garden", preference: .init())
        XCTAssertEqual(automatic.tiles.map(\.id), [earlier.id, later.id])
        let custom = directory.cover(named: "Garden", preference: .init(coverID: later.id))
        XCTAssertEqual(custom.tiles.map(\.id), [later.id])
        XCTAssertEqual(custom.count, 2)
        query.filter = "album:Trip"
        query.includeSmartCounts = false
        store.update(items: items, query: query)
        XCTAssertNil(store.activeSmartCounts)
        XCTAssertTrue(store.albumMemberships(matching: items) === directory)
        XCTAssertEqual(directory.cover(named: "Garden", preference: .init()), automatic)
    }

    func testAlbumDirectoryDiscardsStaleCoversOnHideRenameAndLock() throws {
        var original = try item("one.jpg", metadata: ["albums": ["Garden"]])
        let query = LibraryQuery(filter: "All", search: "", dateSource: .captured, newestFirst: false)
        let store = LibraryContentStore()
        store.update(items: [original], query: query)
        let first = try XCTUnwrap(store.albumMemberships(matching: [original]))
        XCTAssertEqual(first.cover(named: "Garden", preference: .init()).tiles, [original])
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        fields["previewHidden"] = true
        original = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertNil(store.albumMemberships(matching: [original]))
        store.update(items: [original], query: query)
        XCTAssertTrue(first.cover(named: "Garden", preference: .init()).tiles.isEmpty)
        let hidden = try XCTUnwrap(store.albumMemberships(matching: [original]))
        XCTAssertEqual(hidden.cover(named: "Garden", preference: .init()).tiles.first?.isPreviewHidden, true)
        original.albums = ["Porch"]
        store.update(items: [original], query: query)
        XCTAssertTrue(hidden.names.isEmpty)
        let renamed = try XCTUnwrap(store.albumMemberships(matching: [original]))
        XCTAssertEqual(renamed.names, ["Porch"])
        XCTAssertEqual(renamed.cover(named: "Porch", preference: .init()).count, 1)
        store.update(items: [], query: query)
        XCTAssertTrue(renamed.names.isEmpty)
        XCTAssertTrue(renamed.cover(named: "Porch", preference: .init()).tiles.isEmpty)
        XCTAssertNil(store.albumMemberships(matching: [original]))
        XCTAssertEqual(store.albumMemberships(matching: [])?.count, 0)
    }

    func testAlbumCoverRequiresCurrentRouteAndRechecksConcealment() throws {
        let first = try item("one.jpg", metadata: ["albums": ["Garden"]])
        var second = try item("two.jpg", metadata: ["albums": ["Garden"]])
        let other = try item("outside.jpg", metadata: ["albums": ["City"]])
        let store = LibraryContentStore()
        var query = LibraryQuery(filter: "All", search: "", dateSource: .captured, newestFirst: true)
        store.update(items: [first, second, other], query: query)
        XCTAssertNil(store.albumCover(named: "Garden", preference: .init()))
        query.filter = "album:Garden"
        store.update(items: [first, second, other], query: query)
        let automatic = try XCTUnwrap(store.albumCover(named: "Garden", preference: .init()))
        XCTAssertEqual(automatic.count, 2)
        XCTAssertEqual(Set(automatic.tiles.map(\.id)), [first.id, second.id])
        let explicit = AlbumPreference(coverID: second.id)
        XCTAssertEqual(store.albumCover(named: "Garden", preference: explicit)?.tiles.map(\.id), [second.id])
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(second)) as? [String: Any])
        fields["previewHidden"] = true
        second = try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: fields))
        store.update(items: [first, second, other], query: query)
        XCTAssertEqual(store.albumCover(named: "Garden", preference: explicit)?.tiles.first?.isPreviewHidden, true)
        query.filter = "album:City"
        store.update(items: [first, second, other], query: query)
        XCTAssertNil(store.albumCover(named: "Garden", preference: explicit))
        XCTAssertEqual(store.albumCover(named: "City", preference: .init())?.tiles.map(\.id), [other.id])
    }

    func testMonthHeadersUseActiveDateSourceAndKeepSectionIDs() throws {
        var first = try item("first.jpg")
        var second = try item("second.jpg")
        first.captured = Date(timeIntervalSince1970: 1_636_000_000)
        second.captured = Date(timeIntervalSince1970: 1_696_000_000)
        let groups = LibraryPresentation.sections([first, second], source: .captured, newestFirst: true)
        let months = groups.compactMap(LibraryOverviewMonth.init)
        XCTAssertEqual(months.count, 2)
        XCTAssertEqual(months.map(\.id), groups.map(\.id))
        XCTAssertEqual(months.map(\.date), groups.map(\.date))
        let imported = LibraryPresentation.sections([first, second], source: .imported, newestFirst: false)
        XCTAssertEqual(imported.compactMap(LibraryOverviewMonth.init).count, 1)
    }

    func testCoordinateEntryAcceptsNegativeAndCommaDecimalsAndRejectsInvalidRanges() {
        XCTAssertEqual(CaptureMetadataEditor.coordinate(" −33,25 ", limit: 90), -33.25)
        XCTAssertEqual(CaptureMetadataEditor.coordinate("179.123", limit: 180), 179.123)
        XCTAssertNil(CaptureMetadataEditor.coordinate("NaN", limit: 90))
        XCTAssertNil(CaptureMetadataEditor.coordinate("90.001", limit: 90))
        XCTAssertNil(CaptureMetadataEditor.coordinate("-181", limit: 180))
    }

    func testDatePickerChangesOnlyTheDisplayedMinuteAndDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let original = Date(timeIntervalSinceReferenceDate: 86_397.625)
        let nextMinute = Date(timeIntervalSinceReferenceDate: 86_400)
        let changed = CaptureMetadataEditor.updatingMinute(of: original, to: nextMinute, calendar: calendar)
        XCTAssertEqual(changed, nextMinute.addingTimeInterval(57.625))
        XCTAssertEqual(CaptureMetadataEditor.updatingMinute(of: changed, to: original, calendar: calendar), original)
        XCTAssertEqual(CaptureMetadataEditor.updatingMinute(of: original, to: original, calendar: calendar), original)
    }

    func testDetailsBackupSummaryUsesOnlyVerifiedCopiesOfThisOriginal() throws {
        let photo = try item("seed.jpg"), other = try item("another.jpg")
        let library = UUID(), account = UUID()
        var receipt = CloudReceipt()
        receipt.vaultID = library
        receipt.connectionID = account
        receipt.snapshotID = UUID()
        receipt.saved = Date()
        receipt.itemIDs = [other.id]
        receipt.catalogSHA256 = String(repeating: "f", count: 64)
        var preferences = CloudPreferences()
        func summary(files: Bool = false, uploading: CloudProvider? = nil) -> String {
            let report = BackupHealth(items: [photo], libraryID: library, preferences: preferences,
                approved: [.mega: account, .koofr: account], receipts: [.mega: receipt],
                currentFilesCopy: files, automaticFolderPending: false)
            return MediaBackupSummary.text(for: photo.id, report: report, uploading: uploading)
        }
        XCTAssertEqual(summary(), "No verified backup")
        XCTAssertEqual(summary(files: true), "Original saved in Files")
        preferences.mega.mode = .automatic
        XCTAssertEqual(summary(), "MEGA backup pending")
        XCTAssertEqual(summary(uploading: .mega), "Backing up to MEGA")
        receipt.itemIDs.insert(photo.id)
        XCTAssertEqual(summary(), "Original saved in MEGA")
        receipt.connectionID = UUID()
        XCTAssertEqual(summary(), "MEGA backup pending")
        receipt.connectionID = account
        receipt.failedItemIDs = [photo.id]
        XCTAssertEqual(summary(files: true), "Original saved in Files · MEGA backup failed")
        preferences.mega.blocked = [photo.id]
        XCTAssertEqual(summary(), "No verified backup")
        XCTAssertEqual(summary(files: true), "Original saved in Files")
        receipt.failedItemIDs = nil
        // An exclusion blocks future uploads without erasing the recorded original.
        preferences.mega.blocked = [photo.id]
        preferences.koofr.mode = .automatic
        XCTAssertEqual(summary(), "Original saved in MEGA · Koofr backup pending")
    }

    private func item(_ name: String, type: String = "public.jpeg", bytes: Int = 1, metadata: [String: Any] = [:]) throws -> VaultItem {
        var json = metadata
        json["id"] = UUID().uuidString
        json["name"] = name
        json["contentType"] = type
        json["byteCount"] = bytes
        json["added"] = 0
        return try JSONDecoder().decode(VaultItem.self, from: JSONSerialization.data(withJSONObject: json))
    }
}
