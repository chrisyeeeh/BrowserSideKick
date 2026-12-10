import AppKit
import Foundation
import Observation

/// A Chrome window, identified across profiles.
nonisolated struct WindowKey: Hashable {
    let profile: String
    let windowId: Int
}

/// A Chrome tab, identified across profiles.
nonisolated struct TabKey: Hashable {
    let profile: String
    let tabId: Int
}

/// A Chrome tab group, identified across profiles.
nonisolated struct GroupKey: Hashable {
    let profile: String
    let groupId: Int
}

/// Ties saved spaces and items to live Chrome windows and tabs, and runs every sidebar action.
///
/// Model, Arc-style:
/// - Every normal Chrome window belongs to one space. A space can span several windows.
/// - The sidebar always shows the focused Chrome window: its space's pinned items, and that
///   window's other tabs as "Today" tabs that Clear closes.
/// - A saved item opens at most one tab per window; favorites open one tab per profile.
@Observable
final class AppModel {
    let store: LibraryStore
    let bridge: ChromeBridge
    /// Scheduled backups to a synced folder.
    let backups: BackupManager
    private(set) var chromeProfiles: [ChromeProfile] = Chrome.profiles()

    /// The Chrome window the sidebar is showing (the last focused one).
    private(set) var currentWindow: WindowKey?
    /// Which space each live window shows.
    private(set) var windowSpaces: [WindowKey: UUID] = [:]
    /// Which saved item each live tab belongs to.
    private(set) var tabItems: [TabKey: UUID] = [:]
    /// Tab groups the user folded or unfolded in the sidebar. Groups not listed follow Chrome.
    private(set) var groupFolds: [GroupKey: Bool] = [:]
    /// Space chosen for the next window that appears in a profile (set before we open one).
    @ObservationIgnored private var pendingSpaceForProfile: [String: UUID] = [:]
    /// Most recently focused window per space, so switching spaces returns there.
    @ObservationIgnored private var lastWindowForSpace: [UUID: WindowKey] = [:]
    /// Items whose tab we are opening right now, so a snapshot doesn't bind the tab elsewhere first.
    @ObservationIgnored private var opening: Set<UUID> = []

