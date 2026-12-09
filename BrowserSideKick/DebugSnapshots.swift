#if DEBUG
import AppKit
import SwiftUI

/// Renders Settings panes and setup-guide steps to PNGs, for checking layout without
/// screen recording: BSK_SNAPSHOT_DIR=/path BrowserSideKick
enum DebugSnapshots {
    /// CGWindowListCreateImage is hidden from Swift in newer SDKs but still works for the
    /// app's own windows without screen-recording permission.
    private static func captureOwnWindow(_ number: Int) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(.null, 1 << 3, UInt32(number), 1 << 0)?.takeRetainedValue()
    }

    static func run(dir: String, model: AppModel, sidebar: SidebarController, prefs: AppPreferences, shortcuts: ShortcutManager) {
        if Demo.isOn { ReadmeShots.run(dir: dir, model: model, sidebar: sidebar, prefs: prefs, shortcuts: shortcuts); return }
        var jobs: [(String, NSSize, AnyView)] = []
        var prepare: [String: () -> Void] = [:]
        for page in SettingsView.Page.allCases {
            jobs.append(("settings-\(page.rawValue)", NSSize(width: 600, height: 760),
                         AnyView(SettingsView.pane(page).environment(model).environment(sidebar).environment(prefs).environment(shortcuts))))
        }
        jobs.append(("sidebar", NSSize(width: 300, height: 520),
                     AnyView(SidebarView().environment(model).environment(sidebar))))
        // In-memory only: snapshot runs never save the library.
        let demo: () -> Void = {
            guard let id = model.store.library.spaces.first?.id else { return }
            model.store.updateSpace(id) {
                $0.items = [
                    .tab(title: "Q3 Planning Doc", url: "https://docs.google.com/document/d/1"),
                    .tab(title: "Team Wiki", url: "https://confluence.example.com/wiki"),
                    SidebarItem(title: "Projects", url: nil, children: [
                        .tab(title: "Roadmap", url: "https://linear.app/roadmap"),
                        .tab(title: "Design Specs", url: "https://figma.com/file/1"),
                    ]),
                ]
            }
        }
        prepare["sidebar-pinned"] = demo
        jobs.append(("sidebar-pinned", NSSize(width: 300, height: 520),
                     AnyView(SidebarView().environment(model).environment(sidebar))))
        prepare["sidebar-furled"] = {
            if let id = model.store.library.spaces.first?.id { model.store.updateSpace(id) { $0.pinnedCollapsed = true } }
        }
        jobs.append(("sidebar-furled", NSSize(width: 300, height: 520),
                     AnyView(SidebarView().environment(model).environment(sidebar))))
        prepare["theme-picker"] = {
            if let id = model.store.library.spaces.first?.id {
                model.store.updateSpace(id) { $0.pinnedCollapsed = false; $0.colorHex = ThemeSwatch.palette[1].light; $0.colorHexDark = nil; $0.customDark = nil }
            }
        }
        jobs.append(("theme-picker", NSSize(width: 300, height: 330),
                     AnyView(SpaceThemePicker(spaceID: model.store.library.spaces.first?.id ?? UUID(), sidebar: sidebar).environment(model))))
        jobs.append(("sidebar-themed", NSSize(width: 300, height: 520),
                     AnyView(SidebarView().environment(model).environment(sidebar))))
        prepare["theme-picker-dark"] = {
            if let id = model.store.library.spaces.first?.id {
                model.store.updateSpace(id) { $0.customDark = true; $0.colorHexDark = ThemeSwatch.palette[4].dark }
            }
        }
        jobs.append(("theme-picker-dark", NSSize(width: 300, height: 400),
                     AnyView(SpaceThemePicker(spaceID: model.store.library.spaces.first?.id ?? UUID(), sidebar: sidebar).environment(model))))
        jobs.append(("settings-window", NSSize(width: 820, height: 600),
                     AnyView(SettingsView(page: .chrome).environment(model).environment(sidebar).environment(prefs).environment(shortcuts))))
        for step in SetupGuide.Step.allCases {
            jobs.append(("setup-\(step.rawValue)", NSSize(width: 640, height: 620),
                         AnyView(SetupGuide(step: step) {}.environment(model).environment(prefs).environment(shortcuts))))
        }
        _ = 0
        let appearance = ProcessInfo.processInfo.environment["BSK_SNAPSHOT_DARK"] != nil ? NSAppearance(named: .darkAqua) : NSAppearance(named: .aqua)
        Task { @MainActor in
            for (name, size, view) in jobs {
                prepare[name]?()
                let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size),
                                 styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.titlebarAppearsTransparent = true
                w.titleVisibility = .hidden
                w.appearance = appearance
                w.contentViewController = NSHostingController(rootView: view)
                w.setContentSize(size)
                NSApp.activate()
                w.makeKeyAndOrderFront(nil)
                try? await Task.sleep(for: .milliseconds(1500))
                if let image = captureOwnWindow(w.windowNumber) {
                    let rep = NSBitmapImageRep(cgImage: image)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(filePath: dir).appending(path: "\(name).png"))
                }
                w.close()
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
