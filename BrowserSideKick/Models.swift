import Foundation

/// Everything the user saves: spaces, their pinned trees, favorites and search shortcuts.
/// Live Chrome state (windows, tabs) is never stored here; see `ChromeBridge`.
nonisolated struct Library: Codable, Equatable {
    var version = 1
    var spaces: [Space] = []
    /// Arc-style favorites (the icon row at the top), per Chrome profile directory.
    var favorites: [String: [SidebarItem]] = [:]
    var searchEngines: [SearchEngine] = SearchEngine.defaults
    /// The space a profile last showed, used for windows the app has not seen before.
    var lastSpaceByProfile: [String: UUID] = [:]
    /// Spaces the user archived, with every URL they held, kept searchable.
    var archivedSpaces: [ArchivedSpace] = []
    /// Links pinned to the menu bar menu, outside any space (e.g. artifacts, dashboards).
    var menuBarLinks: [SidebarItem] = []
    /// Chrome profile menu bar links open in, unless a link names its own. nil: the profile in front.
    var menuBarProfile: String?

    init() {}

    // Decode leniently so older library files keep loading as fields are added.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        spaces = try c.decodeIfPresent([Space].self, forKey: .spaces) ?? []
        favorites = try c.decodeIfPresent([String: [SidebarItem]].self, forKey: .favorites) ?? [:]
        searchEngines = try c.decodeIfPresent([SearchEngine].self, forKey: .searchEngines) ?? SearchEngine.defaults
        lastSpaceByProfile = try c.decodeIfPresent([String: UUID].self, forKey: .lastSpaceByProfile) ?? [:]
        archivedSpaces = try c.decodeIfPresent([ArchivedSpace].self, forKey: .archivedSpaces) ?? []
        menuBarLinks = try c.decodeIfPresent([SidebarItem].self, forKey: .menuBarLinks) ?? []
        menuBarProfile = try c.decodeIfPresent(String.self, forKey: .menuBarProfile)
    }
}

/// A space the user archived: its saved tree plus the tabs that were open in it.
nonisolated struct ArchivedSpace: Codable, Identifiable, Hashable {
    var id = UUID()
    var space: Space
    var archivedAt: Date
    /// Tabs that were open (not saved) when it was archived.
    var openTabs: [SidebarItem]

    /// Every URL in the archive, saved and open, for search.
    var allLinks: [SidebarItem] { space.items.allTabs + openTabs }
}

nonisolated struct Space: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var emoji: String
    /// Chrome profile directory name, e.g. "Default" or "Profile 1".
    var profileDir: String
    var colorHex: String?
    /// Dark Mode color when the user picked one; otherwise the palette's dark partner is used.
    var colorHexDark: String?
    var customDark: Bool?
    /// How strongly the color washes the sidebar (1 = default).
    var colorStrength: Double?
    /// 1 (default) is the full fade over the see-through material; 0 is a flat, solid color.
    var gradientAmount: Double?
    /// Grain over the color, 0 (default) to 1.
    var textureAmount: Double?
    /// "light" or "dark" text; nil picks whichever reads better on the color.
    var textTone: String?
    /// `SpaceFont` raw value; nil is the system font.
    var fontStyle: String?
    /// Saved (pinned) tabs and folders, in sidebar order.
    var items: [SidebarItem] = []
    /// URLs last open in this space's windows, used to re-attach windows after Chrome restarts.
    var lastURLs: [String] = []
    /// Saved tabs folded away under the space name (Arc's furl). Optional so older files decode.
    var pinnedCollapsed: Bool?
    var isCollapsed: Bool { pinnedCollapsed ?? false }
}

/// A saved tab (url != nil) or a folder (url == nil).
nonisolated struct SidebarItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String?
    var children: [SidebarItem]?
    var isExpanded = true
    /// The title the page itself reported when it was saved, kept for AI tidying.
    var originalTitle: String?
    /// True once the user typed a name, so automatic renaming leaves it alone.
    var titleIsCustom = false
    var faviconURL: String?
    /// Menu bar links only: the Chrome profile this link opens in, overriding the default.
    var profileDir: String?

    var isFolder: Bool { url == nil }

    static func tab(title: String, url: String, favicon: String? = nil) -> SidebarItem {
        SidebarItem(title: title, url: url, children: nil, originalTitle: title, faviconURL: favicon)
    }

    static func folder(_ title: String, children: [SidebarItem] = []) -> SidebarItem {
        SidebarItem(title: title, url: nil, children: children)
    }
}

