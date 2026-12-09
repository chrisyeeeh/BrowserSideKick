import Foundation

/// Reads Arc's sidebar (`~/Library/Application Support/Arc/StorableSidebar.json`) into spaces and favorites.
///
/// Arc's format: `sidebar.containers[]` holds one container with `spaces` and `items`. Both are
/// flat arrays alternating an id string and an object. A space's `containerIDs` alternate
/// "pinned"/"unpinned" with item ids; items link up through `childrenIds`. Item `data` is
/// `tab` (savedURL/savedTitle; `title` is the user's rename), `list` (a folder) or `itemContainer`.
/// `topAppsContainerIDs` alternates a profile descriptor with the id of that profile's favorites.
nonisolated enum ArcImporter {
    static let sidebarURL = URL.homeDirectory.appending(path: "Library/Application Support/Arc/StorableSidebar.json")

    struct ImportedSpace: Identifiable, Hashable {
        var id: UUID { space.id }
        var space: Space
        /// Arc profile directory it came from ("Default" for Arc's default profile).
        var arcProfile: String
        var unpinned: [SidebarItem]
        var include = true
    }

    struct Result {
        var spaces: [ImportedSpace]
        /// Arc profile directory -> favorites.
        var favorites: [String: [SidebarItem]]
    }

    static var isAvailable: Bool { FileManager.default.fileExists(atPath: sidebarURL.path(percentEncoded: false)) }

    static func load(from url: URL = sidebarURL) throws -> Result {
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let containers = (root["sidebar"] as? [String: Any])?["containers"] as? [[String: Any]],
              let main = containers.filter({ $0["spaces"] != nil }).max(by: { ($0["items"] as? [Any])?.count ?? 0 < ($1["items"] as? [Any])?.count ?? 0 })
        else { throw BridgeError(message: "This doesn't look like an Arc sidebar file.") }

        let items = Dictionary(((main["items"] as? [Any]) ?? []).compactMap { $0 as? [String: Any] }.compactMap { i in
            (i["id"] as? String).map { ($0, i) }
        }, uniquingKeysWith: { a, _ in a })

        func convert(_ id: String) -> [SidebarItem] {
            guard let item = items[id], let data = item["data"] as? [String: Any] else { return [] }
            let children = (item["childrenIds"] as? [String]) ?? []
            if let tab = data["tab"] as? [String: Any] {
                guard let url = tab["savedURL"] as? String, !url.isEmpty else { return [] }
                let saved = (tab["savedTitle"] as? String) ?? url
                let custom = (item["title"] as? String)?.nonEmptyTrimmed
                var s = SidebarItem.tab(title: custom ?? saved, url: url)
                s.originalTitle = saved
                s.titleIsCustom = custom != nil
                return [s]
            }
            if data["list"] != nil {
                let title = (item["title"] as? String)?.nonEmptyTrimmed ?? "Folder"
                var folder = SidebarItem.folder(title, children: children.flatMap(convert))
                folder.isExpanded = false
                return [folder]
            }
            // Split views and other containers: keep their tabs.
            return children.flatMap(convert)
        }

        func profileDir(_ descriptor: Any?) -> String {
            guard let d = descriptor as? [String: Any] else { return "Default" }
            if let custom = d["custom"] as? [String: Any], let inner = custom["_0"] as? [String: Any],
               let dir = inner["directoryBasename"] as? String { return dir }
            return "Default"
        }

        var spaces: [ImportedSpace] = []
        for case let s as [String: Any] in (main["spaces"] as? [Any]) ?? [] {
            let ids = (s["containerIDs"] as? [Any]) ?? []
            var pinnedID: String?, unpinnedID: String?
            for (i, v) in ids.enumerated() where i + 1 < ids.count {
                if v as? String == "pinned" { pinnedID = ids[i + 1] as? String }
                if v as? String == "unpinned" { unpinnedID = ids[i + 1] as? String }
            }
            let custom = s["customInfo"] as? [String: Any]
            let arcProfile = profileDir(s["profile"])
            var space = Space(name: (s["title"] as? String)?.nonEmptyTrimmed ?? "Space",
                              emoji: emoji(custom?["iconType"] as? [String: Any]),
                              profileDir: arcProfile)
            space.colorHex = color(custom)
            space.items = pinnedID.map { (items[$0]?["childrenIds"] as? [String] ?? []).flatMap(convert) } ?? []
            let unpinned = unpinnedID.map { (items[$0]?["childrenIds"] as? [String] ?? []).flatMap(convert) } ?? []
            spaces.append(ImportedSpace(space: space, arcProfile: arcProfile, unpinned: unpinned))
        }

        var favorites: [String: [SidebarItem]] = [:]
        let top = (main["topAppsContainerIDs"] as? [Any]) ?? []
        var i = 0
        while i + 1 < top.count {
            if let cid = top[i + 1] as? String {
                let favs = ((items[cid]?["childrenIds"] as? [String]) ?? []).flatMap(convert).allTabs
                if !favs.isEmpty { favorites[profileDir(top[i]), default: []] += favs }
            }
            i += 2
        }
        return Result(spaces: spaces, favorites: favorites)
    }

    private static func emoji(_ icon: [String: Any]?) -> String {
        if let e = icon?["emoji_v2"] as? String, !e.isEmpty { return e }
        if let code = icon?["emoji"] as? Int, code != 11036, let scalar = Unicode.Scalar(code) { return String(Character(scalar)) }
        switch icon?["icon"] as? String {
        case "planet": return "🪐"
        case "flash": return "⚡️"
        case "medical": return "⚕️"
        case "star": return "⭐️"
        case "heart": return "❤️"
        case "book": return "📚"
        case "code": return "💻"
        default: return "✨"
        }
    }

    private static func color(_ custom: [String: Any]?) -> String? {
        guard let theme = custom?["windowTheme"] as? [String: Any],
              let palette = theme["primaryColorPalette"] as? [String: Any],
              let mid = palette["midTone"] as? [String: Any],
              let r = mid["red"] as? Double, let g = mid["green"] as? Double, let b = mid["blue"] as? Double
        else { return nil }
        func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

nonisolated extension String {
    var nonEmptyTrimmed: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

/// Backups and exports of the library.
nonisolated enum LibraryExporter {
    static func json(_ library: Library) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(library)
    }

    static func library(fromJSON data: Data) throws -> Library {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Library.self, from: data)
    }

    /// Netscape bookmarks HTML: Chrome's Bookmarks → Import accepts it. One folder per space.
    static func bookmarksHTML(_ library: Library, profileNames: [String: String]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func list(_ items: [SidebarItem], _ indent: String) -> String {
            items.map { item in
                if let url = item.url {
                    return "\(indent)<DT><A HREF=\"\(esc(url))\">\(esc(item.title))</A>\n"
                }
                return "\(indent)<DT><H3>\(esc(item.title))</H3>\n\(indent)<DL><p>\n\(list(item.children ?? [], indent + "    "))\(indent)</DL><p>\n"
            }.joined()
        }
        var out = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <TITLE>Bookmarks</TITLE>
        <H1>Bookmarks</H1>
        <DL><p>
            <DT><H3>BrowserSideKick</H3>
            <DL><p>

        """
        for (profile, favs) in library.favorites.sorted(by: { $0.key < $1.key }) where !favs.isEmpty {
            out += list([.folder("Favorites (\(profileNames[profile] ?? profile))", children: favs)], "        ")
        }
        for space in library.spaces {
            out += list([.folder("\(space.emoji) \(space.name)", children: space.items)], "        ")
        }
        if !library.archivedSpaces.isEmpty {
            let archived = library.archivedSpaces.map { a in
                SidebarItem.folder("\(a.space.emoji) \(a.space.name)", children: a.space.items + (a.openTabs.isEmpty ? [] : [.folder("Open when archived", children: a.openTabs)]))
            }
            out += list([.folder("Archived Spaces", children: archived)], "        ")
        }
        out += "    </DL><p>\n</DL><p>\n"
        return out
    }
}
