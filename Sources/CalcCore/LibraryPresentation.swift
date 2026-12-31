import Foundation

/// Stable preference identifiers; the previous two-layout setting is left intact.
public enum GalleryStyle: String, CaseIterable, Sendable {
    case clearGlass, photoLibrary, nightroom, albumsFirst, timeline, contactSheet
    public static let initial: GalleryStyle = .clearGlass
    public var title: String {
        switch self {
        case .clearGlass: "Clear Glass"
        case .photoLibrary: "Photo Library"
        case .nightroom: "Nightroom"
        case .albumsFirst: "Albums First"
        case .timeline: "Timeline"
        case .contactSheet: "Contact Sheet"
        }
    }
    public var subtitle: String {
        switch self {
        case .clearGlass: "Portrait photos with floating glass controls"
        case .photoLibrary: "A familiar, simple square grid"
        case .nightroom: "Larger photos on a quiet dark background"
        case .albumsFirst: "Your collections at the front"
        case .timeline: "A visual story, month by month"
        case .contactSheet: "More photos at a glance"
        }
    }
    public var columns: Int {
        switch self { case .nightroom, .albumsFirst: 2; case .contactSheet: 4; default: 3 }
    }
    public var gap: Double {
        switch self { case .nightroom: 7; case .contactSheet: 1; case .timeline: 4; default: 2 }
    }
    public var inset: Double { self == .nightroom ? 12 : self == .timeline ? 15 : 0 }
    public var aspectRatio: Double { self == .clearGlass || self == .nightroom ? 0.85 : 1 }
}

public enum LibraryLayout: String, CaseIterable, Sendable {
    case timeline, photos
    public var title: String { self == .timeline ? "Vault Timeline" : "Photos Layout" }
}
public enum LibraryDateSource: String, CaseIterable, Sendable {
    case captured, imported
    public var title: String { self == .captured ? "Date Captured" : "Date Imported" }
}
public struct LibrarySection: Identifiable, Equatable, Sendable {
    public let id: String
    public let date: Date
    public let items: [VaultItem]
    public var isCustomOrder: Bool { id == "custom" }
}

/// The same clamped mapping drives the visible scroll handle and drag-to-date control.
public enum LibraryScrollPosition {
    public static func fraction(offset: Double, content: Double, viewport: Double) -> Double {
        guard offset.isFinite, content.isFinite, viewport.isFinite, content > viewport else { return 0 }
        return min(1, max(0, offset / (content - viewport)))
    }
    public static func offset(fraction: Double, content: Double, viewport: Double) -> Double {
        guard fraction.isFinite, content.isFinite, viewport.isFinite else { return 0 }
        return min(1, max(0, fraction)) * max(0, content - viewport)
    }
}
public enum LibraryPresentation {
    public static func sections(_ items: [VaultItem], source: LibraryDateSource, newestFirst: Bool,
                                component: Calendar.Component = .month, calendar: Calendar = .current,
                                manualOrder: [UUID]? = nil) -> [LibrarySection] {
        func date(_ item: VaultItem) -> Date { source == .captured ? item.chronologicalDate : item.added }
        // A manual sequence can span many months. Keep it intact without
        // attaching the date of any one snap to the whole selection.
        if let manualOrder {
            guard !items.isEmpty else { return [] }
            var remaining = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var ordered = manualOrder.compactMap { remaining.removeValue(forKey: $0) }
            // A newly hidden or deleted snap has no rank yet. It must still be reachable.
            ordered += remaining.values.sorted {
                let a = date($0), b = date($1)
                if a == b { return $0.id < $1.id }
                return newestFirst ? a > b : a < b
            }
            return [LibrarySection(id: "custom", date: .distantPast, items: ordered)]
        }
        // Move indices instead of the full media metadata on every comparison.
        let sorted = items.indices.sorted {
            let a = date(items[$0]), b = date(items[$1])
            if a == b { return items[$0].id < items[$1].id }
            return newestFirst ? a > b : a < b
        }
        var groups: [(Date, [VaultItem])] = []
        // Some lunar calendars can report overlapping month intervals.
        // Preserve Foundation's per-date grouping for those calendars.
        let reuseInterval = calendar.identifier == .gregorian && (component == .month || component == .day)
        var interval: DateInterval?
        for i in sorted {
            let item = items[i], timestamp = date(item)
            // Adjacent dates typically fall in the same month. Its end is
            // exclusive, so midnight on the first belongs to the next month.
            let start: Date
            if reuseInterval, let interval, timestamp >= interval.start, timestamp < interval.end {
                start = interval.start
            } else {
                interval = calendar.dateInterval(of: component, for: timestamp)
                start = interval?.start ?? calendar.startOfDay(for: timestamp)
            }
            if groups.last?.0 == start { groups[groups.count - 1].1.append(item) }
            else { groups.append((start, [item])) }
        }
        return groups.map { LibrarySection(id: String($0.0.timeIntervalSince1970), date: $0.0, items: $0.1) }
    }
}
