import AppKit
import SwiftUI

@main
struct BrowserSideKickApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("BrowserSideKick", systemImage: "sidebar.left") {
            MenuContent(delegate: delegate)
        }
        .commands {
            // The app menu, when the app shows in the Dock.
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
            }
        }
    }
}

/// The menu bar menu. Shortcut hints follow the user's bindings; they act while Chrome is in front.
private struct MenuContent: View {
    let delegate: AppDelegate

    var body: some View {
        let model = delegate.model
        let shortcuts = delegate.shortcuts
        let links = model.store.library.menuBarLinks
        if !links.isEmpty {
            Section("Pinned Links") {
                ForEach(links) { link in MenuBarLinkItem(item: link, model: model) }
            }
        }
        Button("Pin Current Tab Here") { model.pinActiveTabToMenuBar() }
            .disabled(model.currentLiveWindow?.activeTab == nil || model.activeTabIsInMenuBar)
        Button("Edit Pinned Links…") { delegate.showSettings(page: .menuBar) }
        Divider()
        Button(delegate.sidebar.mode == .docked ? "Hide Sidebar" : "Keep Sidebar Open") { delegate.sidebar.toggleMode() }
            .menuShortcut(shortcuts?.combo(.toggleSidebar))
        Button("Command Bar") { delegate.commandBar.open(newTab: true) }
            .menuShortcut(shortcuts?.combo(.commandBar))
        Menu("Switch Space") {
            ForEach(Array(model.store.library.spaces.enumerated()), id: \.element.id) { i, space in
                Button("\(space.emoji)  \(space.name)") { delegate.switchTo(space: space.id) }
                    .menuShortcut(i < 9 ? shortcuts?.combo(.switchSpace).map { KeyCombo(keyCode: ShortcutManager.digitKeys[i], modifiers: $0.flags, key: "\(i + 1)") } : nil)
            }
            Divider()
            Button("Next Space") { delegate.cycleSpace(1) }
                .menuShortcut(shortcuts?.combo(.nextSpace))
            Button("Previous Space") { delegate.cycleSpace(-1) }
                .menuShortcut(shortcuts?.combo(.previousSpace))
        }
        Button("Archived Spaces…") { delegate.showArchive() }
        let windows = model.openWindows
        if !windows.isEmpty {
            Divider()
            Section("Chrome Windows") {
                ForEach(windows) { w in
                    Toggle(isOn: Binding(get: { w.isCurrent }, set: { _ in model.focus(window: w.key) })) {
                        Text("\(w.space.map { "\($0.emoji)  " } ?? "")\(w.title)")
                        Text(windowSubtitle(w))
                    }
                }
            }
        }
        Divider()
        if let release = model.updates.pending {
            Button("Update to \(release.version)…") { delegate.showSettings(page: .general) }
        }
        Button("Setup Guide…") { delegate.showSetupGuide() }
        Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
        Divider()
        Button("Quit BrowserSideKick") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

/// A pinned link in the menu bar menu (a folder becomes a submenu). Icons come from the favicon
/// cache, since a menu can't wait for one to load.
private struct MenuBarLinkItem: View {
    let item: SidebarItem
    let model: AppModel

    var body: some View {
        if item.isFolder {
            Menu(item.title) {
                ForEach(item.children ?? []) { child in MenuBarLinkItem(item: child, model: model) }
            }
        } else {
            Button {
                model.openMenuBarLink(item.id)
            } label: {
                Label {
                    Text(item.title)
                } icon: {
                    if let image = FaviconCache.shared.menuImage(favicon: item.faviconURL, pageURL: item.url) {
                        Image(nsImage: image)
                    } else {
                        Image(systemName: "link")
                    }
                }
            }
        }
    }
}

func windowSubtitle(_ w: AppModel.WindowEntry) -> String {
    let tabs = w.tabCount == 1 ? "1 tab" : "\(w.tabCount) tabs"
    return [w.space?.name, tabs].compactMap { $0 }.joined(separator: " · ")
}

/// An NSMenuItem that runs a closure.
private final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let prefs = AppPreferences()
    lazy var sidebar = SidebarController(model: model)
    lazy var commandBar = CommandBarController(model: model)
    private(set) var shortcuts: ShortcutManager?
    private var windows: [String: NSWindow] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        prefs.applyDockPolicy()
        model.start()
        sidebar.install(content: SidebarView().environment(model).environment(sidebar)) { [model, sidebar] key in
            InactiveSidebar(key: key).environment(model).environment(sidebar)
        }
        model.onShowArchive = { [weak self] in self?.showArchive() }
        model.onShowSettings = { [weak self] in self?.showSettings() }
        model.onShowSetupGuide = { [weak self] in self?.showSetupGuide() }
        commandBar.install(content: CommandBarView().environment(commandBar))
        model.onShowCommandBar = { [weak self] newTab in self?.commandBar.toggle(newTab: newTab) }
        shortcuts = ShortcutManager(model: model, sidebar: sidebar, commandBar: commandBar)
        #if DEBUG
        if let dir = ProcessInfo.processInfo.environment["BSK_SNAPSHOT_DIR"] {
            DebugSnapshots.run(dir: dir, model: model, sidebar: sidebar, prefs: prefs, shortcuts: shortcuts!)
            return
        }
        #endif
        if !prefs.onboardingDone { showSetupGuide() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Snapshot runs share library.json with any running copy; never write it from one.
        guard ProcessInfo.processInfo.environment["BSK_SNAPSHOT_DIR"] == nil else { return }
        model.store.saveNow()
    }

    /// Clicking the Dock icon opens Settings (or the setup guide until it's done).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { prefs.onboardingDone ? showSettings() : showSetupGuide() }
        return true
    }

