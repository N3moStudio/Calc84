#if os(iOS)
import XCTest
@testable import CalcCore
@testable import Calc84

@MainActor
final class BackupSelectionTests: XCTestCase {
    private let fm = FileManager.default
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let secret = VaultCode.generateRecovery()
    private let original = Data(repeating: 37, count: 24_000)

    private func sample() throws -> (file: URL, parts: BackupPartSet) {
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { [root] in try FileManager.default.removeItem(at: root) }
        let vault = VaultRepository(root: root.appendingPathComponent("seed"))
        try vault.create(password: secret)
        _ = try vault.add(data: original, name: "sample.bin", contentType: "public.data")
        let file = root.appendingPathComponent("no-extension")
        try vault.exportBackup(to: file)
        return (file, try BackupPartSet.split(file, into: root, partBytes: 8192))
    }

    private func settle(_ input: BackupInputModel) async throws {
        for _ in 0..<400 where input.working { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertFalse(input.working)
    }

    func testReviewOutlivesPickerAndCannotDeleteReplacementAtOldURL() async throws {
        let (url, _) = try sample()
        let input = BackupInputModel()
        input.choose(.file)
        let request = try XCTUnwrap(input.request)
        input.pickedCopies([BackupSelection.pickerCopy(url, backupOnly: true)], for: request)
        input.fileSheetClosed()
        XCTAssertFalse(fm.fileExists(atPath: url.path))
        let replacement = Data("another selection".utf8)
        try replacement.write(to: url, options: .withoutOverwriting)
        try await settle(input)
        let selected = try XCTUnwrap(input.backup)
        XCTAssertEqual(selected.displayName, url.lastPathComponent)
        XCTAssertNotEqual(selected.url, url)
        let review = BackupReviewModel()
        defer { review.clear() }
        review.prepare(selected, key: secret)
        for _ in 0..<600 where review.working { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(review.readyToImport)
        XCTAssertEqual(review.items.count, 1)
        XCTAssertEqual(try Data(contentsOf: url), replacement)
    }

    func testSingleSetupVerifiesOnAddAndCanRetryCreationWithoutThePickerCopy() async throws {
        let (file, parts) = try sample()
        let input = BackupInputModel()
        input.choose(.file)
        input.pickedCopies([BackupSelection(file, owned: true)], for: try XCTUnwrap(input.request))
        try await settle(input)
        XCTAssertNil(input.readySingleID)
        let chosen = try XCTUnwrap(input.backup?.id)
        var field = BackupFileKey(chosen)
        XCTAssertFalse(field.matches(input.readySingleID))
        XCTAssertFalse(BackupFileKey().matches(nil))
        field.edit("before dismissal", from: chosen, readyID: input.readySingleID)
        XCTAssertTrue(field.text.isEmpty)
        input.fileSheetClosed()
        let id = try XCTUnwrap(input.readySingleID)
        XCTAssertTrue(field.matches(id))
        field.edit("correct field", from: chosen, readyID: input.readySingleID)
        field.edit("stale callback", from: UUID(), readyID: input.readySingleID)
        XCTAssertEqual(field.text, "correct field")
        let bytes = try XCTUnwrap(input.backup?.source.size())
        var entries = [SetupEntry]()
        defer { withExtendedLifetime(entries) {} }
        func add() -> Bool {
            input.openForSetup(field, matching: id) { opened in
                entries.append(.ready(opened))
                return true
            }
        }
        field.text = "incorrect disposable password"
        XCTAssertTrue(add())
        try await settle(input)
        XCTAssertNotNil(input.error)
        XCTAssertTrue(entries.isEmpty)
        XCTAssertEqual(input.readySingleID, id)
        XCTAssertTrue(fm.fileExists(atPath: file.path))

        field.text = secret
        XCTAssertTrue(add())
        field = BackupFileKey(id)
        XCTAssertTrue(input.working)
        try await settle(input)
        XCTAssertNil(input.error)
        XCTAssertNil(input.backup)
        XCTAssertEqual(entries.map(\.id), [id])
        XCTAssertEqual(entries.map(\.name), [file.lastPathComponent])
        XCTAssertEqual(try SetupEntry.additionalBytes(for: entries), bytes)
        XCTAssertFalse(fm.fileExists(atPath: file.path))

        // Another picker can reuse the name, return a different set or be cleared.
        let replacement = Data("different file".utf8)
        try replacement.write(to: file)
        input.choose(.file)
        input.pickedCopies(parts.urls.map { BackupSelection($0, owned: true) }, for: try XCTUnwrap(input.request))
        input.fileSheetClosed()
        try await settle(input)
        XCTAssertNotNil(input.readySingleID)
        input.clearSelection()
        let engine = VaultEngine(root: root.appendingPathComponent("setup"))
        do {
            _ = try await engine.initializeFromSources(entries.map(\.source), recovery: secret)
            XCTFail("Setup must require a new recovery key")
        } catch VaultError.invalidRecovery {}
        let newKey = VaultCode.generateRecovery()
        _ = try await engine.initializeFromSources(entries.map(\.source), recovery: newKey)
        await engine.lock()
        let restored = try await engine.unlock(password: newKey)
        XCTAssertEqual(restored.map(\.name), ["sample.bin"])
        let item = try XCTUnwrap(restored.first)
        let data = try await engine.contents(id: item.id)
        XCTAssertEqual(data, original)
        XCTAssertEqual(try Data(contentsOf: file), replacement)
    }

    func testSingleSetupBindsKeyToSelectionAndDiscardsCancelledOrStaleResults() async throws {
        let (file, parts) = try sample()
        let input = BackupInputModel()
        input.usePrepared(try BackupSelection.groupedCopies(parts.urls.reversed().map { BackupSelection($0, owned: true) }))
        let id = try XCTUnwrap(input.readySingleID)
        var field = BackupFileKey(id)
        field.text = secret
        var old = BackupFileKey(UUID())
        old.text = secret
        let unexpected: @MainActor (OpenedSetupBackup) -> Bool = { _ in
            XCTFail("Unexpected setup callback")
            return true
        }
        XCTAssertFalse(input.openForSetup(old, matching: id, accept: unexpected))
        XCTAssertFalse(input.openForSetup(field, matching: UUID(), accept: unexpected))
        XCTAssertTrue(input.openForSetup(field, matching: id, accept: unexpected))
        XCTAssertFalse(input.openForSetup(field, matching: id, accept: unexpected))
        input.cancelPreparation()
        try await settle(input)
        XCTAssertEqual(input.readySingleID, id)
        XCTAssertNil(input.error)

        // The setup session can disappear while the stage is being authenticated.
        var rejected: UUID?
        XCTAssertTrue(input.openForSetup(field, matching: id) { opened in
            rejected = opened.id
            return false
        })
        try await settle(input)
        XCTAssertEqual(rejected, id)
        XCTAssertEqual(input.readySingleID, id)
        XCTAssertTrue(input.openForSetup(field, matching: id, accept: unexpected))
        input.invalidate()
        input.prepare(file)
        try await settle(input)
        let next = try XCTUnwrap(input.readySingleID)
        XCTAssertNotEqual(next, id)
        field.edit("new file appeared", from: next, readyID: input.readySingleID)
        XCTAssertNil(field.key(for: input.backup))
        XCTAssertTrue(field.text == secret)
        var replacement = BackupFileKey(next)
        replacement.edit("old field callback", from: id, readyID: input.readySingleID)
        XCTAssertTrue(replacement.text.isEmpty)
        XCTAssertFalse(input.openForSetup(field, matching: next, accept: unexpected))
        XCTAssertTrue(parts.urls.allSatisfy { !fm.fileExists(atPath: $0.path) })
        XCTAssertNil(input.error)
        try BackupFileProbe.validate(file)
    }

    func testMixedSelectionKeepsExactlyOneLeasePerMemberUntilItsLastReaderFinishes() throws {
        let (file, parts) = try sample()
        let urls = try parts.urls.enumerated().map { index, url in
            let renamed = root.appendingPathComponent("renamed-\(index)")
            try fm.moveItem(at: url, to: renamed)
            return renamed
        }
        func restore() throws {
            var mixed = Array(urls.reversed())
            mixed.insert(file, at: 1)
            let groups = try BackupSelection.groupedCopies(mixed.map { BackupSelection($0, owned: true) })
            XCTAssertEqual(groups.map(\.source.urls), [urls, [file]])
            XCTAssertNotEqual(groups[0].id, groups[1].id)
            let backup = groups[0]
            defer { withExtendedLifetime(groups) {} }
            XCTAssertEqual(backup.url, urls[0])
            XCTAssertEqual(try backup.source.size(), try BackupArchiveSource.single(file).size())
            for url in mixed {
                XCTAssertTrue(fm.fileExists(atPath: url.path))
                #if !targetEnvironment(simulator)
                let info = try fm.attributesOfItem(atPath: url.path)
                let attribute = info[.protectionKey]
                let protection = (attribute as? FileProtectionType)?.rawValue ?? attribute as? String
                XCTAssertEqual(protection, FileProtectionType.complete.rawValue)
                #endif
            }
            let restored = VaultRepository(root: root.appendingPathComponent("restored"))
            try restored.restore(from: backup.source, password: secret)
            let item = try XCTUnwrap(restored.items.first)
            XCTAssertEqual(try restored.contents(of: item.id), original)
        }
        try restore()
        for url in urls + [file] { XCTAssertFalse(fm.fileExists(atPath: url.path)) }
    }

    func testMissingAndDuplicateOrdinalsAndInvalidMagicFailBeforePublishingAnySelection() throws {
        let (file, parts) = try sample()
        let selections = parts.urls.map { BackupSelection($0, owned: true) }
        let count = selections.count
        var missing = selections
        missing.remove(at: 1)
        XCTAssertThrowsError(try BackupSelection.groupedCopies([BackupSelection(file)] + missing)) {
            XCTAssertEqual($0 as? BackupPartError, .missing(id: parts.id, parts: [2], expected: count))
        }
        XCTAssertThrowsError(try BackupSelection.groupedCopies(selections + [selections[1]])) {
            XCTAssertEqual($0 as? BackupPartError, .duplicate(id: parts.id, part: 2, expected: count))
        }
        let invalid = root.appendingPathComponent("wrong.calc84part")
        try Data("invalid file contents".utf8).write(to: invalid)
        XCTAssertThrowsError(try BackupSelection.groupedCopies([BackupSelection(invalid, owned: true)]))
        try BackupFileProbe.validate(file)
    }

    func testUnownedAndUnexpectedPickerLocationsAreCopiedWithoutDeletingOriginals() throws {
        let (file, _) = try sample()
        let cache = try XCTUnwrap(fm.urls(for: .cachesDirectory, in: .userDomainMask).first)
        let outside = cache.appendingPathComponent(UUID().uuidString)
        try fm.copyItem(at: file, to: outside)
        defer { try? fm.removeItem(at: outside) }
        let digest = try BackupCopy.digest(file)
        func prepare(_ url: URL, claimed: Bool) throws -> URL {
            let staged = try BackupSelection.backupFile(BackupSelection(url, owned: claimed))
            defer { withExtendedLifetime(staged) {} }
            XCTAssertNotEqual(staged.url, url)
            XCTAssertEqual(staged.sourceURL, url)
            XCTAssertEqual(staged.source.urls, [staged.url])
            try BackupCopy.verify(staged.url, expected: digest)
            return staged.url
        }
        let first = try prepare(file, claimed: false)
        let second = try prepare(outside, claimed: true)
        for url in [first, second] { XCTAssertFalse(fm.fileExists(atPath: url.path)) }
        for url in [file, outside] { try BackupCopy.verify(url, expected: digest) }
    }

    func testCleanupNeverUnlinksAReplacementAtTheSamePath() throws {
        let (file, _) = try sample()
        let replacement = Data("another file".utf8)
        func replace() throws {
            let original = BackupSelection(file, owned: true)
            try replacement.write(to: file, options: .atomic)
            XCTAssertThrowsError(try BackupSelection.groupedCopies([original]))
        }
        try replace()
        XCTAssertEqual(try Data(contentsOf: file), replacement)
    }

    func testQueueUsesLogicalGroupsAndRejectsLateCallbacksAndCancelledWork() async throws {
        let (file, parts) = try sample()
        let copies = (parts.urls.reversed() + [file]).map { BackupSelection($0, owned: true) }
        let input = BackupInputModel()
        func request() throws -> BackupInputModel.Request {
            input.choose(.file)
            return try XCTUnwrap(input.request)
        }
        let stale = try request()
        input.selectionCancelled()
        let current = try request()
        input.pickedCopies(copies, for: stale)
        XCTAssertEqual(input.request?.id, current.id)
        input.pickedCopies(copies, for: current)
        input.cancelPreparation()
        try await settle(input)
        XCTAssertNil(input.backup)
        XCTAssertTrue(input.remaining.isEmpty)
        input.pickedCopies(copies, for: try request(), multiple: false)
        try await settle(input)
        XCTAssertNil(input.backup)
        XCTAssertNotNil(input.error)
        XCTAssertTrue(input.remaining.isEmpty)
        input.pickedCopies(copies, for: try request())
        try await settle(input)
        XCTAssertEqual(input.backup?.source.urls, parts.urls)
        XCTAssertEqual(input.remaining.map(\.source.urls), [[file]])
        let first = input.backup?.id
        input.nextCopy()
        XCTAssertEqual(input.backup?.source.urls, [file])
        XCTAssertNotEqual(input.backup?.id, first)
        XCTAssertTrue(input.remaining.isEmpty)
        input.pickedCopies(Array(copies.dropLast()), for: try request(), multiple: false)
        try await settle(input)
        XCTAssertEqual(input.backup?.source.urls, parts.urls)
        XCTAssertNotEqual(input.backup?.id, first)
        input.pickedCopies(Array(copies.dropFirst().dropLast()), for: try request())
        try await settle(input)
        XCTAssertNil(input.backup)
        XCTAssertTrue(input.error?.contains("Missing part \(parts.urls.count)") == true)
        XCTAssertTrue(input.remaining.isEmpty)
    }

    func testPartRetriesKeepTheOtherBackupsAndRejectUnrelatedOrDuplicateParts() async throws {
        let (file, parts) = try sample()
        let other = try BackupPartSet.split(file, into: root, partBytes: 8192)
        let selected = parts.urls.map { BackupSelection($0, owned: true) }
        let single = BackupSelection(file, owned: true)
        let input = BackupInputModel()
        func pick(_ files: [BackupSelection]) async throws {
            input.choose(.file)
            input.pickedCopies(files, for: try XCTUnwrap(input.request))
            try await settle(input)
        }
        try await pick([single, selected[0]] + Array(selected.dropFirst(3)))
        XCTAssertTrue(input.hasMissingParts)
        XCTAssertTrue(input.selections.isEmpty)
        let missing = try XCTUnwrap(input.missingPartMessage)
        XCTAssertTrue(missing.contains("2") && missing.contains("3"))
        try await pick([])
        XCTAssertEqual(input.missingPartMessage, missing)
        for unrelated in [single, selected[0], BackupSelection(other.urls[1], owned: true)] {
            try await pick([unrelated])
            XCTAssertEqual(input.missingPartMessage, missing)
            XCTAssertTrue(input.selections.isEmpty)
        }
        try await pick([selected[2]])
        XCTAssertTrue(input.missingPartMessage?.contains("Missing part 2 of") == true)
        try await pick([selected[1]])
        XCTAssertFalse(input.hasMissingParts)
        XCTAssertNil(input.error)
        XCTAssertEqual(input.selections.map(\.source.urls), [[file], parts.urls])
        input.clearSelection()
        XCTAssertTrue(input.selections.isEmpty)
        XCTAssertTrue(input.remaining.isEmpty)
    }

    func testFilesRouteSeparatesDocumentsFromBackupsAndRecognizesRenamedParts() throws {
        let (file, parts) = try sample()
        let docs = try ["first.txt", "second.pdf"].map { name -> BackupSelection in
            let url = root.appendingPathComponent(name)
            try Data("Synthetic ordinary document".utf8).write(to: url)
            return BackupSelection(url, owned: true)
        }
        guard case .documents(let chosen) = try FilesImportSelection.inspect(docs) else {
            return XCTFail("Documents should enter the normal inbox.")
        }
        XCTAssertEqual(chosen.map(\.id), docs.map(\.id))
        let single = BackupSelection(file, owned: true)
        let members = try parts.urls.enumerated().map { index, url in
            let renamed = root.appendingPathComponent("number-\(index).bin")
            try fm.moveItem(at: url, to: renamed)
            return BackupSelection(renamed, owned: true)
        }
        XCTAssertThrowsError(try FilesImportSelection.inspect(docs + [single]))
        XCTAssertThrowsError(try FilesImportSelection.inspect([members[0]] + docs))
        XCTAssertThrowsError(try FilesImportSelection.inspect([BackupSelection(root)]))
        var pending: BackupSelection.MissingParts?
        do {
            _ = try FilesImportSelection.inspect([single] + Array(members.dropFirst()))
            XCTFail("An incomplete backup must remain pending.")
        } catch let missing as BackupSelection.MissingParts {
            pending = missing
            XCTAssertEqual(missing.numbers, [1])
        }
        XCTAssertThrowsError(try FilesImportSelection.inspect(docs, adding: pending))
        guard case .backups(let groups) = try FilesImportSelection.inspect([members[0]], adding: pending) else {
            return XCTFail("A complete set must route to backup review.")
        }
        XCTAssertEqual(groups.map(\.source.urls), [[file], members.map(\.url)])
        XCTAssertEqual(try groups[1].source.size(), try groups[0].source.size())
    }

    func testPrivacyInvalidationRetiresPickerAndOldWorkerBeforeNextSelection() async throws {
        let (file, _) = try sample()
        let input = BackupInputModel()
        input.choose(.file)
        let old = try XCTUnwrap(input.request)
        input.invalidate()
        input.pickedCopies([BackupSelection(file)], for: old)
        XCTAssertFalse(input.isChoosing || input.working || input.hasMissingParts)
        XCTAssertNil(input.request)
        XCTAssertTrue(input.selections.isEmpty)
        input.prepare(file)
        XCTAssertTrue(input.working)
        input.invalidate()
        input.choose(.file)
        let current = try XCTUnwrap(input.request)
        input.pickedCopies([BackupSelection(file)], for: old)
        XCTAssertEqual(input.request?.id, current.id)
        input.pickedCopies([BackupSelection(file)], for: current)
        try await settle(input)
        XCTAssertEqual(input.selections.count, 1)
        XCTAssertEqual(input.backup?.sourceURL, file)
        XCTAssertNil(input.error)
    }

    func testMultipleSelectionWaitsForBothSheetAndGroupingInEitherOrder() async throws {
        let (file, parts) = try sample()
        let input = BackupInputModel()
        for early in [true, false] {
            input.choose(.file)
            let request = try XCTUnwrap(input.request)
            if early { input.isChoosing = false; input.fileSheetClosed() }
            XCTAssertNil(input.readyGroupID)
            input.pickedCopies(([file] + parts.urls).map { BackupSelection($0) }, for: request)
            try await settle(input)
            XCTAssertEqual(input.selections.count, 2)
            if !early {
                XCTAssertNil(input.readyGroupID)
                input.fileSheetClosed()
            }
            XCTAssertEqual(input.readyGroupID, try XCTUnwrap(input.backup).id)
            input.invalidate()
            XCTAssertNil(input.readyGroupID)
            XCTAssertTrue(input.selections.isEmpty)
        }
    }

    func testStartOverReleasesIncompleteSelectionAndRejectsAStaleRetry() async throws {
        let (file, parts) = try sample()
        let input = BackupInputModel()
        let partial = Array(parts.urls.dropLast())
        input.choose(.file)
        input.pickedCopies(partial.map { BackupSelection($0, owned: true) }, for: try XCTUnwrap(input.request))
        try await settle(input)
        XCTAssertTrue(input.hasMissingParts)
        XCTAssertTrue(partial.allSatisfy { fm.fileExists(atPath: $0.path) })
        input.choose(.file)
        let stale = try XCTUnwrap(input.request)
        input.isChoosing = false
        input.fileSheetClosed()
        input.clearSelection()
        XCTAssertFalse(input.hasMissingParts)
        XCTAssertTrue(partial.allSatisfy { !fm.fileExists(atPath: $0.path) })
        input.pickedCopies([BackupSelection(file)], for: stale)
        XCTAssertNil(input.backup)
        XCTAssertFalse(input.working)
        try BackupFileProbe.validate(file)
    }

    func testReplacementPickerDismissalDoesNotAutoOpenPreviousMultipleSelection() async throws {
        let (file, parts) = try sample()
        let input = BackupInputModel()
        for cancelled in [false, true] {
            for early in [true, false] {
                input.invalidate()
                input.choose(.file)
                input.pickedCopies(([file] + parts.urls).map { BackupSelection($0) }, for: try XCTUnwrap(input.request))
                input.fileSheetClosed()
                try await settle(input)
                let initial = try XCTUnwrap(input.automaticGroupID)
                XCTAssertTrue(input.beginOpeningGroup())
                let initialOrder = input.selections.map(\.id)
                // User closes Open Backups and chooses a replacement.
                input.choose(.file)
                let request = try XCTUnwrap(input.request)
                XCTAssertNil(input.automaticGroupID)
                if early {
                    input.isChoosing = false; input.fileSheetClosed()
                    XCTAssertNil(input.automaticGroupID, "Picker dismissed before callback, previous selection must not auto-present")
                }
                let replacement = cancelled ? [] : (parts.urls + [file]).map { BackupSelection($0) }
                input.pickedCopies(replacement, for: request)
                if !early { input.fileSheetClosed() }
                try await settle(input)
                if cancelled {
                    XCTAssertEqual(input.selections.map(\.id), initialOrder)
                    XCTAssertNil(input.automaticGroupID, "Cancelling a replacement must not auto-reopen a previously closed group")
                    XCTAssertTrue(input.beginOpeningGroup(), "An explicit Open Backups can resume these files")
                } else {
                    XCTAssertNotEqual(try XCTUnwrap(input.automaticGroupID), initial)
                    XCTAssertEqual(input.selections.map(\.source.urls.count), [parts.urls.count, 1])
                }
            }
        }
    }

    func testCheckRejectsAnExtraBackupBeforeAskingForMissingParts() async throws {
        let (file, parts) = try sample()
        let input = BackupInputModel()
        input.choose(.file)
        let captures = ([file] + Array(parts.urls.dropLast())).map { BackupSelection($0) }
        input.pickedCopies(captures, for: try XCTUnwrap(input.request), multiple: false)
        input.fileSheetClosed()
        try await settle(input)
        XCTAssertTrue(input.selections.isEmpty)
        XCTAssertFalse(input.hasMissingParts, "A single check cannot succeed by providing another piece of a second backup")
        XCTAssertTrue(input.error?.contains("Choose one backup") == true)
        // Selecting only the incomplete set should still accept just the missing part.
        input.choose(.file)
        input.pickedCopies(Array(captures.dropFirst()), for: try XCTUnwrap(input.request), multiple: false)
        input.fileSheetClosed()
        try await settle(input)
        XCTAssertTrue(input.hasMissingParts)
        input.choose(.file)
        let last = BackupSelection(try XCTUnwrap(parts.urls.last))
        input.pickedCopies([last], for: try XCTUnwrap(input.request), multiple: false)
        input.fileSheetClosed()
        try await settle(input)
        XCTAssertNil(input.error)
        XCTAssertFalse(input.hasMissingParts)
        XCTAssertEqual(input.selections.map(\.source.urls.count), [parts.urls.count])
        XCTAssertNil(input.automaticGroupID)
    }

    func testManualOpenAfterDismissalRetiresAnOutstandingPickerResult() async throws {
        let (file, parts) = try sample()
        let input = BackupInputModel()
        input.choose(.file)
        let files = ([file] + parts.urls).map { BackupSelection($0) }
        input.pickedCopies(files, for: try XCTUnwrap(input.request))
        input.fileSheetClosed()
        try await settle(input)
        let original = input.selections.map(\.id)
        input.choose(.file)
        let stale = try XCTUnwrap(input.request)
        input.isChoosing = false
        input.fileSheetClosed()
        XCTAssertNil(input.automaticGroupID)
        XCTAssertTrue(input.beginOpeningGroup())
        input.pickedCopies(Array(files.reversed()), for: stale)
        XCTAssertFalse(input.working)
        XCTAssertEqual(input.selections.map(\.id), original)
        XCTAssertNil(input.request)
    }

    func testRepeatedExistingPickerPartCallbackDoesNotInvalidateMissingPartRetry() async throws {
        let (_, parts) = try sample()
        let input = BackupInputModel()
        func select(_ urls: [URL]) async throws {
            input.choose(.file)
            let token = try XCTUnwrap(input.request)
            input.pickedCopies(urls.map { BackupSelection($0, owned: true) }, for: token)
            input.fileSheetClosed()
            try await settle(input)
        }
        try await select(Array(parts.urls.dropLast()))
        let missing = try XCTUnwrap(input.missingPartMessage)
        // As if the user selects a duplicate of the first part a second time
        // and Files returns a reference to exactly the same temporary file.
        try await select([parts.urls[0]])
        XCTAssertEqual(input.missingPartMessage, missing)
        XCTAssertTrue(fm.fileExists(atPath: parts.urls[0].path))
        try await select([try XCTUnwrap(parts.urls.last)])
        XCTAssertNil(input.error)
        XCTAssertEqual(input.backup?.source.urls, parts.urls)
        input.clearSelection()
        XCTAssertTrue(parts.urls.allSatisfy { !fm.fileExists(atPath: $0.path) })
    }

    func testSubmittingRemainingPartsForTwoSeparateSetsPreservesOrder() async throws {
        let (file, first) = try sample()
        let second = try BackupPartSet.split(file, into: root, partBytes: 8192)
        let input = BackupInputModel()
        func select(_ urls: [URL]) async throws {
            input.choose(.file)
            let token = try XCTUnwrap(input.request)
            input.pickedCopies(urls.map { BackupSelection($0, owned: true) }, for: token)
            input.fileSheetClosed()
            try await settle(input)
        }
        try await select([file] + Array(first.urls.dropLast()) + Array(second.urls.dropFirst()))
        XCTAssertTrue(input.hasMissingParts)
        let missingLast = try XCTUnwrap(input.missingPartMessage)
        let firstCode = String(first.id.uuidString.prefix(8))
        let secondCode = String(second.id.uuidString.prefix(8))
        XCTAssertTrue(missingLast.contains("Library · \(firstCode)"))
        XCTAssertTrue(missingLast.contains("Part \(first.urls.count) of \(first.urls.count) is missing."))
        XCTAssertTrue(missingLast.contains(String(format: "%03d", first.urls.count)))
        try await select([try XCTUnwrap(first.urls.last)])
        XCTAssertTrue(input.hasMissingParts)
        let missingFirst = try XCTUnwrap(input.missingPartMessage)
        XCTAssertTrue(missingFirst.contains("Library · \(secondCode)"))
        XCTAssertTrue(missingFirst.contains("001 and \(secondCode)"))
        try await select([second.urls[0]])
        XCTAssertNil(input.error)
        XCTAssertEqual(input.selections.map(\.source.urls), [[file], first.urls, second.urls])
        input.clearSelection()
        XCTAssertTrue(([file] + first.urls + second.urls).allSatisfy { !fm.fileExists(atPath: $0.path) })
    }
}
#endif
