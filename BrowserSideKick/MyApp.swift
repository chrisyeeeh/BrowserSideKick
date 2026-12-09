import AppKit
import SwiftUI

@main
struct BrowserSideKickApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("BrowserSideKick", systemImage: "sidebar.left") {
            MenuContent(delegate: delegate)
        }
    }
}

private struct MenuContent: View {
    let delegate: AppDelegate

    var body: some View {
        Button(delegate.sidebar.mode == .docked ? "Hide Sidebar" : "Keep Sidebar Open") { delegate.sidebar.toggleMode() }
        Button("Command Bar") { delegate.commandBar.open(newTab: true) }
        Button("Archived Spaces…") { delegate.showArchive() }
        Divider()
        Button("Settings…") { delegate.showSettings() }.keyboardShortcut(",")
        Divider()
        Button("Quit BrowserSideKick") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    lazy var sidebar = SidebarController(model: model)
    lazy var commandBar = CommandBarController(model: model)
    private var shortcuts: ShortcutManager!
    private var windows: [String: NSWindow] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
        sidebar.install(content: SidebarView().environment(model).environment(sidebar))
        model.onShowArchive = { [weak self] in self?.showArchive() }
        model.onShowSettings = { [weak self] in self?.showSettings() }
        commandBar.install(content: CommandBarView().environment(commandBar))
        model.onShowCommandBar = { [weak self] newTab in self?.commandBar.toggle(newTab: newTab) }
        shortcuts = ShortcutManager(model: model, sidebar: sidebar, commandBar: commandBar)
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.store.saveNow()
    }

    func showArchive() {
        present(id: "archive", title: "Archived Spaces", size: NSSize(width: 760, height: 480)) {
            ArchiveView().environment(model).environment(sidebar)
        }
    }

    func showSettings() {
        present(id: "settings", title: "BrowserSideKick Settings", size: NSSize(width: 680, height: 500)) {
            SettingsView(shortcuts: shortcuts).environment(model).environment(sidebar)
        }
    }

    /// Shows a regular window (an agent app has no Window menu, so we keep and reuse them).
    private func present<V: View>(id: String, title: String, size: NSSize, @ViewBuilder content: () -> V) {
        let window = windows[id] ?? {
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable],
                             backing: .buffered, defer: false)
            w.title = title
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: content())
            w.center()
            windows[id] = w
            return w
        }()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
