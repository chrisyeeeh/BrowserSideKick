#if DEBUG
import AppKit
import SwiftUI

/// Renders the README screenshots from the fictional `Demo` data:
///   BSK_DEMO=1 BSK_SNAPSHOT_DIR=/path BrowserSideKick
/// Each shot sits on a generated wallpaper window, so materials and shadows look like a real
/// desktop and nothing of the actual screen shows through.
enum ReadmeShots {
    private struct Shot {
        let name: String
        let size: NSSize
        var dark = false
        var titled = false
        var margin: CGFloat = 40
        let view: AnyView
    }

    static func run(dir: String, model: AppModel, sidebar: SidebarController, prefs: AppPreferences, shortcuts: ShortcutManager) {
        let bar = CommandBarController(model: model)
        let env = { (v: AnyView) in AnyView(v.environment(model).environment(sidebar).environment(prefs).environment(shortcuts).environment(bar)) }
        let workID = model.store.library.spaces.first?.id ?? UUID()

        let shots: [Shot] = [
            Shot(name: "hero", size: NSSize(width: 1240, height: 780), margin: 0, view: env(AnyView(HeroShot()))),
            Shot(name: "sidebar-light", size: NSSize(width: 290, height: 720), view: env(AnyView(SidebarCard()))),
            Shot(name: "sidebar-dark", size: NSSize(width: 290, height: 720), dark: true, view: env(AnyView(SidebarCard()))),
            Shot(name: "command-bar", size: NSSize(width: 620, height: 250), view: env(AnyView(CommandBarCard()))),
            Shot(name: "theme", size: NSSize(width: 300, height: 340), view: env(AnyView(ThemeCard(spaceID: workID)))),
            Shot(name: "settings-general", size: NSSize(width: 820, height: 680), titled: true, view: env(AnyView(SettingsView(page: .general)))),
            Shot(name: "settings-spaces", size: NSSize(width: 820, height: 680), titled: true, view: env(AnyView(SettingsView(page: .spaces)))),
            Shot(name: "settings-shortcuts", size: NSSize(width: 820, height: 680), titled: true, view: env(AnyView(SettingsView(page: .shortcuts)))),
            Shot(name: "settings-chrome", size: NSSize(width: 820, height: 680), titled: true, view: env(AnyView(SettingsView(page: .chrome)))),
            Shot(name: "setup-welcome", size: NSSize(width: 640, height: 620), titled: true, view: env(AnyView(SetupGuide(step: .welcome) {}))),
            Shot(name: "setup-extension", size: NSSize(width: 640, height: 620), titled: true, view: env(AnyView(SetupGuide(step: .extensionInstall) {}))),
        ]

        Task { @MainActor in
            // macOS may show a cached icon for a rebuilt app; use the one in the asset catalog.
            if let icon = NSImage(named: "AppIcon") { NSApp.applicationIconImage = icon }
            // Builds the command bar's search index from the demo tabs.
            bar.open(newTab: true)
            bar.close()
            bar.query = "roadmap"

            guard let screen = NSScreen.main else { NSApp.terminate(nil); return }
            let backdrop = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            backdrop.isReleasedWhenClosed = false
            backdrop.contentView = NSHostingView(rootView: Wallpaper())
            // Above every normal window, so the materials in each shot only ever see the wallpaper.
            backdrop.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            backdrop.orderFrontRegardless()
            try? await Task.sleep(for: .seconds(1.5))   // let the wallpaper draw before the first shot

            for (i, shot) in shots.enumerated() {
                NSApp.appearance = NSAppearance(named: shot.dark ? .darkAqua : .aqua)
                let origin = NSPoint(x: screen.frame.midX - shot.size.width / 2, y: screen.frame.midY - shot.size.height / 2)
                var style: NSWindow.StyleMask = shot.titled ? [.titled, .closable, .miniaturizable, .fullSizeContentView] : [.borderless]
                if shot.titled { style.insert(.resizable) }
                let w = NSWindow(contentRect: NSRect(origin: origin, size: shot.size), styleMask: style, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                if shot.titled {
                    w.titlebarAppearsTransparent = true
                    w.titleVisibility = .hidden
                    w.toolbarStyle = .unified
                } else {
                    w.isOpaque = false
                    w.backgroundColor = .clear
                    w.hasShadow = false
                }
                w.contentViewController = NSHostingController(rootView: shot.view)
                w.setContentSize(shot.size)
                w.setFrameOrigin(origin)
                w.level = NSWindow.Level(rawValue: backdrop.level.rawValue + 1)
                w.orderFrontRegardless()
                if shot.titled { w.makeKey() }
                try? await Task.sleep(for: .seconds(i == 0 ? 5 : 2.5))   // favicons load over the network
                w.makeFirstResponder(nil)   // no focused, highlighted text field
                try? await Task.sleep(for: .milliseconds(300))
                let rect = w.frame.insetBy(dx: -shot.margin, dy: -shot.margin)
                if let image = composite(rect: rect, window: w.windowNumber, backdrop: backdrop.windowNumber) {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                        .write(to: URL(filePath: dir).appending(path: "\(shot.name).png"))
                }
                w.close()
            }
            backdrop.close()
            NSApp.terminate(nil)
        }
    }

    /// One of this app's windows (with its shadow) laid over our wallpaper window, within `rect`.
    /// Each capture names a single window of ours, so nothing else on screen can end up in it.
    private static func composite(rect: NSRect, window: Int, backdrop: Int) -> CGImage? {
        guard let back = capture(rect: rect, window: backdrop), let front = capture(rect: rect, window: window),
              let ctx = CGContext(data: nil, width: back.width, height: back.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let full = CGRect(x: 0, y: 0, width: back.width, height: back.height)
        ctx.draw(back, in: full)
        ctx.draw(front, in: full)
        return ctx.makeImage()
    }

    private static func capture(rect: NSRect, window: Int) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let fn = unsafeBitCast(sym, to: Fn.self)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cg = CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        // IncludingWindow only (just this window); BestResolution.
        return fn(cg, 1 << 3, UInt32(window), 1 << 3)?.takeRetainedValue()
    }
}

// MARK: - Compositions

/// A soft, Tahoe-like desktop.
private struct Wallpaper: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let light: [Color] = [Color(hex: "#C9D8F2")!, Color(hex: "#D9CDF0")!, Color(hex: "#F3D6DC")!,
                              Color(hex: "#B9D3EE")!, Color(hex: "#CFC6EE")!, Color(hex: "#F1DCCB")!,
                              Color(hex: "#A9C6E8")!, Color(hex: "#BFB6E6")!, Color(hex: "#E9C9D3")!]
        let dark: [Color] = [Color(hex: "#141B33")!, Color(hex: "#221A3D")!, Color(hex: "#2C1830")!,
                             Color(hex: "#13243F")!, Color(hex: "#1E1F48")!, Color(hex: "#2A1D3B")!,
                             Color(hex: "#0E1D33")!, Color(hex: "#18234A")!, Color(hex: "#251A36")!]
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.55, 0.45], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                     colors: scheme == .dark ? dark : light)
            .ignoresSafeArea()
    }
}

