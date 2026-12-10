import AppKit
import Observation
import SwiftUI

/// A panel that floats beside Chrome without taking focus from it, but can still take typing
/// (renaming, the command bar).
final class FloatingPanel: NSPanel {
    init(contentRect: NSRect = .zero) {
        super.init(contentRect: contentRect,
                   styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A near-invisible strip on the left edge of the Chrome window: hovering it peeks the sidebar.
private final class EdgeTrackingView: NSView {
    var onEnter: (() -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
}

/// Places the sidebar against the focused Chrome window.
///
/// - Docked: the sidebar sits just left of the window; the window is nudged right if there's no room.
/// - Hidden: Chrome gets the full width. Moving the mouse to the window's left edge slides the
///   sidebar out over the page (a "peek"); it slides away when the mouse leaves.
@Observable
final class SidebarController {
    enum Mode: String { case docked, hidden }

    var mode: Mode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: "sidebarMode")
            modeChanged(from: oldValue)
        }
    }
    var width: CGFloat {
        didSet { UserDefaults.standard.set(Double(width), forKey: "sidebarWidth"); layout() }
    }
    static let widthRange: ClosedRange<CGFloat> = 180...480
    static let defaultWidth: CGFloat = 260

    /// Favorites grid columns; 0 fits as many 52 pt tiles as the width allows.
    var favoriteColumns = UserDefaults.standard.integer(forKey: "favoriteColumns") {
        didSet { UserDefaults.standard.set(favoriteColumns, forKey: "favoriteColumns") }
    }
    /// Most favorites rows shown before the rest fold behind a "+N" tile; 0 shows them all.
    var favoriteRows = UserDefaults.standard.integer(forKey: "favoriteRows") {
        didSet { UserDefaults.standard.set(favoriteRows, forKey: "favoriteRows") }
    }
    private(set) var isPeeking = false
    var isVisible: Bool { mode == .docked || isPeeking }

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let panel = FloatingPanel()
    @ObservationIgnored private let edgePanel = FloatingPanel()
    @ObservationIgnored private var peekTimer: Timer?
    @ObservationIgnored private var outsideTicks = 0
    /// Bounds we last asked each window to take, so we don't resend them on every snapshot.
    @ObservationIgnored private var lastPush: [WindowKey: LiveBounds] = [:]
    /// Windows we narrowed to make room, so hiding the sidebar can give the width back.
    @ObservationIgnored private var pushed: Set<WindowKey> = []
    /// Read-only sidebars beside the other visible Chrome windows.
    @ObservationIgnored private var secondary: [WindowKey: FloatingPanel] = [:]
    @ObservationIgnored private var makeSecondary: ((WindowKey) -> NSView)?

    /// Also show a sidebar beside every other visible Chrome window (docked mode only).
    var showOnAllWindows = UserDefaults.standard.object(forKey: "sidebarAllWindows") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showOnAllWindows, forKey: "sidebarAllWindows"); layout() }
    }
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(model: AppModel) {
        self.model = model
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: "sidebarMode") ?? "") ?? .docked
        let w = UserDefaults.standard.double(forKey: "sidebarWidth")
        width = w > 0 ? CGFloat(w) : Self.defaultWidth
    }

    func install<Content: View, Other: View>(content: Content, secondary: @escaping (WindowKey) -> Other) {
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        panel.contentView = host
        makeSecondary = { key in
            let v = NSHostingView(rootView: secondary(key))
            v.sizingOptions = []
            return v
        }

        let edge = EdgeTrackingView()
        edge.wantsLayer = true
        edge.onEnter = { [weak self] in self?.peek() }
        edgePanel.contentView = edge
        edgePanel.hasShadow = false
        // Fully clear windows let the mouse through, so keep a trace of alpha.
        edgePanel.backgroundColor = NSColor.black.withAlphaComponent(0.005)

        model.onLayoutChange = { [weak self] in self?.layout() }
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        })
        layout()
    }

    // MARK: Mode

    func toggleMode() { mode = (mode == .docked) ? .hidden : .docked }

    private func modeChanged(from old: Mode) {
        guard old != mode else { return }
        isPeeking = false
        stopPeekTimer()
        // Give Chrome its width back when hiding; take it again when docking (layout() pushes).
        if mode == .hidden {
            var keys = pushed
            if let key = model.currentWindow { keys.insert(key) }
            for key in keys {
                guard let live = model.liveWindow(key), live.state == "normal",
                      let screen = screenFrame(for: live.bounds), CGFloat(live.bounds.left) - width >= screen.minX - 2 else { continue }
                var b = live.bounds
                b.left -= Int(width)
                b.width += Int(width)
                model.setBounds(b, for: key)
            }
            pushed.removeAll()
            lastPush.removeAll()
        } else {
            holdPushWhileSliding()
        }
        layout(animated: true)
    }

    /// Set while the sidebar slides back in. Narrowing Chrome right away made the window jump
    /// before the sidebar was there to cover the gap; instead the sidebar slides in over the
    /// page first, and Chrome makes room underneath it once it has landed.
    @ObservationIgnored private var pushHeld = false
    @ObservationIgnored private var pushHoldToken = 0

    private func holdPushWhileSliding() {
        pushHeld = true
        pushHoldToken += 1
        let token = pushHoldToken
        // Just past the slide-in (0.34 s), so the resize happens behind a fully opaque sidebar.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pushHoldToken == token else { return }
                self.pushHeld = false
                self.layout()
            }
        }
    }

    // MARK: Peek

    private func peek() {
        guard mode == .hidden, !isPeeking, Chrome.isFrontmost else { return }
        isPeeking = true
        outsideTicks = 0
        layout(animated: true)
        stopPeekTimer()
        // A default-mode timer pauses while a context menu is open, so menus don't hide the sidebar.
        peekTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkPeekHover() }
        }
    }

    private func checkPeekHover() {
        guard isPeeking else { stopPeekTimer(); return }
        let inside = panel.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation)
        let editing = panel.isKeyWindow && panel.firstResponder is NSTextView
        if inside || editing || model.isInteracting { outsideTicks = 0; return }
        outsideTicks += 1
        if outsideTicks >= 3 { endPeek() }
    }

    func endPeek() {
        guard isPeeking else { return }
        isPeeking = false
        stopPeekTimer()
        layout(animated: true)
    }

    private func stopPeekTimer() {
        peekTimer?.invalidate()
        peekTimer = nil
    }

    // MARK: Layout

    /// Chrome's window coordinates are top-left based on the primary screen; Cocoa's are bottom-left.
    private func cocoaRect(_ b: LiveBounds) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: CGFloat(b.left), y: primaryHeight - CGFloat(b.top) - CGFloat(b.height),
                      width: CGFloat(b.width), height: CGFloat(b.height))
    }

    private func screenFrame(for b: LiveBounds) -> NSRect? {
        let r = cocoaRect(b)
        let screen = NSScreen.screens.max { $0.frame.intersection(r).area < $1.frame.intersection(r).area }
        return screen?.visibleFrame
    }

    func layout(animated: Bool = false) {
        // BSK_ALWAYS_SHOW=1 keeps the sidebar up without Chrome in front (for screenshots/testing).
        let chromeFront = Chrome.isFrontmost || panel.isKeyWindow || ProcessInfo.processInfo.environment["BSK_ALWAYS_SHOW"] != nil
        guard chromeFront, let key = model.currentWindow, let live = model.liveWindow(key), live.state != "minimized" else {
            hide(panel); hide(edgePanel)
            layoutSecondary(current: nil, primary: nil)
            if isPeeking { isPeeking = false; stopPeekTimer() }
            return
        }
        let win = cocoaRect(live.bounds)
        let fullscreen = live.state == "fullscreen"

        // Edge trigger: only in hidden mode, on the window's left edge.
        if mode == .hidden && !isPeeking {
            edgePanel.setFrame(NSRect(x: win.minX, y: win.minY, width: 4, height: win.height), display: false)
            edgePanel.orderFront(nil)
        } else {
            hide(edgePanel)
        }

        var primary: NSRect?
        switch (mode, isPeeking) {
        case (.docked, _) where !fullscreen:
            // Sit just left of the window; push the window right if the sidebar's spot is taken.
            let frame = dockedFrame(key: key, live: live, others: visibleWindows())
            primary = frame
            show(frame, animated: animated, slide: true)
        case (.docked, _), (.hidden, true):
            // Overlay inside the window's left edge (peek, or a full-screen window).
            let frame = NSRect(x: win.minX, y: win.minY, width: width, height: win.height)
            primary = frame
            show(frame, animated: animated, slide: mode == .hidden)
        case (.hidden, false):
            hide(panel, animated: animated)
        }
        layoutSecondary(current: mode == .docked && !fullscreen ? key : nil, primary: primary)
    }

    /// Normal Chrome windows across profiles, in Cocoa coordinates.
    private func visibleWindows() -> [(key: WindowKey, live: LiveWindow, rect: NSRect)] {
        model.bridge.profiles.flatMap { profile, lp in
            lp.windows.filter { $0.state == "normal" || $0.state == "maximized" }
                .map { (WindowKey(profile: profile, windowId: $0.id), $0, cocoaRect($0.bounds)) }
        }
    }

    /// The leftmost x a docked sidebar beside `win` may use: the screen edge, or the right edge of
    /// a Chrome window tiled directly to its left (side-by-side windows each keep their sidebar).
    private func leftLimit(for key: WindowKey, win: NSRect, others: [(key: WindowKey, live: LiveWindow, rect: NSRect)]) -> CGFloat {
        var limit = screenFrame(forCocoa: win)?.minX ?? win.minX - width
        for o in others where o.key != key {
            let overlap = min(o.rect.maxY, win.maxY) - max(o.rect.minY, win.minY)
            guard overlap > win.height * 0.5 else { continue }
            if o.rect.maxX <= win.minX + 2, o.rect.maxX > win.minX - width - 2 { limit = max(limit, o.rect.maxX) }
        }
        return limit
    }

    /// Where a window's docked sidebar goes, narrowing the window when the slot is taken.
    private func dockedFrame(key: WindowKey, live: LiveWindow, others: [(key: WindowKey, live: LiveWindow, rect: NSRect)], push: Bool = true) -> NSRect {
        let win = cocoaRect(live.bounds)
        let limit = leftLimit(for: key, win: win, others: others)
        guard win.minX - width < limit - 1 else {
            return NSRect(x: win.minX - width, y: win.minY, width: width, height: win.height)
        }
        if push && !pushHeld {
            var b = live.bounds
            let shift = Int((limit + width - win.minX).rounded(.up))
            b.left += shift
            b.width = max(400, b.width - shift)
            if lastPush[key] != b {
                lastPush[key] = b
                pushed.insert(key)
                model.setBounds(b, for: key)
            }
        }
        return NSRect(x: limit, y: win.minY, width: width, height: win.height)
    }

    /// A sidebar beside each other visible Chrome window. They show that window's space and tabs;
    /// clicking one brings its window forward, where the sidebar becomes the live one.
    private func layoutSecondary(current: WindowKey?, primary: NSRect?) {
        guard let current, showOnAllWindows, let makeSecondary else {
            secondary.forEach { fadeOut($0.value, key: $0.key) }
            return
        }
        let windows = visibleWindows()
        let stack = onScreenWindows()
        var taken: [NSRect] = primary.map { [$0] } ?? []
        var shown = Set<WindowKey>()

        for w in windows where w.key != current {
            // Only windows actually on screen (not on another Space), front to back.
            guard let z = stack.firstIndex(where: { $0.isChrome && $0.rect.isClose(to: w.rect) }) else { continue }
            let frame = dockedFrame(key: w.key, live: w.live, others: windows, push: false)
            let probe = frame.insetBy(dx: 2, dy: 2)
            // Never cover another Chrome window, anything in front of this one, or another sidebar.
            let blocked = windows.contains { $0.key != w.key && $0.rect.intersects(probe) }
                || stack[..<z].contains { $0.rect.intersects(probe) }
                || taken.contains { $0.intersects(probe) }
            guard !blocked else { continue }
            _ = dockedFrame(key: w.key, live: w.live, others: windows)   // make room if needed
            taken.append(frame)
            shown.insert(w.key)
            let p = secondary[w.key] ?? {
                let p = FloatingPanel()
                p.contentView = makeSecondary(w.key)
                secondary[w.key] = p
                return p
            }()
            if p.frame != frame { p.setFrame(frame, display: true) }
            if !p.isVisible || fading.contains(w.key) {
                fading.remove(w.key)
                if !p.isVisible { p.alphaValue = 0; p.orderFront(nil) }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    p.animator().alphaValue = 1
                }
            }
        }
        for (k, p) in secondary where !shown.contains(k) {
            if windows.contains(where: { $0.key == k }) {
                fadeOut(p, key: k)
            } else {
                // The window closed: drop its panel.
                p.orderOut(nil)
                fading.remove(k)
                secondary[k] = nil
            }
        }
    }

    /// Secondary panels fading out, so a layout pass that wants one back can cancel the fade.
    @ObservationIgnored private var fading: Set<WindowKey> = []

    /// Fades a secondary sidebar out on the same curve as the main one, instead of cutting it,
    /// so hiding with several windows open reads as one motion rather than a flicker.
    private func fadeOut(_ p: NSPanel, key: WindowKey) {
        guard p.isVisible, !fading.contains(key) else { return }
        fading.insert(key)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = Curve.hide
            p.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                guard self.fading.remove(key) != nil else { return }   // shown again mid-fade
                p.orderOut(nil)
                p.alphaValue = 1
            }
        })
    }

    /// Other apps' (and Chrome's) on-screen windows, front to back, in Cocoa coordinates.
    private func onScreenWindows() -> [(rect: NSRect, isChrome: Bool)] {
        let me = ProcessInfo.processInfo.processIdentifier
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: dict), r.width > 80, r.height > 80 else { return nil }
            let rect = NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
            return (rect, (w[kCGWindowOwnerName as String] as? String) == "Google Chrome")
        }
    }

    private func screenFrame(forCocoa r: NSRect) -> NSRect? {
        NSScreen.screens.max { $0.frame.intersection(r).area < $1.frame.intersection(r).area }?.visibleFrame
    }

    // MARK: Show and hide

    /// Set while the panel slides, so layout passes triggered by Chrome's own window updates
    /// mid-slide retarget the motion instead of cutting it short.
    @ObservationIgnored private var sliding: Slide?
    private enum Slide { case showing(NSRect), hiding }

    private enum Curve {
        /// Fast start, long soft landing (ease-out expo).
        static let show = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        /// Gentle start, accelerating exit.
        static let hide = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.7, 0.2)
        static let retarget = CAMediaTimingFunction(controlPoints: 0.25, 0.1, 0.25, 1)
    }

    private func show(_ frame: NSRect, animated: Bool, slide: Bool = false) {
        let hidden = !panel.isVisible || panel.alphaValue < 0.99
        if animated && slide && (hidden || isHiding) {
            sliding = .showing(frame)
            if !panel.isVisible {
                panel.setFrame(frame.offsetBy(dx: -frame.width * 0.45, dy: 0), display: false)
                panel.alphaValue = 0
                panel.orderFront(nil)
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.34
                ctx.timingFunction = Curve.show
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }, completionHandler: {
                MainActor.assumeIsolated { if case .showing = self.sliding { self.sliding = nil } }
            })
            return
        }
        if case .showing(let target) = sliding {
            // Still sliding in: glide to the new spot rather than jumping.
            if target != frame {
                sliding = .showing(frame)
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    ctx.timingFunction = Curve.retarget
                    panel.animator().setFrame(frame, display: true)
                }
            }
            return
        }
        if isHiding { return }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.alphaValue = 1
        if !panel.isVisible { panel.orderFront(nil) }
    }

    private var isHiding: Bool { if case .hiding = sliding { return true } else { return false } }

    private func hide(_ p: NSPanel, animated: Bool = false, slideTo: NSRect? = nil) {
        guard p.isVisible else { return }
        guard p === panel else { p.orderOut(nil); return }
        if isHiding { return }
        guard animated else {
            sliding = nil
            p.orderOut(nil)
            p.alphaValue = 1
            return
        }
        sliding = .hiding
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.26
            ctx.timingFunction = Curve.hide
            p.animator().setFrame(p.frame.offsetBy(dx: -p.frame.width * 0.45, dy: 0), display: true)
            p.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                guard self.isHiding else { return }   // a show took over mid-slide
                self.sliding = nil
                if !self.isVisible { p.orderOut(nil) }
                p.alphaValue = 1
            }
        })
    }
}

private extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
    func isClose(to o: NSRect, tolerance: CGFloat = 4) -> Bool {
        abs(minX - o.minX) <= tolerance && abs(minY - o.minY) <= tolerance
            && abs(width - o.width) <= tolerance && abs(height - o.height) <= tolerance
    }
}