    /// Right-clicking the Dock icon lists Chrome's windows by space, like Chrome's own Dock menu.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let links = model.store.library.menuBarLinks.allTabs
        if !links.isEmpty {
            menu.addItem(.sectionHeader(title: "Pinned Links"))
            for link in links {
                let item = ActionMenuItem(link.title) { [weak self] in self?.model.openMenuBarLink(link.id) }
                item.image = FaviconCache.shared.menuImage(favicon: link.faviconURL, pageURL: link.url)
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        let windows = model.openWindows
        if windows.isEmpty {
            let empty = NSMenuItem(title: "No Chrome windows", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        var lastSpace: UUID??
        for w in windows {
            if lastSpace != nil, lastSpace! != w.space?.id { menu.addItem(.separator()) }
            if lastSpace == nil || lastSpace! != w.space?.id {
                menu.addItem(.sectionHeader(title: w.space.map { "\($0.emoji)  \($0.name)" } ?? "Other"))
            }
            lastSpace = .some(w.space?.id)
            let item = ActionMenuItem(w.title) { [weak self] in self?.model.focus(window: w.key) }
            item.subtitle = w.tabCount == 1 ? "1 tab" : "\(w.tabCount) tabs"
            item.state = w.isCurrent ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Command Bar") { [weak self] in self?.commandBar.open(newTab: true) })
        menu.addItem(ActionMenuItem("Settings…") { [weak self] in self?.showSettings() })
        return menu
    }

    // Switching spaces from the menu: bring Chrome forward first so the sidebar follows.
    func switchTo(space id: UUID) {
        Chrome.activate()
        model.switchTo(space: id)
    }

    func cycleSpace(_ step: Int) {
        Chrome.activate()
        model.cycleSpace(by: step)
    }

    func showArchive() {
        present(id: "archive", title: "Archived Spaces", size: NSSize(width: 760, height: 480)) {
            ArchiveView().environment(model).environment(sidebar)
        }
    }

    func showSettings(page: SettingsView.Page) {
        model.requestedSettingsPage = page
        showSettings()
    }

    func showSettings() {
        guard let shortcuts else { return }
        present(id: "settings", title: "BrowserSideKick Settings", size: NSSize(width: 820, height: 600), chromeless: true) {
            SettingsView()
                .environment(model).environment(sidebar).environment(prefs).environment(shortcuts)
        }
    }

    func showSetupGuide() {
        guard let shortcuts else { return }
        present(id: "setup", title: "Welcome to BrowserSideKick", size: NSSize(width: 640, height: 620), chromeless: true, resizable: false) {
            SetupGuide { [weak self] in self?.windows["setup"]?.close() }
                .environment(model).environment(prefs).environment(shortcuts)
        }
    }

    /// Shows a regular window (an agent app has no Window menu, so we keep and reuse them).
    /// `chromeless` lets content run under a transparent title bar.
    private func present<V: View>(id: String, title: String, size: NSSize, chromeless: Bool = false, resizable: Bool = true,
                                  @ViewBuilder content: () -> V) {
        let window = windows[id] ?? {
            var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
            if resizable { style.insert(.resizable) }
            if chromeless { style.insert(.fullSizeContentView) }
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
            w.title = title
            w.isReleasedWhenClosed = false
            if chromeless {
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.toolbarStyle = .unified
            }
            w.contentViewController = NSHostingController(rootView: content())
            w.setContentSize(size)
            w.center()
            windows[id] = w
            return w
        }()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