    var lastError: String?
    /// True while a popover or menu from the sidebar is open, so a peeking sidebar stays out.
    @ObservationIgnored var isInteracting = false
    /// Opens the command bar (set up by the app).
    @ObservationIgnored var onShowCommandBar: ((_ newTab: Bool) -> Void)?
    /// Opens the archived-spaces window (set up by the app).
    @ObservationIgnored var onShowArchive: (() -> Void)?
    func showArchive() { onShowArchive?() }
    @ObservationIgnored var onShowSettings: (() -> Void)?
    func showSettings() { onShowSettings?() }
    /// The Settings pane to open next; Settings takes it and clears it.
    var requestedSettingsPage: SettingsView.Page?
    func showSettings(_ page: SettingsView.Page) {
        requestedSettingsPage = page
        onShowSettings?()
    }
    @ObservationIgnored var onShowSetupGuide: (() -> Void)?
    func showSetupGuide() { onShowSetupGuide?() }
    /// Set when the sidebar should be repositioned (window moved, focus changed, ...).
    @ObservationIgnored var onLayoutChange: (() -> Void)?
    /// Renames newly saved tabs with Apple Intelligence (Arc's Tidy Titles).
    var autoTidyTitles = UserDefaults.standard.object(forKey: "autoTidyTitles") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoTidyTitles, forKey: "autoTidyTitles") }
    }
    @ObservationIgnored private lazy var tidier = TitleTidier { [weak self] id, title in
        guard let self, let item = self.store.item(id), !item.titleIsCustom else { return }
        self.store.updateItem(id) { $0.title = title }
    }

    init() {
        store = LibraryStore()
        bridge = ChromeBridge(token: ExtensionInstaller.token)
        backups = BackupManager(store: store)
        bridge.resolveProfile = { [weak self] dir, email, instance in
            self?.resolveProfile(storedDir: dir, email: email, instanceId: instance) ?? (dir ?? "instance:\(instance)")
        }
        bridge.onSnapshot = { [weak self] key in self?.reconcile(profile: key) }
        if store.library.spaces.isEmpty { seedSpaces() }
    }

    func start() {
        #if DEBUG
        if Demo.isOn {
            for (profile, windows) in Demo.windows { bridge.debugInject(profile: profile, windows: windows) }
            return
        }
        #endif
        ExtensionInstaller.install()
        bridge.start()
        backups.start()
        for link in store.library.menuBarLinks.allTabs {
            FaviconCache.shared.prefetch(favicon: link.faviconURL, pageURL: link.url)
        }
    }

    func reloadChromeProfiles() { chromeProfiles = Chrome.profiles() }

    private func seedSpaces() {
        let profiles = chromeProfiles.isEmpty ? [ChromeProfile(directory: "Default", name: "Personal", email: "")] : chromeProfiles
        let emojis = ["🏠", "💼", "🚀", "🎨", "📚"]
        for (i, p) in profiles.enumerated() {
            store.addSpace(name: p.name, emoji: emojis[i % emojis.count], profileDir: p.directory)
        }
    }

    // MARK: - Profiles

    private func resolveProfile(storedDir: String?, email: String, instanceId: String) -> String {
        reloadChromeProfiles()
        if let storedDir, chromeProfiles.contains(where: { $0.directory == storedDir }) { return storedDir }
        if !email.isEmpty, let p = chromeProfiles.first(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            return p.directory
        }
        // Only one profile exists: it must be that one.
        if chromeProfiles.count == 1 { return chromeProfiles[0].directory }
        return storedDir ?? "instance:\(instanceId)"
    }

    func profileName(_ dir: String) -> String {
        chromeProfiles.first { $0.directory == dir }?.name ?? dir
    }

    /// Connected extensions that couldn't be matched to a Chrome profile.
    var unidentifiedConnections: [String] {
        bridge.connectedProfileKeys.filter { $0.hasPrefix("instance:") }
    }

    // MARK: - Derived state for the sidebar

    var currentLiveWindow: LiveWindow? {
        guard let w = currentWindow else { return nil }
        return bridge.profiles[w.profile]?.windows.first { $0.id == w.windowId }
    }

    var currentSpace: Space? {
        if let w = currentWindow, let id = windowSpaces[w], let s = store.space(id) { return s }
        return store.library.spaces.first
    }

    var currentProfile: String? { currentWindow?.profile ?? currentSpace?.profileDir }

    /// The space a given window shows (the current space when `key` is nil).
    func space(for key: WindowKey?) -> Space? {
        guard let key, key != currentWindow else { return currentSpace }
        return windowSpaces[key].flatMap { store.space($0) }
    }

    /// A window's unsaved tabs.
    func todayTabs(in key: WindowKey?) -> [LiveTab] {
        guard let key = key ?? currentWindow, let live = liveWindow(key) else { return [] }
        return live.tabs.filter { tabItems[TabKey(profile: key.profile, tabId: $0.id)] == nil }
    }

    /// The live tab bound to `itemID` in `window`, if open.
    func liveTab(for itemID: UUID, in window: WindowKey?) -> LiveTab? {
        guard let window, let w = liveWindow(window) else { return nil }
        return w.tabs.first { tabItems[TabKey(profile: window.profile, tabId: $0.id)] == itemID }
    }

    /// The live tab for a favorite, in any window of the profile.
    func liveFavoriteTab(_ itemID: UUID, profile: String) -> (WindowKey, LiveTab)? {
        for w in bridge.profiles[profile]?.windows ?? [] {
            if let t = w.tabs.first(where: { tabItems[TabKey(profile: profile, tabId: $0.id)] == itemID }) {
                return (WindowKey(profile: profile, windowId: w.id), t)
            }
        }
        return nil
    }

    /// Tabs in the current window that aren't saved: Arc's "Today" tabs.
    var todayTabs: [LiveTab] {
        guard let w = currentWindow, let live = currentLiveWindow else { return [] }
        return live.tabs.filter { tabItems[TabKey(profile: w.profile, tabId: $0.id)] == nil }
    }

    func liveWindow(_ key: WindowKey) -> LiveWindow? {
        bridge.profiles[key.profile]?.windows.first { $0.id == key.windowId }
    }

    func windows(for spaceID: UUID) -> [WindowKey] {
        windowSpaces.filter { $0.value == spaceID }.map(\.key)
    }

    // MARK: - Reconciling snapshots

    private func reconcile(profile: String) {
        let live = bridge.profiles[profile]?.windows ?? []
        let liveWindowIDs = Set(live.map(\.id))
        let liveTabIDs = Set(live.flatMap { $0.tabs.map(\.id) })

        // Work on copies and publish once, only if something changed: every write to an
        // observed property re-renders the sidebar, and snapshots arrive on every tab event.
        var spaces = windowSpaces.filter { $0.key.profile != profile || liveWindowIDs.contains($0.key.windowId) }
        var items = tabItems.filter { $0.key.profile != profile || liveTabIDs.contains($0.key.tabId) }
        let liveGroupIDs = Set(live.flatMap { ($0.groups ?? []).map(\.id) })
        let folds = groupFolds.filter { $0.key.profile != profile || liveGroupIDs.contains($0.key.groupId) }
        var current = currentWindow
        if let cw = current, cw.profile == profile, !liveWindowIDs.contains(cw.windowId) { current = nil }

        // Give every new window a space.
        for w in live {
            let key = WindowKey(profile: profile, windowId: w.id)
            if spaces[key] == nil { spaces[key] = chooseSpace(for: w, profile: profile, assigned: spaces, current: current) }
        }

        // Re-bind unbound tabs to saved items by URL (after a Chrome restart, or tabs opened elsewhere).
        let favByURL = urlIndex(store.library.favorites[profile] ?? [])
        var boundFavorites = Set<UUID>()
        for (k, v) in items where k.profile == profile { boundFavorites.insert(v) }
        var indexBySpace: [UUID: [String: UUID]] = [:]
        for w in live {
            let key = WindowKey(profile: profile, windowId: w.id)
            guard let spaceID = spaces[key] else { continue }
            if indexBySpace[spaceID] == nil { indexBySpace[spaceID] = urlIndex(store.space(spaceID)?.items ?? []) }
            let byURL = indexBySpace[spaceID]!
            var boundHere = Set(w.tabs.compactMap { items[TabKey(profile: profile, tabId: $0.id)] })
            for tab in w.tabs {
                let tk = TabKey(profile: profile, tabId: tab.id)
                guard items[tk] == nil else { continue }
                let k = urlKey(tab.url)
                if let fav = favByURL[k], !opening.contains(fav), !boundFavorites.contains(fav) {
                    items[tk] = fav
                    boundFavorites.insert(fav)
                } else if let item = byURL[k], !opening.contains(item), !boundHere.contains(item) {
                    items[tk] = item
                    boundHere.insert(item)
                }
            }
        }

        // Follow focus.
        if let focused = live.first(where: \.focused) {
            let key = WindowKey(profile: profile, windowId: focused.id)
            current = key
            if let s = spaces[key] {
                lastWindowForSpace[s] = key
                if store.library.lastSpaceByProfile[profile] != s { store.library.lastSpaceByProfile[profile] = s }
            }
        } else if current == nil, let first = live.first {
            current = WindowKey(profile: profile, windowId: first.id)
        }

        if spaces != windowSpaces { windowSpaces = spaces }
        if items != tabItems { tabItems = items }
        if folds != groupFolds { groupFolds = folds }
        if current != currentWindow { currentWindow = current }

        rememberURLs(profile: profile, live: live)
        rememberFavicons(profile: profile, live: live)
        onLayoutChange?()
    }

    /// urlKey -> item id for every saved tab in a tree (first wins).
    private func urlIndex(_ tree: [SidebarItem]) -> [String: UUID] {
        var map: [String: UUID] = [:]
        for t in tree.allTabs { if let u = t.url { map[urlKey(u)] = map[urlKey(u)] ?? t.id } }
        return map
    }

    private func chooseSpace(for window: LiveWindow, profile: String, assigned: [WindowKey: UUID], current: WindowKey?) -> UUID {
        if let pending = pendingSpaceForProfile.removeValue(forKey: profile) { return pending }
        let spaces = store.library.spaces.filter { $0.profileDir == profile }
        let taken = Set(assigned.values)
        // After a Chrome restart: the space whose remembered URLs overlap most with this window.
        let urls = Set(window.tabs.map { urlKey($0.url) })
        let best = spaces.filter { !taken.contains($0.id) }
            .map { s in (s, s.lastURLs.reduce(0) { $0 + (urls.contains(urlKey($1)) ? 1 : 0) }) }
            .max { $0.1 < $1.1 }
        if let best, best.1 > 0 { return best.0.id }
        // A window the user just opened (⌘N) inherits the space they were in.
        if let cw = current, cw.profile == profile, let s = assigned[cw] { return s }
        if let last = store.library.lastSpaceByProfile[profile], spaces.contains(where: { $0.id == last }) { return last }
        if let first = spaces.first { return first.id }
        // A profile with no space yet gets one.
        return store.addSpace(name: profileName(profile), emoji: "🌐", profileDir: profile).id
    }

    /// Saved items keep the favicon their tab last showed, so they have an icon while closed.
    private func rememberFavicons(profile: String, live: [LiveWindow]) {
        for w in live {
            for t in w.tabs where t.favIconUrl.hasPrefix("http") {
                guard let id = tabItems[TabKey(profile: profile, tabId: t.id)], let item = store.item(id), item.faviconURL == nil else { continue }
                store.updateItem(id) { $0.faviconURL = t.favIconUrl }
            }
        }
    }

    private func rememberURLs(profile: String, live: [LiveWindow]) {
        var bySpace: [UUID: [String]] = [:]
        for w in live {
            guard let s = windowSpaces[WindowKey(profile: profile, windowId: w.id)] else { continue }
            bySpace[s, default: []].append(contentsOf: w.tabs.map(\.url).filter { $0.hasPrefix("http") })
        }
        for (id, urls) in bySpace {
            let trimmed = Array(urls.prefix(200))
            if store.space(id)?.lastURLs != trimmed { store.updateSpace(id) { $0.lastURLs = trimmed } }
        }
    }

    // MARK: - Actions

    private func run(_ work: @escaping () async throws -> Void) {
        #if DEBUG
        if Demo.isOn { return }   // screenshot data: there's no Chrome to talk to
        #endif
        Task {
            do { try await work(); lastError = nil } catch { lastError = error.localizedDescription }
        }
    }

    /// Opens or focuses a saved item in the current window (or its space's window).
    func open(itemID: UUID) {
        guard let item = store.item(itemID), let url = item.url, let loc = store.location(of: itemID) else { return }
        if loc == .menuBar { openMenuBarLink(itemID); return }
        run { [self] in
            switch loc {
            case .favorites(let profile):
                let window = try await ensureWindow(profile: profile)
                if let (wk, tab) = liveFavoriteTab(itemID, profile: profile) {
                    if wk != window {
                        try await bridge.send("moveTab", to: profile, args: ["tabId": tab.id, "windowId": window.windowId])
                    } else {
                        try await bridge.send("activateTab", to: profile, args: ["tabId": tab.id])
                    }
                } else {
                    try await openTab(url: url, item: itemID, in: window)
                }
            case .space(let spaceID):
                let window = try await ensureWindow(space: spaceID)
                if let tab = liveTab(for: itemID, in: window) {
                    try await bridge.send("activateTab", to: window.profile, args: ["tabId": tab.id])
                } else {
                    try await openTab(url: url, item: itemID, in: window)
                }
            case .menuBar:
                break
            }
        }
    }

    nonisolated private struct OpenedTab: Decodable { let tabId: Int; let windowId: Int }

    private func openTab(url: String, item: UUID?, in window: WindowKey) async throws {
        if let item { opening.insert(item) }
        defer { if let item { opening.remove(item) } }
        let r = try await bridge.send("openTab", to: window.profile, args: ["windowId": window.windowId, "url": url, "active": true], as: OpenedTab.self)
        if let item { tabItems[TabKey(profile: window.profile, tabId: r.tabId)] = item }
    }

    /// Opens a URL as a new Today tab in the current window.
    func openURL(_ url: String) {
        run { [self] in
            let window = try await ensureWindow(space: currentSpace?.id)
            try await openTab(url: url, item: nil, in: window)
        }
    }

    func activate(tab: LiveTab) {
        guard let w = currentWindow else { return }
        run { [self] in try await bridge.send("activateTab", to: w.profile, args: ["tabId": tab.id]) }
    }

    func close(tab: LiveTab) {
        guard let w = currentWindow else { return }
        run { [self] in try await closeTabs([tab.id], in: w) }
    }

    /// Closes a saved item's tab in the current window; the item stays saved.
    func closeLiveTab(for itemID: UUID) {
        if case .favorites(let p) = store.location(of: itemID), let (wk, t) = liveFavoriteTab(itemID, profile: p) {
            run { [self] in try await closeTabs([t.id], in: wk) }
        } else if let w = currentWindow, let t = liveTab(for: itemID, in: w) {
            run { [self] in try await closeTabs([t.id], in: w) }
        }
    }

    /// Navigates a saved item's tab back to its saved URL (Arc's "back to pinned URL").
    func resetToSavedURL(_ itemID: UUID) {
        guard let w = currentWindow, let t = liveTab(for: itemID, in: w), let url = store.item(itemID)?.url else { return }
        run { [self] in try await bridge.send("navigate", to: w.profile, args: ["tabId": t.id, "url": url]) }
    }

    /// Closes every unsaved tab in the current window.
    func clearToday() {
        guard let w = currentWindow else { return }
        let ids = todayTabs.map(\.id)
        guard !ids.isEmpty else { return }
        run { [self] in try await closeTabs(ids, in: w) }
    }

    /// Closes tabs without letting Chrome close the window when they are its last ones.
    private func closeTabs(_ ids: [Int], in window: WindowKey) async throws {
        if let live = liveWindow(window), Set(live.tabs.map(\.id)).isSubset(of: Set(ids)) {
            try await openTab(url: "chrome://newtab/", item: nil, in: window)
        }
        try await bridge.send("closeTabs", to: window.profile, args: ["tabIds": ids])
    }

    /// Saves a live tab into the current space (or favorites), Arc's "pin".
    func pin(tab: LiveTab, to loc: LibraryStore.Location? = nil, before: UUID? = nil, intoFolder: UUID? = nil) {
        guard let w = currentWindow, let space = currentSpace else { return }
        let item = SidebarItem.tab(title: tab.displayTitle, url: tab.url, favicon: tab.favIconUrl.isEmpty ? nil : tab.favIconUrl)
        store.withItems(loc ?? .space(space.id)) { $0.insert(item, before: before, intoFolder: intoFolder) }
        // A menu bar link is a shortcut, not the tab's home: the tab stays where it shows now.
        if loc != .menuBar { tabItems[TabKey(profile: w.profile, tabId: tab.id)] = item.id }
        if autoTidyTitles { tidyTitle(item.id) }
    }

    /// Pins the current window's active tab (⌘D).
    func pinActiveTab() {
        guard let tab = currentLiveWindow?.activeTab, let w = currentWindow else { return }
        if tabItems[TabKey(profile: w.profile, tabId: tab.id)] != nil { return }
        pin(tab: tab)
    }

    /// Removes an item from the sidebar. Its open tab (if any) becomes a Today tab.
    func unpin(itemID: UUID) {
        guard let removed = store.removeItem(itemID) else { return }
        let ids = Set([removed.id] + (removed.children?.allTabs.map(\.id) ?? []))
        tabItems = tabItems.filter { !ids.contains($0.value) }
    }

    func newFolder(in spaceID: UUID) {
        store.updateSpace(spaceID) { $0.items.insert(.folder("New Folder"), at: 0) }
    }

    /// Turns a folder into a space of its own, placed right after the space it was in and linked
    /// to the same Chrome profile. Subfolders come along as they are. Tabs from the folder that are
    /// open now stay where they are, as Today tabs.
    @discardableResult
    func convertFolderToSpace(_ folderID: UUID) -> Space? {
        guard case .space(let sourceID)? = store.location(of: folderID),
              let source = store.space(sourceID),
              let folder = store.item(folderID), folder.isFolder else { return nil }
        var space = Space(name: folder.title, emoji: "📁", profileDir: source.profileDir)
        space.items = folder.children ?? []
        store.removeItem(folderID)
        let after = store.library.spaces.firstIndex { $0.id == sourceID } ?? (store.library.spaces.count - 1)
        store.library.spaces.insert(space, at: min(after + 1, store.library.spaces.count))
        let moved = Set(space.items.allTabs.map(\.id))
        tabItems = tabItems.filter { !moved.contains($0.value) }
        return space
    }

    /// Moves a favorite onto another favorite's spot while it's being dragged, so the grid
    /// reorders live under the pointer. Only top-level favorites of one profile take part.
    func reorderFavorite(_ id: UUID, onto target: UUID, profile: String) {
        guard id != target, var favs = store.library.favorites[profile],
              let from = favs.firstIndex(where: { $0.id == id }),
              let to = favs.firstIndex(where: { $0.id == target }) else { return }
        // Removing first shifts the target left when moving forward, so the item lands after it.
        let item = favs.remove(at: from)
        favs.insert(item, at: to)
        store.library.favorites[profile] = favs
    }

    /// Whether `id` is one of a profile's top-level favorites.
    func isTopLevelFavorite(_ id: UUID, profile: String) -> Bool {
        store.library.favorites[profile]?.contains { $0.id == id } ?? false
    }

    // MARK: Tab groups

    /// Whether a tab group shows folded in the sidebar: as the user left it here, else as in Chrome.
    func isFolded(_ group: LiveTabGroup, in window: WindowKey) -> Bool {
        groupFolds[GroupKey(profile: window.profile, groupId: group.id)] ?? group.collapsed
    }

    func toggleFold(_ group: LiveTabGroup, in window: WindowKey) {
        groupFolds[GroupKey(profile: window.profile, groupId: group.id)] = !isFolded(group, in: window)
    }

    /// Saves a group's tabs as a folder at the end of the window's space. The tabs stay open and
    /// move up into it, as if each had been saved.
    func saveGroupAsFolder(_ group: LiveTabGroup, tabs: [LiveTab], in window: WindowKey) {
        guard let spaceID = windowSpaces[window], !tabs.isEmpty else { return }
        let children = tabs.map { SidebarItem.tab(title: $0.displayTitle, url: $0.url, favicon: $0.favIconUrl.nonEmpty) }
        store.updateSpace(spaceID) { $0.items.append(.folder(group.title.isEmpty ? "Tab Group" : group.title, children: children)) }
        for (tab, item) in zip(tabs, children) {
            tabItems[TabKey(profile: window.profile, tabId: tab.id)] = item.id
            if autoTidyTitles { tidyTitle(item.id) }
        }
    }

    /// Takes tabs out of their group in Chrome; they stay open.
    func ungroup(_ tabs: [LiveTab], in window: WindowKey) {
        let ids = tabs.map(\.id)
        run { [self] in try await bridge.send("ungroupTabs", to: window.profile, args: ["tabIds": ids]) }
    }

    /// Closes tabs, e.g. a whole group's.
    func close(tabs: [LiveTab], in window: WindowKey) {
        let ids = tabs.map(\.id)
        guard !ids.isEmpty else { return }
        run { [self] in try await closeTabs(ids, in: window) }
    }

    // MARK: Menu bar links

    /// Pins a link to the menu bar menu. It's a copy: the tab, and any saved item, stay as they are.
    /// A link that's already there isn't added twice.
    func pinToMenuBar(title: String, url: String, favicon: String? = nil) {
        guard url.hasPrefix("http") || url.hasPrefix("file:"),
              !store.library.menuBarLinks.allTabs.contains(where: { $0.url.map { urlsMatch($0, url) } ?? false }) else { return }
        let item = SidebarItem.tab(title: title, url: url, favicon: favicon)
        store.library.menuBarLinks.append(item)
        if autoTidyTitles { tidyTitle(item.id) }
        FaviconCache.shared.prefetch(favicon: favicon, pageURL: url)
    }

    func pinToMenuBar(tab: LiveTab) {
        pinToMenuBar(title: tab.displayTitle, url: tab.url, favicon: tab.favIconUrl.nonEmpty)
    }

    /// Pins the focused window's active tab to the menu bar menu.
    func pinActiveTabToMenuBar() {
        guard let tab = currentLiveWindow?.activeTab else { return }
        pinToMenuBar(tab: tab)
    }

    var activeTabIsInMenuBar: Bool {
        guard let url = currentLiveWindow?.activeTab?.url else { return false }
        return store.library.menuBarLinks.allTabs.contains { $0.url.map { urlsMatch($0, url) } ?? false }
    }

    /// The profile a menu bar link opens in: its own, else the default from Settings, else the
    /// profile of the Chrome window in front.
    func menuBarProfile(for item: SidebarItem) -> String? {
        [item.profileDir, store.library.menuBarProfile].compactMap { $0 }.first { p in
            chromeProfiles.contains { $0.directory == p }
        } ?? currentProfile
    }

    /// Opens a menu bar link in its profile. If it's already open there, that tab comes forward;
    /// otherwise it opens as a new tab in that profile's front window (or a new window).
    func openMenuBarLink(_ id: UUID) {
        guard let item = store.library.menuBarLinks.find(id), let url = item.url,
              let profile = menuBarProfile(for: item) else { return }
        Chrome.activate()
        guard bridge.isConnected(profile) else {
            // The extension isn't running in that profile (or Chrome is closed): Chrome can still
            // open the URL in the profile from the command line.
            Chrome.open(profile: profile, url: url)
            return
        }
        run { [self] in
            if let tab = bridge.profiles[profile]?.windows.lazy.flatMap(\.tabs).first(where: { urlsMatch($0.url, url) }) {
                try await bridge.send("activateTab", to: profile, args: ["tabId": tab.id])
            } else if let window = frontWindow(inProfile: profile) {
                try await openTab(url: url, item: nil, in: window)
            } else {
                _ = try await bridge.send("newWindow", to: profile, args: ["url": url, "focused": true], as: NewWindow.self)
            }
        }
    }

    /// The window to open a tab in for a profile: the focused one if it's that profile's, else
    /// the window of the space that profile showed last, else any of its windows.
    private func frontWindow(inProfile profile: String) -> WindowKey? {
        if let cw = currentWindow, cw.profile == profile, liveWindow(cw) != nil { return cw }
        if let s = store.library.lastSpaceByProfile[profile], let w = lastWindowForSpace[s], liveWindow(w) != nil { return w }
        return bridge.profiles[profile]?.windows.first.map { WindowKey(profile: profile, windowId: $0.id) }
    }

    // MARK: Spaces and windows

    /// Shows a space: focuses one of its windows, or opens one where the current window is.
    func switchTo(space spaceID: UUID) {
        guard let space = store.space(spaceID) else { return }
        if let cw = currentWindow, windowSpaces[cw] == spaceID { return }
        let bounds = currentLiveWindow?.bounds
        run { [self] in
            if let target = lastWindowForSpace[spaceID].flatMap({ liveWindow($0) != nil ? $0 : nil }) ?? windows(for: spaceID).first {
                var args: [String: Any] = ["windowId": target.windowId]
                if let b = bounds { args["bounds"] = boundsDict(b) }
                try await bridge.send("focusWindow", to: target.profile, args: args)
                currentWindow = target
            } else {
                let w = try await openWindow(for: space, bounds: bounds)
                currentWindow = w
            }
            onLayoutChange?()
        }
    }

    /// Moves the current window to another space without opening a new one.
    func assignCurrentWindow(to spaceID: UUID) {
        guard let w = currentWindow, let space = store.space(spaceID), space.profileDir == w.profile else { return }
        windowSpaces[w] = spaceID
        lastWindowForSpace[spaceID] = w
        reconcile(profile: w.profile)
    }

    /// Moves a Today tab into another space's window.
    func move(tab: LiveTab, toSpace spaceID: UUID) {
        guard let from = currentWindow, let space = store.space(spaceID) else { return }
        run { [self] in
            let target = try await ensureWindow(space: spaceID, focus: false)
            if target.profile == from.profile {
                try await bridge.send("moveTab", to: from.profile, args: ["tabId": tab.id, "windowId": target.windowId])
            } else {
                // Tabs can't cross profiles; reopen it there.
                try await openTab(url: tab.url, item: nil, in: target)
                try await closeTabs([tab.id], in: from)
            }
            _ = space
        }
    }

    private func boundsDict(_ b: LiveBounds) -> [String: Int] {
        ["left": b.left, "top": b.top, "width": b.width, "height": b.height]
    }

    /// A window showing `space`: the current one if it matches, else an existing one, else a new one.
    private func ensureWindow(space spaceID: UUID?, focus: Bool = true) async throws -> WindowKey {
        guard let spaceID, let space = store.space(spaceID) else {
            if let cw = currentWindow { return cw }
            throw BridgeError(message: "No Chrome window is open")
        }
        if let cw = currentWindow, windowSpaces[cw] == spaceID, liveWindow(cw) != nil { return cw }
        if let existing = lastWindowForSpace[spaceID].flatMap({ liveWindow($0) != nil ? $0 : nil }) ?? windows(for: spaceID).first {
            if focus { try await bridge.send("focusWindow", to: existing.profile, args: ["windowId": existing.windowId]) }
            return existing
        }
        return try await openWindow(for: space, bounds: currentLiveWindow?.bounds)
    }

    /// A window in `profile` for favorites: the current window if it's in that profile.
    private func ensureWindow(profile: String) async throws -> WindowKey {
        if let cw = currentWindow, cw.profile == profile, liveWindow(cw) != nil { return cw }
        if let space = store.library.spaces.first(where: { $0.profileDir == profile }) {
            return try await ensureWindow(space: space.id)
        }
        throw BridgeError(message: "No space uses profile \(profile)")
    }

    nonisolated private struct NewWindow: Decodable { let windowId: Int }

    private func openWindow(for space: Space, bounds: LiveBounds?) async throws -> WindowKey {
        let profile = space.profileDir
        if !bridge.isConnected(profile) {
            // Start Chrome in that profile; its first window becomes this space's.
            pendingSpaceForProfile[profile] = space.id
            Chrome.open(profile: profile)
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(250))
                if let w = bridge.profiles[profile]?.windows.first {
                    let key = WindowKey(profile: profile, windowId: w.id)
                    windowSpaces[key] = space.id
                    return key
                }
            }
            pendingSpaceForProfile[profile] = nil
            throw BridgeError(message: "Chrome profile “\(profileName(profile))” didn't connect. Is the BrowserSideKick extension installed and linked there?")
        }
        pendingSpaceForProfile[profile] = space.id
        var args: [String: Any] = ["focused": true]
        if let b = bounds { args["bounds"] = boundsDict(b) }
        let r = try await bridge.send("newWindow", to: profile, args: args, as: NewWindow.self)
        pendingSpaceForProfile[profile] = nil
        let key = WindowKey(profile: profile, windowId: r.windowId)
        windowSpaces[key] = space.id
        lastWindowForSpace[space.id] = key
        return key
    }

    func setBounds(_ bounds: LiveBounds, for window: WindowKey) {
        run { [self] in try await bridge.send("setBounds", to: window.profile, args: ["windowId": window.windowId, "bounds": boundsDict(bounds)]) }
    }

    // MARK: Shortcuts and command bar

    /// Copies the URL of the active tab in `window` (the focused window when nil).
    @discardableResult
    func copyActiveURL(in window: WindowKey? = nil) -> Bool {
        guard let key = window ?? currentWindow, let url = liveWindow(key)?.activeTab?.url, !url.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        return true
    }

    func switchTo(spaceAt index: Int) {
        let spaces = store.library.spaces
        guard spaces.indices.contains(index) else { return }
        switchTo(space: spaces[index].id)
    }

    // MARK: Windows

    nonisolated struct WindowEntry: Identifiable {
        let key: WindowKey
        let space: Space?
        let title: String
        let tabCount: Int
        let isCurrent: Bool
        var id: WindowKey { key }
    }

    /// Every open Chrome window, grouped in space order, for the Dock and menu bar menus.
    var openWindows: [WindowEntry] {
        let order = Dictionary(uniqueKeysWithValues: store.library.spaces.enumerated().map { ($1.id, $0) })
        var out: [WindowEntry] = []
        for (profile, live) in bridge.profiles {
            for w in live.windows {
                let key = WindowKey(profile: profile, windowId: w.id)
                let space = windowSpaces[key].flatMap { store.space($0) }
                out.append(WindowEntry(key: key, space: space, title: w.activeTab?.displayTitle ?? "New Window",
                                       tabCount: w.tabs.count, isCurrent: key == currentWindow))
            }
        }
        return out.sorted {
            let a = $0.space.flatMap { order[$0.id] } ?? .max, b = $1.space.flatMap { order[$0.id] } ?? .max
            return a != b ? a < b : $0.key.windowId < $1.key.windowId
        }
    }

    /// Brings a Chrome window to the front.
    func focus(window key: WindowKey) {
        run { [self] in
            try await bridge.send("focusWindow", to: key.profile, args: ["windowId": key.windowId])
            Chrome.activate()
        }
    }

    /// Next (+1) or previous (-1) space in sidebar order, wrapping around.
    func cycleSpace(by step: Int) {
        let spaces = store.library.spaces
        guard !spaces.isEmpty else { return }
        let i = currentSpace.flatMap { s in spaces.firstIndex { $0.id == s.id } } ?? 0
        switchTo(space: spaces[(i + step + spaces.count) % spaces.count].id)
    }

    // MARK: Linking spaces to profiles

    /// Links a space to a Chrome profile. Its windows in the old profile go to another space of
    /// that profile; next time the space is opened it opens in the new profile.
    func link(space spaceID: UUID, toProfile dir: String) {
        guard let old = store.space(spaceID)?.profileDir, old != dir else { return }
        store.updateSpace(spaceID) { $0.profileDir = dir }
        windowSpaces = windowSpaces.filter { !($0.value == spaceID && $0.key.profile != dir) }
        lastWindowForSpace[spaceID] = nil
        if store.library.lastSpaceByProfile[old] == spaceID { store.library.lastSpaceByProfile[old] = nil }
        reconcile(profile: old)
    }

    /// Profiles in Chrome plus any a space still points at that Chrome no longer lists.
    var linkableProfiles: [ChromeProfile] {
        var out = chromeProfiles
        for s in store.library.spaces where !out.contains(where: { $0.directory == s.profileDir }) {
            out.append(ChromeProfile(directory: s.profileDir, name: s.profileDir, email: ""))
        }
        return out
    }

    func spaces(inProfile dir: String) -> [Space] {
        store.library.spaces.filter { $0.profileDir == dir }
    }

    /// Loads a URL in the current window's active tab (⌘L), or a new tab if there is none.
    func navigateActiveTab(_ url: String) {
        guard let w = currentWindow, let tab = currentLiveWindow?.activeTab else { openURL(url); return }
        run { [self] in try await bridge.send("navigate", to: w.profile, args: ["tabId": tab.id, "url": url]) }
    }

    /// Every open tab in every connected profile, for "Switch to Tab".
    var allOpenTabs: [(window: WindowKey, tab: LiveTab)] {
        bridge.profiles.values.flatMap { p in
            p.windows.flatMap { w in w.tabs.map { (WindowKey(profile: p.key, windowId: w.id), $0) } }
        }
    }

    func activate(tab: LiveTab, in window: WindowKey) {
        run { [self] in try await bridge.send("activateTab", to: window.profile, args: ["tabId": tab.id]) }
    }

    // MARK: Drag and drop

    /// Drag payloads: "tab:<chrome tab id>" for a live tab in the current window, "item:<uuid>" for a saved item.
    static func payload(tab: LiveTab) -> String { "tab:\(tab.id)" }
    static func payload(item: UUID) -> String { "item:\(item.uuidString)" }

    @discardableResult
    func drop(_ payloads: [String], to loc: LibraryStore.Location, before: UUID? = nil, intoFolder: UUID? = nil) -> Bool {
        var handled = false
        for p in payloads {
            if p.hasPrefix("tab:"), let id = Int(p.dropFirst(4)), let tab = currentLiveWindow?.tabs.first(where: { $0.id == id }) {
                if let w = currentWindow, let existing = tabItems[TabKey(profile: w.profile, tabId: id)] {
                    store.moveItem(existing, to: loc, before: before, intoFolder: intoFolder)
                } else {
                    pin(tab: tab, to: loc, before: before, intoFolder: intoFolder)
                }
                handled = true
            } else if p.hasPrefix("item:"), let id = UUID(uuidString: String(p.dropFirst(5))), id != before, id != intoFolder {
                store.moveItem(id, to: loc, before: before, intoFolder: intoFolder)
                handled = true
            }
        }
        return handled
    }

    /// Dropping a saved item on the Today list unpins it (its tab stays open).
    @discardableResult
    func dropOnToday(_ payloads: [String]) -> Bool {
        let ids = payloads.compactMap { $0.hasPrefix("item:") ? UUID(uuidString: String($0.dropFirst(5))) : nil }
        ids.forEach(unpin(itemID:))
        return !ids.isEmpty
    }

    // MARK: Titles

    var titleTidyingAvailable: Bool { TitleTidier.isAvailable }

    /// Tidies a saved tab's title. `force` also redoes titles the user typed.
    func tidyTitle(_ id: UUID, force: Bool = false) {
        guard let item = store.item(id), let url = item.url, force || !item.titleIsCustom else { return }
        if force { store.updateItem(id) { $0.titleIsCustom = false } }
        tidier.enqueue(id: id, title: item.originalTitle ?? item.title, url: url)
    }

    func tidyAllTitles(in spaceID: UUID) {
        store.space(spaceID)?.items.allTabs.forEach { tidyTitle($0.id) }
    }

    func restoreOriginalTitle(_ id: UUID) {
        store.updateItem(id) { if let o = $0.originalTitle { $0.title = o; $0.titleIsCustom = true } }
    }

    // MARK: Import and export

    /// Adds Arc spaces and favorites. `profileMap` maps Arc profile dirs to Chrome profile dirs.
    func importArc(_ result: ArcImporter.Result, includeUnpinned: Bool, profileMap: [String: String]) {
        for imported in result.spaces where imported.include {
            var space = imported.space
            space.profileDir = profileMap[imported.arcProfile] ?? "Default"
            if includeUnpinned, !imported.unpinned.isEmpty {
                space.items.append(.folder("Arc Today tabs", children: imported.unpinned))
            }
            store.library.spaces.append(space)
        }
        for (arcProfile, favs) in result.favorites {
            let dir = profileMap[arcProfile] ?? "Default"
            var existing = store.library.favorites[dir] ?? []
            let have = Set(existing.allTabs.compactMap { $0.url.map(urlKey) })
            existing += favs.filter { $0.url.map { !have.contains(urlKey($0)) } ?? false }
            store.library.favorites[dir] = existing
        }
    }

    func exportJSON(to url: URL) throws {
        try LibraryExporter.json(store.library).write(to: url, options: .atomic)
    }

    func exportBookmarks(to url: URL) throws {
        let names = Dictionary(chromeProfiles.map { ($0.directory, $0.name) }, uniquingKeysWith: { a, _ in a })
        try LibraryExporter.bookmarksHTML(store.library, profileNames: names).write(to: url, atomically: true, encoding: .utf8)
    }

    /// Replaces the library with a backup.
    func importBackup(from url: URL) throws {
        store.library = try LibraryExporter.library(fromJSON: Data(contentsOf: url))
        windowSpaces = [:]
        tabItems = [:]
        for key in bridge.connectedProfileKeys { reconcile(profile: key) }
    }

    // MARK: Archive

    /// Archives a space: keeps its saved tree and every tab open in it in the searchable archive,
    /// then removes it from the sidebar and closes its windows.
    func archive(space spaceID: UUID) {
        guard let space = store.space(spaceID) else { return }
        let keys = windows(for: spaceID)
        var open: [SidebarItem] = []
        var seen = Set<String>()
        for key in keys {
            for tab in liveWindow(key)?.tabs ?? [] where tabItems[TabKey(profile: key.profile, tabId: tab.id)] == nil {
                guard tab.url.hasPrefix("http"), seen.insert(urlKey(tab.url)).inserted else { continue }
                open.append(.tab(title: tab.displayTitle, url: tab.url, favicon: tab.favIconUrl.isEmpty ? nil : tab.favIconUrl))
            }
        }
        store.library.archivedSpaces.insert(ArchivedSpace(space: space, archivedAt: .now, openTabs: open), at: 0)
        store.deleteSpace(spaceID)
        let fallback = store.library.spaces.first { $0.profileDir == space.profileDir } ?? store.library.spaces.first
        if fallback == nil { store.addSpace(name: profileName(space.profileDir), emoji: "🌐", profileDir: space.profileDir) }
        run { [self] in
            for key in keys {
                guard let ids = liveWindow(key)?.tabs.map(\.id), !ids.isEmpty else { continue }
                try await bridge.send("closeTabs", to: key.profile, args: ["tabIds": ids])
            }
        }
        windowSpaces = windowSpaces.filter { $0.value != spaceID }
    }

    /// Brings an archived space back; tabs that were open come back as a folder.
    func restore(archived id: UUID) {
        guard let i = store.library.archivedSpaces.firstIndex(where: { $0.id == id }) else { return }
        let archived = store.library.archivedSpaces.remove(at: i)
        var space = archived.space
        if !archived.openTabs.isEmpty {
            space.items.append(.folder("Open when archived", children: archived.openTabs))
        }
        store.library.spaces.append(space)
    }

    func deleteArchived(_ id: UUID) {
        store.library.archivedSpaces.removeAll { $0.id == id }
    }
}
