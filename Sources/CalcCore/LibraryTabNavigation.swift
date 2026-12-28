import Foundation

public enum LibraryTab: String, CaseIterable, Hashable, Sendable {
    case library = "Library", albums = "Collections", search = "Search"
}

/// Tab routes outlive the visible pane. Selecting another tab never turns an album
/// (especially Recently Deleted) into the ordinary library's query.
public struct LibraryTabNavigation: Equatable, Sendable {
    public private(set) var selected: LibraryTab = .library
    // The unfiltered library is the root. Keep this history in the session only.
    private var searchOrigin: LibraryTab = .library
    private var filterPath: [String] = []
    public var libraryFilter: String {
        get { filterPath.last ?? "All" }
        set {
            if newValue == "All" { filterPath.removeAll() }
            else if newValue != filterPath.last { filterPath.append(newValue) }
        }
    }
    public var allAlbums = false
    public var albumPath: [String] = []
    public init() {}
    public mutating func select(_ tab: LibraryTab, selecting: Bool = false) {
        guard !selecting else { return }
        if selected == tab {
            switch tab {
            case .library: _ = filterPath.popLast()
            case .albums:
                albumPath = []
                allAlbums = false
            case .search: break
            }
        }
        if tab == .search && selected != .search { searchOrigin = selected }
        selected = tab
    }
    public mutating func finishSearch() {
        if selected == .search { selected = searchOrigin }
    }
    public mutating func openAlbum(_ filter: String) {
        selected = .albums
        albumPath = [filter]
    }
}
