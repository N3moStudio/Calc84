import XCTest
@testable import CalcCore

final class LibraryHighlightsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }
    private func date(_ day: Int, _ month: Int = 3, _ year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }
    private func item(_ day: Int, _ month: Int = 3, _ year: Int = 2026, favorite: Bool = false) -> VaultItem {
        VaultItem(id: UUID(), name: "IMG.jpg", contentType: "public.jpeg", byteCount: 3,
                  added: date(day, month, year), favorite: favorite)
    }
    private func highlights(_ items: [VaultItem], source: LibraryDateSource = .captured, reversed: Bool = false) -> LibraryHighlights {
        let groups = LibraryPresentation.sections(items, source: source, newestFirst: reversed, calendar: calendar)
        return LibraryHighlights(sections: groups, source: source, calendar: calendar, isMedia: { $0 == "public.jpeg" })
    }

    func testShortHistoryMakesOneYearAndOneMonthWithoutEmptyTiles() {
        let single = item(3)
        let index = highlights([single])
        XCTAssertEqual(index.years.map(\.cover.id), [single.id])
        XCTAssertEqual(index.months.map(\.cover.id), [single.id])
        XCTAssertEqual(index.months.first?.others.count, 0)
        XCTAssertTrue(highlights([]).years.isEmpty)
        XCTAssertEqual(highlights([single, item(1, 3, 2022)]).years.count, 2)
    }

    func testHiddenOnlyDatesAndNonMediaNeverReachTheOverview() {
        var hidden = item(4, 2, 2025, favorite: true)
        hidden.previewHidden = true
        var deleted = item(5)
        deleted.deletedAt = Date()
        var thumbnail = item(6)
        thumbnail.isThumbnail = true
        var companion = item(7)
        companion.isCompanion = true
        var pending = item(8)
        pending.pendingImport = true
        let note = VaultItem(id: UUID(), name: "Entry", contentType: "public.text", byteCount: 4, added: date(8))
        let excluded = [hidden, deleted, thumbnail, companion, pending, note]
        XCTAssertTrue(highlights(excluded).months.isEmpty)
        XCTAssertTrue(highlights(excluded).years.isEmpty)
        let included = item(4)
        let index = highlights(excluded + [included])
        XCTAssertEqual(index.years.map(\.cover.id), [included.id])
        XCTAssertEqual(index.months.map(\.cover.id), [included.id])
        XCTAssertTrue(index.months[0].others.isEmpty)
    }

    func testDistinctDaysStableCoverAndScreenshotFallbackAcrossDaylightSaving() {
        let favorite = item(8, favorite: true)
        var screenshot = item(27, favorite: true)
        screenshot.name = "Screen Shot 27.png"
        let items = [favorite, screenshot, item(8), item(8)] + [1, 2, 3, 6, 7, 9, 12, 21].map { item($0) }
        for newestFirst in [false, true] {
            let index = highlights(items, reversed: newestFirst)
            XCTAssertEqual(index.years.first?.cover.id, favorite.id)
            let month = index.months[0]
            let days = [month.cover] + month.others
            XCTAssertEqual(days.count, 4)
            XCTAssertEqual(Set(days.map(\.day)).count, 4)
            XCTAssertFalse(days.map(\.id).contains(screenshot.id))
        }
        XCTAssertEqual(highlights([screenshot]).months.first?.cover.id, screenshot.id)
        screenshot.isScreenshot = false
        XCTAssertFalse(screenshot.looksLikeScreenshot)
    }

    func testCaptureAndImportProduceTheirOwnMonthsWithoutChangingEitherDate() {
        var old = item(3)
        old.captured = date(21, 12, 2021)
        let recent = item(18)
        XCTAssertEqual(highlights([old, recent]).years.map(\.cover.id), [old.id, recent.id])
        XCTAssertEqual(highlights([old, recent], reversed: true).months.map(\.cover.id), [recent.id, old.id])
        XCTAssertEqual(highlights([old, recent], source: .imported).months.count, 1)
        XCTAssertEqual(highlights([old, recent], source: .imported).months.first?.cover.id, recent.id)
    }
}
