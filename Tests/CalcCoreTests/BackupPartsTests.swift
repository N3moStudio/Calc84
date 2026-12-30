import XCTest
@testable import CalcCore

final class BackupPartsTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var output: URL { root.appendingPathComponent("parts") }

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: root)
    }

    private func archive(size: Int = 4096) throws -> URL {
        let source = VaultRepository(root: root.appendingPathComponent("library"))
        try source.create(password: VaultCode.generateRecovery())
        _ = try source.add(data: Data(repeating: 13, count: size), name: "sample.jpg", contentType: "public.jpeg")
        let url = root.appendingPathComponent("original.calc84backup")
        try source.exportBackup(to: url)
        return url
    }

    func testDecimalBoundariesAndArchiveLimit() throws {
        for size: Int64 in [1, 2_000_000_000, 4_000_000_000] {
            XCTAssertEqual(try BackupPartSet.partCount(for: size), 1)
        }
        XCTAssertEqual(try BackupPartSet.partCount(for: 4_000_000_001), 3)
        XCTAssertEqual(try BackupPartSet.partCount(for: 6_000_000_000), 3)
        XCTAssertEqual(try BackupPartSet.partCount(for: 6_000_000_001), 4)
        XCTAssertEqual(try BackupPartSet.partCount(for: Int64(VaultLimits.backupBytes)), 550)
        for size: Int64 in [-1, 0, Int64(VaultLimits.backupBytes) + 1, .max] {
            XCTAssertThrowsError(try BackupPartSet.partCount(for: size))
        }
        let file = try archive()
        XCTAssertThrowsError(try BackupPartSet.split(file, into: output))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testInterleavedRenamedPartsAndStandaloneKeepLogicalOrderAndExactBytes() throws {
        let file = try archive(size: 2 * VaultLimits.chunkBytes + 127)
        let bytes = try Data(contentsOf: file)
        let width = Int64(VaultLimits.chunkBytes + 7)
        let first = try BackupPartSet.split(file, into: output, partBytes: width)
        let second = try BackupPartSet.split(file, into: output, partBytes: width)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.urls.count, 3)
        let renamed = try first.urls.enumerated().map { i, url -> URL in
            let newURL = output.appendingPathComponent("renamed-\(10 - i)")
            try FileManager.default.moveItem(at: url, to: newURL)
            return newURL
        }
        XCTAssertTrue(try BackupPartSet.hasSignature(renamed[1]))
        XCTAssertFalse(try BackupPartSet.hasSignature(file))
        XCTAssertNil(try BackupPartSet.partInfo(file))
        let info = try XCTUnwrap(BackupPartSet.partInfo(renamed[1]))
        XCTAssertEqual(info.number, 2)
        XCTAssertEqual(info.count, 3)
        XCTAssertEqual(info.id, try BackupPartSet.partInfo(renamed[0])?.id)
        XCTAssertNotEqual(info.id, second.id)
        let sources = try BackupPartSet.group([renamed[2], file, second.urls[1], renamed[0],
                                               second.urls[2], second.urls[0], renamed[1]])
        XCTAssertEqual(sources.map(\.urls), [renamed, [file], second.urls])
        for source in sources {
            if case .parts(let set) = source { try set.verify() }
            XCTAssertEqual(try source.size(), Int64(bytes.count))
            let reader = try source.reader()
            XCTAssertEqual(try reader.exact(bytes.count), bytes)
            XCTAssertEqual(try reader.exact(0), Data())
            XCTAssertThrowsError(try reader.exact(1))
            for offset in [Int(width) - 4, Int(width), bytes.count - 16, 0, 2 * Int(width) - 1] {
                try reader.seek(toOffset: UInt64(offset))
                XCTAssertEqual(try reader.exact(16), bytes.subdata(in: offset..<(offset + 16)))
            }
            XCTAssertThrowsError(try reader.seek(toOffset: .max))
            XCTAssertThrowsError(try reader.exact(-1))
            XCTAssertThrowsError(try reader.exact(.max))
            try reader.close()
            XCTAssertThrowsError(try reader.exact(1))
        }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path).count, 6)
    }

    func testRepairErrorsIdentifyMissingDuplicateAndDamagedPart() throws {
        let set = try BackupPartSet.split(archive(), into: output, partBytes: 1024)
        let count = set.urls.count
        let partial = set.urls.enumerated().compactMap { i, url in i == 1 || i == count - 1 ? nil : url }
        XCTAssertThrowsError(try BackupPartSet.group(partial)) {
            XCTAssertEqual($0 as? BackupPartError, .missing(id: set.id, parts: [2, count], expected: count))
        }
        let part = set.urls[1]
        XCTAssertThrowsError(try BackupPartSet.group(set.urls + [part])) {
            XCTAssertEqual($0 as? BackupPartError, .duplicate(id: set.id, part: 2, expected: count))
        }
        let original = try Data(contentsOf: part)
        var changed = original
        changed[changed.count - 1] ^= 1
        try changed.write(to: part)
        // Grouping checks structure only. Explicit verification reads every payload.
        let grouped = try BackupPartSet.group(set.urls)
        guard case .parts(let damaged) = grouped.first else { return XCTFail("Expected a complete set") }
        let expected = BackupPartError.damaged(id: set.id, part: 2, expected: count)
        XCTAssertThrowsError(try damaged.verify()) { XCTAssertEqual($0 as? BackupPartError, expected) }
        try Data(original.dropLast()).write(to: part)
        XCTAssertThrowsError(try BackupPartSet.group(set.urls)) { XCTAssertEqual($0 as? BackupPartError, expected) }
        changed = original
        changed[BackupPartSet.headerBytes - 1] ^= 1
        try changed.write(to: part)
        XCTAssertThrowsError(try BackupPartSet.group(set.urls)) { XCTAssertEqual($0 as? BackupPartError, expected) }
        changed.replaceSubrange(32..<40, with: Data(repeating: 255, count: 8))
        try changed.write(to: part)
        XCTAssertThrowsError(try BackupPartSet.group(set.urls)) {
            XCTAssertEqual($0 as? BackupPartError, .invalidHeader)
        }
    }

    func testReopeningPartChecksTheOriginalSetAndOrdinal() throws {
        let file = try archive()
        let set = try BackupPartSet.split(file, into: output, partBytes: 1024)
        let other = try BackupPartSet.split(file, into: output, partBytes: 1024)
        let reader = try BackupArchiveSource.parts(set).reader()
        defer { try? reader.close() }
        _ = try reader.exact(1025)
        try reader.seek(toOffset: 0)
        try Data(contentsOf: other.urls[1]).write(to: set.urls[1], options: .atomic)
        try reader.seek(toOffset: 1024)
        XCTAssertThrowsError(try reader.exact(1)) {
            XCTAssertEqual($0 as? BackupPartError, .damaged(id: set.id, part: 2, expected: set.urls.count))
        }
        XCTAssertThrowsError(try set.verify())
        try other.verify()
    }

    func testLimitCountsLogicalBackupsAndRejectsLinks() throws {
        let file = try archive()
        let set = try BackupPartSet.split(file, into: output, partBytes: 1024)
        var urls = set.urls
        for i in 0..<31 {
            let copy = root.appendingPathComponent("standalone-\(i)")
            try FileManager.default.copyItem(at: file, to: copy)
            urls.append(copy)
        }
        XCTAssertEqual(try BackupPartSet.group(urls).count, 32)
        XCTAssertThrowsError(try BackupPartSet.group(urls + [file])) {
            XCTAssertEqual($0 as? BackupPartError, .tooManyBackups)
        }
        let link = root.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: set.urls[0])
        XCTAssertThrowsError(try BackupPartSet.group([link] + set.urls.dropFirst()))
    }

    func testCheckingStartsOnlyAfterEveryPartCanBeReopened() throws {
        let file = try archive(size: VaultLimits.chunkBytes + 17), folder = output
        let digest = try BackupCopy.digest(file)
        let id = UUID()
        let checking = expectation(description: "All headers and payloads are readable as checking begins")
        checking.assertForOverFulfill = true
        let parts = try BackupPartSet.split(file, into: folder, partBytes: 200_000, id: id,
                                            expectedDigest: digest) { done, total in
            guard done == total / 2 else { return }
            defer { checking.fulfill() }
            do {
                let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                let groups = try BackupPartSet.group(files.reversed())
                guard groups.count == 1, case .parts(let reopened) = groups.first else {
                    return XCTFail("Missing the complete set at the start of checking")
                }
                XCTAssertEqual(reopened.id, id)
                XCTAssertEqual(try reopened.verifiedDigest(), digest)
            } catch { XCTFail("Checking began with an incomplete set: \(error)") }
        }
        wait(for: [checking], timeout: 1)
        XCTAssertEqual(try parts.verifiedDigest(), digest)
    }

    func testCancellationAndCollisionLeaveOriginalAndExistingFilesUntouched() async throws {
        let file = try archive()
        let bytes = try Data(contentsOf: file)
        let task = Task {
            try BackupPartSet.split(file, into: output, partBytes: 1024) { done, total in
                if done == total / 2 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled split completed")
        } catch is CancellationError {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        let first = try BackupPartSet.split(file, into: output, partBytes: 1024)
        let existing = try first.urls.dropFirst().map { try Data(contentsOf: $0) }
        try FileManager.default.removeItem(at: first.urls[0])
        XCTAssertThrowsError(try BackupPartSet.split(file, into: output, partBytes: 1024, id: first.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.urls[0].path))
        XCTAssertEqual(try first.urls.dropFirst().map { try Data(contentsOf: $0) }, existing)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testReceiptMatchesSingleFileAndInvalidatedPreparedArchiveCannotReportSuccess() throws {
        let file = try archive()
        let expected = try BackupCopy.digest(file)
        let set = try BackupPartSet.split(file, into: output, partBytes: 1024, expectedDigest: expected)
        XCTAssertEqual(try set.verifiedDigest(), expected)

        // A same-length change before splitting would produce self-consistent
        // part digests for the wrong file. Preserve the earlier successful set.
        var data = try Data(contentsOf: file)
        data[100] ^= 1
        try data.write(to: file)
        XCTAssertThrowsError(try BackupPartSet.split(file, into: output, partBytes: 1024, expectedDigest: expected))
        XCTAssertEqual(try set.verifiedDigest(), expected)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path).count, set.urls.count)
    }

    func testFailedSplitPreservesReplacementFileDirectoryAndLink() throws {
        let file = try archive(), folder = output
        let original = try Data(contentsOf: file)
        let moved = root.appendingPathComponent("moved")
        let replacement = Data("unrelated file".utf8)
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: false)

        XCTAssertThrowsError(try BackupPartSet.split(file, into: folder, partBytes: 1024) { done, total in
            guard done == total / 2 else { return }
            do {
                let fm = FileManager.default
                let parts = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                guard parts.count > 3 else { return XCTFail("Expected three closed parts") }
                for part in parts.prefix(3) {
                    try fm.moveItem(at: part, to: moved.appendingPathComponent(part.lastPathComponent))
                }
                try replacement.write(to: parts[0])
                try fm.createDirectory(at: parts[1], withIntermediateDirectories: false)
                try replacement.write(to: parts[1].appendingPathComponent("keep"))
                // The link resolves to the original inode. Following it would
                // incorrectly identify the new directory entry as our file.
                try fm.createSymbolicLink(at: parts[2], withDestinationURL: moved.appendingPathComponent(parts[2].lastPathComponent))
            } catch { XCTFail("Could not replace closed parts: \(error)") }
        })

        let fm = FileManager.default
        let names = try fm.contentsOfDirectory(atPath: moved.path).sorted()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), names)
        guard names.count == 3 else { return XCTFail("Missing test replacements") }
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(names[0])), replacement)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(names[1]).appendingPathComponent("keep")), replacement)
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: folder.appendingPathComponent(names[2]).path),
                       moved.appendingPathComponent(names[2]).path)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testReadbackRejectsDamageBeforeReportingSuccess() throws {
        let file = try archive(), folder = output
        let original = try Data(contentsOf: file)
        let id = UUID()
        XCTAssertThrowsError(try BackupPartSet.split(file, into: folder, partBytes: 1024, id: id) { done, total in
            guard done == total / 2 else { return }
            // The first part is closed before the final part finishes writing.
            let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            if let first = files?.min(by: { $0.lastPathComponent < $1.lastPathComponent }),
               var data = try? Data(contentsOf: first), !data.isEmpty {
                data[data.count - 1] ^= 1
                try? data.write(to: first)
            }
        }) {
            let expected = (original.count + 1023) / 1024
            XCTAssertEqual($0 as? BackupPartError, .damaged(id: id, part: 1, expected: expected))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }
}