/// A keyword search shortcut for the command bar, like Chrome's site search ("drive", Tab, query).
nonisolated struct SearchEngine: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var keyword: String
    /// URL with `%s` where the query goes.
    var urlTemplate: String

    func url(for query: String) -> URL? {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))) ?? query
        return URL(string: urlTemplate.replacingOccurrences(of: "%s", with: encoded))
    }

    static let defaults: [SearchEngine] = [
        SearchEngine(name: "Google", keyword: "g", urlTemplate: "https://www.google.com/search?q=%s"),
        SearchEngine(name: "Google Drive", keyword: "drive", urlTemplate: "https://drive.google.com/drive/search?q=%s"),
        SearchEngine(name: "Confluence", keyword: "conf", urlTemplate: "https://YOUR-SITE.atlassian.net/wiki/search?text=%s"),
        SearchEngine(name: "YouTube", keyword: "yt", urlTemplate: "https://www.youtube.com/results?search_query=%s"),
        SearchEngine(name: "GitHub", keyword: "gh", urlTemplate: "https://github.com/search?q=%s"),
    ]
}

// MARK: - Tree helpers

nonisolated extension Array where Element == SidebarItem {
    /// Every saved tab in this tree, depth first.
    var allTabs: [SidebarItem] {
        flatMap { $0.isFolder ? ($0.children ?? []).allTabs : [$0] }
    }

    func find(_ id: UUID) -> SidebarItem? {
        for item in self {
            if item.id == id { return item }
            if let hit = item.children?.find(id) { return hit }
        }
        return nil
    }

    /// Removes and returns the item with this id, wherever it is.
    @discardableResult
    mutating func remove(_ id: UUID) -> SidebarItem? {
        if let i = firstIndex(where: { $0.id == id }) { return remove(at: i) }
        for i in indices {
            if var kids = self[i].children, let hit = kids.remove(id) {
                self[i].children = kids
                return hit
            }
        }
        return nil
    }

    mutating func update(_ id: UUID, _ change: (inout SidebarItem) -> Void) {
        for i in indices {
            if self[i].id == id { change(&self[i]); return }
            if var kids = self[i].children {
                kids.update(id, change)
                self[i].children = kids
            }
        }
    }

    /// Inserts `item` before the item `beforeID`, or into folder `folderID` (at the end), or at the end.
    mutating func insert(_ item: SidebarItem, before beforeID: UUID?, intoFolder folderID: UUID?) {
        if let folderID {
            update(folderID) { $0.children = ($0.children ?? []) + [item]; $0.isExpanded = true }
            return
        }
        guard let beforeID else { append(item); return }
        if let i = firstIndex(where: { $0.id == beforeID }) { insert(item, at: i); return }
        for i in indices {
            if var kids = self[i].children, kids.find(beforeID) != nil {
                kids.insert(item, before: beforeID, intoFolder: nil)
                self[i].children = kids
                return
            }
        }
        append(item)
    }
}

nonisolated extension URL {
    /// "docs.google.com" style host without "www.".
    var shortHost: String {
        let h = host() ?? absoluteString
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}

/// A loose URL key: ignores scheme, "www.", trailing slash, fragment and case.
nonisolated func urlKey(_ s: String) -> String {
    var s = Substring(s)
    if let r = s.firstIndex(of: "#") { s = s[..<r] }
    for p in ["https://", "http://"] where s.hasPrefix(p) { s = s.dropFirst(p.count) }
    if s.hasPrefix("www.") { s = s.dropFirst(4) }
    while s.hasSuffix("/") { s = s.dropLast() }
    return s.lowercased()
}

nonisolated func urlsMatch(_ a: String, _ b: String) -> Bool { urlKey(a) == urlKey(b) }
