#if os(iOS)
import CalcCore
import Foundation
import UniformTypeIdentifiers

/// Routes are independent of album names. A user's album named “Videos”
/// continues to use the existing album: namespace.
enum LibrarySmartAlbum: String, CaseIterable, Identifiable {
    case anniversary, screenshots, videos, capturedByMe, unprotected
    var id: String { rawValue }
    var route: String { "smart:" + rawValue }

    init?(route: String) {
        guard route.hasPrefix("smart:") else { return nil }
        self.init(rawValue: String(route.dropFirst(6)))
    }
    var title: String {
        switch self {
        case .anniversary: "On This Day"
        case .screenshots: "Screenshots"
        case .videos: "Videos"
        case .capturedByMe: "Captured by Me"
        case .unprotected: "Unprotected"
        }
    }
    var symbol: String {
        switch self {
        case .anniversary: "clock.arrow.circlepath"
        case .screenshots: "camera.viewfinder"
        case .videos: "video"
        case .capturedByMe: "camera"
        case .unprotected: "icloud.slash"
        }
    }
    var detail: String {
        switch self {
        case .anniversary: "Photos and videos captured on this date in earlier years."
        case .screenshots: "Identified by Photos or, for older files, their names."
        case .videos: "Videos with visible previews."
        case .capturedByMe: "Photos and videos taken with the Calc84 camera."
        case .unprotected: "Items without a verified backup, including pending and failed transfers."
        }
    }
}

/// Classify each item once while building the album list. No asset reads,
/// thumbnail decoding or network requests are needed to browse these groups.
struct SmartAlbumIndex {
    let today: Date
    let unprotected: Set<UUID>
    var calendar: Calendar = .current

    func memberships(of item: VaultItem) -> [LibrarySmartAlbum] {
        guard item.visible, item.deletedAt == nil else { return [] }
        // Media groups can disclose what a concealed item contains.
        // Backup health must still include every original that needs a copy.
        var result: [LibrarySmartAlbum] = []
        if unprotected.contains(item.id) { result.append(.unprotected) }
        if item.capturedByMe == true { result.append(.capturedByMe) }
        // Every in-app capture starts with its preview covered. The camera
        // collection, like Hidden, shows that cover until explicitly revealed.
        guard !item.isPreviewHidden else { return result }
        let type = UTType(item.contentType)
        let image = type?.conforms(to: .image) == true
        let video = type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true
        if image || video, let capture = item.captured, capture < today,
           !calendar.isDate(capture, equalTo: today, toGranularity: .year),
           calendar.dateComponents([.month, .day], from: capture) == calendar.dateComponents([.month, .day], from: today) {
            result.append(.anniversary)
        }
        if image {
            if item.looksLikeScreenshot {
                result.append(.screenshots)
            }
        } else if video {
            result.append(.videos)
        }
        return result
    }
}
#endif
