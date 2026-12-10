#if DEBUG
import Foundation

/// Fictional profiles, spaces and tabs for README screenshots (BSK_DEMO=1).
/// Nothing here comes from the machine it runs on.
enum Demo {
    static var isOn: Bool { ProcessInfo.processInfo.environment["BSK_DEMO"] != nil }

    static let profiles = [
        ChromeProfile(directory: "Default", name: "Personal", email: "alex@example.com", colorRGB: 0x5B6EE1),
        ChromeProfile(directory: "Profile 1", name: "Northwind", email: "alex@northwind.example", colorRGB: 0x2F8F83),
    ]

    static func icon(_ url: String) -> String {
        // Google's apps share one generic icon in the favicon service; use their own.
        let google = [
            "mail.google.com": "https://ssl.gstatic.com/ui/v1/icons/mail/rfr/gmail.ico",
            "calendar.google.com": "https://calendar.google.com/googlecalendar/images/favicons_2020q4/calendar_31.ico",
            "drive.google.com": "https://ssl.gstatic.com/images/branding/product/1x/drive_2020q4_32dp.png",
        ]
        let host = URL(string: url)?.host() ?? url
        if let icon = google[host] { return icon }
        if url.contains("docs.google.com/spreadsheets") { return "https://ssl.gstatic.com/docs/spreadsheets/favicon3.ico" }
        if url.contains("docs.google.com/document") { return "https://ssl.gstatic.com/docs/documents/images/kix-favicon-2023q4.ico" }
        return "https://www.google.com/s2/favicons?domain=\(host)&sz=64"
    }

    private static func tab(_ title: String, _ url: String) -> SidebarItem {
        var t = SidebarItem.tab(title: title, url: url, favicon: icon(url))
        t.titleIsCustom = true
        return t
    }

    // Saved tabs that also appear as open tabs below share these URLs.
    static let roadmapURL = "https://linear.app/northwind/project/q3-roadmap"
    static let designURL = "https://www.figma.com/design/northwind-design-system"
    static let gmailURL = "https://mail.google.com/mail/u/0/#inbox"

    static func library() -> Library {
        var lib = Library()
        var work = Space(name: "Northwind", emoji: "💼", profileDir: "Profile 1", colorHex: ThemeSwatch.palette[3].light)
        work.items = [
            tab("Q3 Roadmap", roadmapURL),
            tab("Design System", designURL),
            tab("Team Wiki", "https://www.notion.so/northwind/team-wiki"),
            SidebarItem(title: "Launch", url: nil, children: [
                tab("Launch checklist", "https://docs.google.com/document/d/launch-checklist"),
                tab("Press kit", "https://drive.google.com/drive/folders/press-kit"),
                tab("Metrics", "https://app.datadoghq.com/dashboard/launch"),
            ]),
            tab("Pull requests", "https://github.com/pulls"),
            tab("Roadmap review notes", "https://docs.google.com/document/d/roadmap-review"),
        ]
        var personal = Space(name: "Home", emoji: "🏡", profileDir: "Default", colorHex: ThemeSwatch.palette[9].light)
        personal.items = [
            SidebarItem(title: "Lisbon trip", url: nil, children: [
                tab("Flights", "https://www.google.com/travel/flights"),
                tab("Where to stay", "https://www.airbnb.com/lisbon"),
            ]),
            tab("Budget", "https://docs.google.com/spreadsheets/d/budget"),
            tab("Running plan", "https://www.strava.com/athlete/training"),
        ]
        var side = Space(name: "Side Project", emoji: "🚀", profileDir: "Default", colorHex: ThemeSwatch.palette[6].light)
        side.items = [
            tab("SwiftUI docs", "https://developer.apple.com/documentation/swiftui"),
            tab("Icon ideas", "https://dribbble.com/shots/popular"),
        ]
        var reading = Space(name: "Reading", emoji: "📚", profileDir: "Default", colorHex: ThemeSwatch.palette[4].light)
        reading.items = [tab("Read later", "https://getpocket.com/saves")]

        lib.spaces = [work, personal, side, reading]
        lib.favorites = [
            "Profile 1": [
                tab("Gmail", gmailURL),
                tab("Calendar", "https://calendar.google.com/calendar"),
                tab("Slack", "https://app.slack.com/client"),
                tab("GitHub", "https://github.com"),
                tab("Linear", "https://linear.app/northwind"),
            ],
            "Default": [
                tab("Gmail", "https://mail.google.com/mail/u/1/"),
                tab("YouTube", "https://www.youtube.com"),
                tab("Spotify", "https://open.spotify.com"),
            ],
        ]
        var archived = Space(name: "2025 Planning", emoji: "🗂️", profileDir: "Profile 1")
        archived.items = [tab("2025 Roadmap", "https://linear.app/northwind/project/2025-roadmap")]
        lib.archivedSpaces = [ArchivedSpace(space: archived, archivedAt: Date(timeIntervalSince1970: 1_767_000_000), openTabs: [])]
        lib.lastSpaceByProfile = ["Profile 1": work.id, "Default": personal.id]
        lib.searchEngines = SearchEngine.defaults.map { e in
            var e = e
            e.urlTemplate = e.urlTemplate.replacingOccurrences(of: "YOUR-SITE", with: "northwind")
            return e
        }
        return lib
    }

    private static func live(_ id: Int, _ index: Int, _ title: String, _ url: String, active: Bool = false, group: Int? = nil) -> LiveTab {
        LiveTab(id: id, index: index, url: url, title: title, favIconUrl: icon(url), active: active, pinned: false, audible: false, groupId: group)
    }

    /// Open windows per profile; the Northwind window is focused.
    static let windows: [(profile: String, windows: [LiveWindow])] = [
        ("Default", [LiveWindow(id: 1, focused: false, state: "normal", incognito: false,
                                bounds: LiveBounds(left: 300, top: 60, width: 1100, height: 760),
                                tabs: [live(101, 0, "Budget 2026", "https://docs.google.com/spreadsheets/d/budget", active: true)])]),
        ("Profile 1", [LiveWindow(id: 2, focused: true, state: "normal", incognito: false,
                                  bounds: LiveBounds(left: 300, top: 60, width: 1100, height: 760),
                                  tabs: [
                                      live(201, 0, "Inbox (3) - alex@northwind.example", gmailURL),
                                      live(202, 1, "Q3 Roadmap · Northwind", roadmapURL, active: true),
                                      live(203, 2, "Design System – Figma", designURL),
                                      live(204, 3, "Hacker News", "https://news.ycombinator.com"),
                                      live(205, 4, "matchedGeometryEffect | Apple Developer", "https://developer.apple.com/documentation/swiftui/view/matchedgeometryeffect", group: 7),
                                      live(206, 5, "Q3 planning offsite – Google Docs", "https://docs.google.com/document/d/offsite", group: 7),
                                  ],
                                  groups: [LiveTabGroup(id: 7, title: "Research", color: "purple", collapsed: false)])]),
    ]
}
#endif
