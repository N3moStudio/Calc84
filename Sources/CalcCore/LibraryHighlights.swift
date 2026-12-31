import Foundation

extension VaultItem {
    public var looksLikeScreenshot: Bool {
        if let isScreenshot { return isScreenshot }
        let title = name.lowercased()
        return title.hasPrefix("screenshot") || title.hasPrefix("screen shot")
    }
}

/// A lightweight index into the filtered, ordered library. Nothing is
/// classified by decoding an original or consulting a network service.
public struct LibraryHighlights: Sendable {
    public struct Tile: Identifiable, Sendable {
        public let item: VaultItem
        public let day: Date
        public var id: UUID { item.id }
        fileprivate let rank: Int

        fileprivate func preferred(to other: Tile) -> Bool {
            if rank != other.rank { return rank > other.rank }
            if day != other.day { return day > other.day }
            return id < other.id
        }
    }

    public struct Group: Identifiable, Sendable {
        public let id: Date
        public let cover: Tile
        public let others: [Tile]
    }

    public let years: [Group]
    public let months: [Group]

    /// Keep only one candidate for a given day. A favorite is a useful
    /// signal, but an ordinary photo takes priority over a screenshot.
    /// A screenshots-only month still has a route back to its grid.
    public init(sections: [LibrarySection], source: LibraryDateSource,
                calendar: Calendar = .current, isMedia: (String) -> Bool) {
        var months = [Group](), years = [Group]()
        var media = [String: Bool]()
        for section in sections where !section.isCustomOrder {
            var days: [Tile] = []
            var interval: DateInterval?
            for item in section.items where item.visible && item.deletedAt == nil && !item.isPreviewHidden {
                guard !Task.isCancelled else { self.months = []; self.years = []; return }
                let type = item.contentType
                let supported = media[type] ?? isMedia(type)
                media[type] = supported
                guard supported else { continue }
                let date = source == .captured ? item.chronologicalDate : item.added
                if interval.map({ date < $0.start || date >= $0.end }) ?? true {
                    interval = calendar.dateInterval(of: .day, for: date)
                }
                let rank = (item.looksLikeScreenshot ? 0 : 4) +
                    (item.favorite == true ? 2 : 0) + (item.thumbnailID == nil ? 0 : 1)
                let tile = Tile(item: item, day: interval?.start ?? calendar.startOfDay(for: date), rank: rank)
                if let last = days.last, last.day == tile.day {
                    if tile.preferred(to: last) { days[days.count - 1] = tile }
                } else {
                    days.append(tile)
                }
            }
            guard let cover = days.min(by: { $0.preferred(to: $1) }) else { continue }
            let more = days.filter { $0.id != cover.id && (cover.rank < 4 || $0.rank >= 4) }
            let others = more.count <= 3 ? more : [more[0], more[more.count / 2], more[more.count - 1]]
            months.append(Group(id: section.date, cover: cover, others: others))
            let year = calendar.dateInterval(of: .year, for: section.date)?.start ?? section.date
            let annual = Group(id: year, cover: cover, others: [])
            if let current = years.last, current.id == year {
                if cover.preferred(to: current.cover) { years[years.count - 1] = annual }
            } else {
                years.append(annual)
            }
        }
        self.months = months
        self.years = years
    }
}
