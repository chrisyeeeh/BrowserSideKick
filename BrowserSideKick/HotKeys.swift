import AppKit
import Carbon.HIToolbox

/// System hotkeys via Carbon's RegisterEventHotKey: no Accessibility permission needed.
/// A registered hotkey is consumed before Chrome sees it, so the Arc-style shortcuts are only
/// registered while Chrome is the frontmost app (see `ShortcutManager`).
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var nextID: UInt32 = 1

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            MainActor.assumeIsolated { HotKeyCenter.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Registers a hotkey; returns its id for `unregister`.
    @discardableResult
    func register(keyCode: Int, modifiers: Int, handler: @escaping () -> Void) -> UInt32? {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: OSType(0x4253_4B21), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        handlers[id] = handler
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers[id] = nil
    }
}

/// Arc-style shortcuts, active only while Chrome is frontmost. Each can be turned off in Settings
/// so Chrome's own shortcut comes back.
final class ShortcutManager {
    struct Shortcut: Identifiable {
        let id: String
        let title: String
        let keys: String
        let defaultOn: Bool
        let bindings: [(keyCode: Int, modifiers: Int, action: () -> Void)]
    }

    private(set) var shortcuts: [Shortcut] = []
    private var registered: [UInt32] = []
    private var observer: NSObjectProtocol?

    init(model: AppModel, sidebar: SidebarController, commandBar: CommandBarController) {
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        shortcuts = [
            Shortcut(id: "commandBar", title: "New tab with command bar", keys: "⌘T", defaultOn: true,
                     bindings: [(kVK_ANSI_T, cmdKey, { commandBar.toggle(newTab: true) })]),
            Shortcut(id: "commandBarCurrent", title: "Command bar for the current tab", keys: "⌘L", defaultOn: false,
                     bindings: [(kVK_ANSI_L, cmdKey, { commandBar.toggle(newTab: false) })]),
            Shortcut(id: "toggleSidebar", title: "Hide / show sidebar", keys: "⌘S", defaultOn: true,
                     bindings: [(kVK_ANSI_S, cmdKey, { sidebar.toggleMode() })]),
            Shortcut(id: "pinTab", title: "Save current tab to space", keys: "⌘D", defaultOn: true,
                     bindings: [(kVK_ANSI_D, cmdKey, { model.pinActiveTab() })]),
            Shortcut(id: "copyURL", title: "Copy current URL", keys: "⇧⌘C", defaultOn: true,
                     bindings: [(kVK_ANSI_C, cmdKey | shiftKey, { model.copyActiveURL() })]),
            Shortcut(id: "switchSpace", title: "Switch to space 1–9", keys: "⌃1 … ⌃9", defaultOn: true,
                     bindings: digits.enumerated().map { i, key in (key, controlKey, { model.switchTo(spaceAt: i) }) }),
        ]
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func isEnabled(_ s: Shortcut) -> Bool {
        UserDefaults.standard.object(forKey: "shortcut.\(s.id)") as? Bool ?? s.defaultOn
    }

    func setEnabled(_ s: Shortcut, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: "shortcut.\(s.id)")
        refresh(force: true)
    }

    /// Registers the shortcuts while Chrome is frontmost, releases them otherwise.
    func refresh(force: Bool = false) {
        let want = Chrome.isFrontmost
        if force || !want { registered.forEach(HotKeyCenter.shared.unregister); registered = [] }
        guard want, registered.isEmpty else { return }
        for s in shortcuts where isEnabled(s) {
            for b in s.bindings {
                if let id = HotKeyCenter.shared.register(keyCode: b.keyCode, modifiers: b.modifiers, handler: b.action) {
                    registered.append(id)
                }
            }
        }
    }
}
