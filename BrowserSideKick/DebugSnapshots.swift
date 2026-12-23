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
        // BSK_UPDATE_TEST=1 with BSK_FAKE_VERSION=1.0: updates this copy to the published release,
        // without reopening it, and writes the outcome to update.txt.
        if ProcessInfo.processInfo.environment["BSK_UPDATE_TEST"] != nil {
            Task { @MainActor in
                await model.updates.check()
                var log = "check: \(model.updates.state)\n"
                await model.updates.install(relaunch: false)
                log += "install: \(model.updates.state)\n"
                try? log.write(to: URL(filePath: dir).appending(path: "update.txt"), atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
            }
            return
        }
        if Demo.isOn, ProcessInfo.processInfo.environment["BSK_SNAPSHOT_ONLY"] == nil { ReadmeShots.run(dir: dir, model: model, sidebar: sidebar, prefs: prefs, shortcuts: shortcuts); return }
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
        jobs.append(("theme-picker", NSSize(width: 300, height: 600),
                     AnyView(SpaceThemePicker(spaceID: model.store.library.spaces.first?.id ?? UUID(), sidebar: sidebar).environment(model))))
        jobs.append(("sidebar-themed", NSSize(width: 300, height: 520),
                     AnyView(SidebarView().environment(model).environment(sidebar))))
        prepare["theme-picker-dark"] = {
            if let id = model.store.library.spaces.first?.id {
                model.store.updateSpace(id) { $0.customDark = true; $0.colorHexDark = ThemeSwatch.palette[4].dark }
            }
        }
        jobs.append(("theme-picker-dark", NSSize(width: 300, height: 760),
                     AnyView(SpaceThemePicker(spaceID: model.store.library.spaces.first?.id ?? UUID(), sidebar: sidebar, mixing: true).environment(model))))
        // One look per effect: auto text on a dark color, no gradient, grain, a pale color in Dark Mode.
        let looks: [(String, (inout Space) -> Void)] = [
            ("dark-gradient", { $0.colorHex = "#433B3A"; $0.colorStrength = 1.47 }),
            ("dark-flat", { $0.colorHex = "#433B3A"; $0.colorStrength = 2.4; $0.gradientAmount = 0 }),
            ("dark-grain", { $0.colorHex = "#34406A"; $0.colorStrength = 3; $0.gradientAmount = 0; $0.textureAmount = 1; $0.fontStyle = "rounded" }),
            ("pale-grain", { $0.colorHex = "#E6A57A"; $0.colorStrength = 2; $0.textureAmount = 0.5; $0.fontStyle = "serif" }),
        ]
        for (name, look) in looks {
            prepare["look-\(name)"] = {
                guard let id = model.store.library.spaces.first?.id else { return }
                demo()
                model.store.updateSpace(id) { s in
                    s.pinnedCollapsed = false
                    s.customDark = nil; s.colorHexDark = nil; s.colorStrength = nil
                    s.gradientAmount = nil; s.textureAmount = nil; s.textTone = nil; s.fontStyle = nil
                    look(&s)
                }
            }
            jobs.append(("look-\(name)", NSSize(width: 300, height: 520),
                         AnyView(SidebarView().environment(model).environment(sidebar))))
        }
        jobs.append(("settings-window", NSSize(width: 820, height: 600),
                     AnyView(SettingsView(page: .chrome).environment(model).environment(sidebar).environment(prefs).environment(shortcuts))))
        prepare["update-available"] = {
            let page = URL(string: "https://github.com/chrisyeeeh/BrowserSideKick/releases")!
            model.updates.debugSet(.available(.init(version: "9.9", download: page, sha256: nil, page: page)))
        }
        jobs.append(("update-available", NSSize(width: 820, height: 600),
                     AnyView(SettingsView(page: .general).environment(model).environment(sidebar).environment(prefs).environment(shortcuts))))
        prepare["update-none"] = { model.updates.debugSet(.upToDate) }
        jobs.append(("update-none", NSSize(width: 600, height: 1150),
                     AnyView(SettingsView.pane(.general).environment(model).environment(sidebar).environment(prefs).environment(shortcuts))))
        for step in SetupGuide.Step.allCases {
            jobs.append(("setup-\(step.rawValue)", NSSize(width: 640, height: 620),
                         AnyView(SetupGuide(step: step) {}.environment(model).environment(prefs).environment(shortcuts))))
        }
        // BSK_SNAPSHOT_ONLY=theme,look renders just the jobs with those prefixes.
        if let only = ProcessInfo.processInfo.environment["BSK_SNAPSHOT_ONLY"]?.split(separator: ",") {
            jobs.removeAll { job in !only.contains { job.0.hasPrefix($0) } }
        }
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