private struct SidebarCard: View {
    var body: some View {
        SidebarView()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
    }
}

private struct CommandBarCard: View {
    var body: some View {
        CommandBarView()
            .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
    }
}

private struct ThemeCard: View {
    @Environment(SidebarController.self) private var sidebar
    let spaceID: UUID
    var body: some View {
        SpaceThemePicker(spaceID: spaceID, sidebar: sidebar)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator, lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The sidebar docked beside a browser window, with the command bar open over it.
private struct HeroShot: View {
    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: 290)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, style: .continuous))
            MockBrowser()
        }
        .frame(width: 1140, height: 700)
        .shadow(color: .black.opacity(0.3), radius: 26, y: 14)
        .overlay(alignment: .top) {
            CommandBarView()
                .frame(width: 600, height: 360, alignment: .top)
                .shadow(color: .black.opacity(0.3), radius: 28, y: 14)
                .padding(.top, 120)
                .offset(x: 145)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A plain browser window showing a made-up roadmap page.
private struct MockBrowser: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: "#FF5F57")!)
                    Circle().fill(Color(hex: "#FEBC2E")!)
                    Circle().fill(Color(hex: "#28C840")!)
                }
                .frame(width: 52, height: 12)
                Image(systemName: "chevron.left").foregroundStyle(.secondary)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                    Text("linear.app/northwind/project/q3-roadmap").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Color.black.opacity(0.05), in: Capsule())
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16)
            .frame(height: 50)
            .background(Color(white: 0.96))
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 6).fill(Color(hex: "#5F66B5")!.gradient).frame(width: 28, height: 28)
                    Text("Q3 Roadmap").font(.system(size: 26, weight: .bold))
                }
                Text("Northwind · 24 issues · Target Sep 30").font(.system(size: 13)).foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        if i > 0 { Divider() }
                        HStack(spacing: 12) {
                            Circle().strokeBorder(row.1, lineWidth: 2).frame(width: 14, height: 14)
                            Text(row.0).font(.system(size: 14))
                            Spacer()
                            Capsule().fill(row.1.opacity(0.15)).frame(width: 74, height: 20)
                                .overlay { Text(row.2).font(.system(size: 11, weight: .medium)).foregroundStyle(row.1) }
                            Circle().fill(Color.gray.opacity(0.25)).frame(width: 22, height: 22)
                        }
                        .padding(.vertical, 11)
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white)
        }
        .environment(\.colorScheme, .light)
        .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 12, topTrailingRadius: 12, style: .continuous))
    }

    private let rows: [(String, Color, String)] = [
        ("Onboarding checklist redesign", Color(hex: "#2F8F83")!, "Done"),
        ("Team spaces in the sidebar", Color(hex: "#5F66B5")!, "In progress"),
        ("Faster search across tabs", Color(hex: "#5F66B5")!, "In progress"),
        ("Usage-based billing", Color(hex: "#D08A5C")!, "In review"),
        ("Offline mode", Color.gray, "Planned"),
        ("Public API v2", Color.gray, "Planned"),
    ]
}
#endif
