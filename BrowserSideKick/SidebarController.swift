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
    private(set) var isPeeking = false
    var isVisible: Bool { mode == .docked || isPeeking }

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let panel = FloatingPanel()
    @ObservationIgnored private let edgePanel = FloatingPanel()
    @ObservationIgnored private var peekTimer: Timer?
    @ObservationIgnored private var outsideTicks = 0
    @ObservationIgnored private var lastPush: (WindowKey, LiveBounds)?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(model: AppModel) {
        self.model = model
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: "sidebarMode") ?? "") ?? .docked
        let w = UserDefaults.standard.double(forKey: "sidebarWidth")
        width = w > 0 ? CGFloat(w) : 260
    }

    func install<Content: View>(content: Content) {
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        panel.contentView = host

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
        if mode == .hidden, let key = model.currentWindow, let live = model.liveWindow(key), live.state == "normal",
           let screen = screenFrame(for: live.bounds), CGFloat(live.bounds.left) - width >= screen.minX - 2 {
            var b = live.bounds
            b.left -= Int(width)
            b.width += Int(width)
            model.setBounds(b, for: key)
        }
        layout()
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

        switch (mode, isPeeking) {
        case (.docked, _) where !fullscreen:
            // Sit just left of the window; push the window right if it covers the sidebar's spot.
            if let screen = screenFrame(for: live.bounds), win.minX - width < screen.minX - 1 {
                let target = screen.minX + width
                var b = live.bounds
                let shift = Int(target - win.minX)
                b.left += shift
                b.width = max(400, b.width - shift)
                if lastPush?.0 != key || lastPush?.1 != b {
                    lastPush = (key, b)
                    model.setBounds(b, for: key)
                }
                show(NSRect(x: screen.minX, y: win.minY, width: width, height: win.height), animated: animated, slide: true)
            } else {
                show(NSRect(x: win.minX - width, y: win.minY, width: width, height: win.height), animated: animated, slide: true)
            }
        case (.docked, _), (.hidden, true):
            // Overlay inside the window's left edge (peek, or a full-screen window).
            show(NSRect(x: win.minX, y: win.minY, width: width, height: win.height), animated: animated, slide: mode == .hidden)
        case (.hidden, false):
            hide(panel, animated: animated, slideTo: NSRect(x: win.minX - width, y: win.minY, width: width, height: win.height))
        }
    }

    private func show(_ frame: NSRect, animated: Bool, slide: Bool = false) {
        if animated && slide && !panel.isVisible {
            panel.setFrame(frame.offsetBy(dx: -frame.width * 0.35, dy: 0), display: false)
            panel.alphaValue = 0
            panel.orderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                // Quick start, long soft landing (ease-out quint).
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
                ctx.allowsImplicitAnimation = true
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        } else {
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            panel.alphaValue = 1
            if !panel.isVisible { panel.orderFront(nil) }
        }
    }

    private func hide(_ p: NSPanel, animated: Bool = false, slideTo: NSRect? = nil) {
        guard p.isVisible else { return }
        if animated, let slideTo {
            NSAnimationContext.runAnimationGroup({ ctx in
                // Gentle start, quick exit (ease-in cubic).
                ctx.duration = 0.17
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0, 0.67, 0)
                p.animator().setFrame(slideTo.offsetBy(dx: slideTo.width * 0.6, dy: 0), display: true)
                p.animator().alphaValue = 0
            }, completionHandler: {
                MainActor.assumeIsolated {
                    if !self.isVisible { p.orderOut(nil) }
                    p.alphaValue = 1
                }
            })
        } else {
            p.orderOut(nil)
        }
    }
}

private extension NSRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
