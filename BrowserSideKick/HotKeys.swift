import AppKit
import Carbon.HIToolbox
import SwiftUI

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
    func register(_ combo: KeyCombo, handler: @escaping () -> Void) -> UInt32? {
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(combo.keyCode), combo.carbonModifiers, EventHotKeyID(signature: OSType(0x4253_4B21), id: id),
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

// MARK: - Key combos

/// A key plus modifiers. `key` is what the key types (for display and menu key equivalents).
nonisolated struct KeyCombo: Codable, Hashable {
    var keyCode: Int
    /// NSEvent.ModifierFlags raw value, limited to ⌃⌥⇧⌘.
    var modifiers: UInt
    var key: String

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        if flags.contains(.shift) { m |= shiftKey }
        return UInt32(m)
    }

    var modifierSymbols: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option) { s += "⌥" }
        if flags.contains(.shift) { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s
    }

    var keySymbol: String {
        switch keyCode {
        case kVK_LeftArrow: "←"
        case kVK_RightArrow: "→"
        case kVK_UpArrow: "↑"
        case kVK_DownArrow: "↓"
        case kVK_Space: "Space"
        case kVK_Return: "↩"
        case kVK_Tab: "⇥"
        case kVK_Delete: "⌫"
        case kVK_Escape: "⎋"
        default: key.uppercased()
        }
    }

    var display: String { modifierSymbols + keySymbol }

    /// For showing the combo next to a menu item.
    var keyEquivalent: KeyEquivalent? {
        switch keyCode {
        case kVK_LeftArrow: .leftArrow
        case kVK_RightArrow: .rightArrow
        case kVK_UpArrow: .upArrow
        case kVK_DownArrow: .downArrow
        case kVK_Space: .space
        case kVK_Return: .return
        case kVK_Tab: .tab
        default: key.lowercased().first.map { KeyEquivalent($0) }
        }
    }

    var eventModifiers: SwiftUI.EventModifiers {
        var m: SwiftUI.EventModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.shift) { m.insert(.shift) }
        return m
    }

    static let modifierMask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.modifierMask).rawValue
        self.key = key
    }

    /// A combo from a key press, or nil if it isn't usable as a global shortcut.
    init?(event: NSEvent) {
        let mods = event.modifierFlags.intersection(Self.modifierMask)
        // Needs ⌘, ⌃ or ⌥ (⇧ alone would steal typing).
        guard !mods.intersection([.command, .control, .option]).isEmpty else { return nil }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        self.init(keyCode: Int(event.keyCode), modifiers: mods, key: key)
    }
}

// MARK: - Shortcuts

/// Arc-style shortcuts, active only while Chrome is frontmost. Each can be rebound or turned
/// off in Settings, which gives the key back to Chrome.
@Observable
final class ShortcutManager {
    enum Action: String, CaseIterable, Identifiable {
        case commandBar, commandBarCurrent, toggleSidebar, nextSpace, previousSpace, pinTab, copyURL, switchSpace
        var id: String { rawValue }

        var title: String {
            switch self {
            case .commandBar: "New tab with command bar"
            case .commandBarCurrent: "Command bar for the current tab"
            case .toggleSidebar: "Hide or keep sidebar open"
            case .nextSpace: "Next space"
            case .previousSpace: "Previous space"
            case .pinTab: "Save current tab to space"
            case .copyURL: "Copy current URL"
            case .switchSpace: "Go to space 1–9"
            }
        }

        var detail: String? {
            switch self {
            case .commandBar: "Type a keyword like drive or conf, then Tab, to search that site."
            case .toggleSidebar: "When hidden, move the pointer to the window's left edge to peek."
            case .switchSpace: "Hold these modifiers and press a number."
            default: nil
            }
        }

        var defaultCombo: KeyCombo {
            switch self {
            case .commandBar: KeyCombo(keyCode: kVK_ANSI_T, modifiers: .command, key: "t")
            case .commandBarCurrent: KeyCombo(keyCode: kVK_ANSI_L, modifiers: .command, key: "l")
            case .toggleSidebar: KeyCombo(keyCode: kVK_ANSI_S, modifiers: .command, key: "s")
            case .nextSpace: KeyCombo(keyCode: kVK_RightArrow, modifiers: [.control, .command], key: "")
            case .previousSpace: KeyCombo(keyCode: kVK_LeftArrow, modifiers: [.control, .command], key: "")
            case .pinTab: KeyCombo(keyCode: kVK_ANSI_D, modifiers: .command, key: "d")
            case .copyURL: KeyCombo(keyCode: kVK_ANSI_C, modifiers: [.command, .shift], key: "c")
            case .switchSpace: KeyCombo(keyCode: kVK_ANSI_1, modifiers: .control, key: "1")
            }
        }

        var defaultOn: Bool { self != .commandBarCurrent }
        /// Only the modifiers are recorded; the keys are 1–9.
        var modifiersOnly: Bool { self == .switchSpace }
    }

    /// Current binding per action; nil means turned off.
    private(set) var combos: [Action: KeyCombo] = [:]
    /// Set while the Settings recorder listens for keys, so nothing fires meanwhile.
    var isRecording = false { didSet { refresh(force: true) } }

    @ObservationIgnored private var registered: [UInt32] = []
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private let handlers: [Action: (Int) -> Void]

    init(model: AppModel, sidebar: SidebarController, commandBar: CommandBarController) {
        handlers = [
            .commandBar: { _ in commandBar.toggle(newTab: true) },
            .commandBarCurrent: { _ in commandBar.toggle(newTab: false) },
            .toggleSidebar: { _ in sidebar.toggleMode() },
            .nextSpace: { _ in model.cycleSpace(by: 1) },
            .previousSpace: { _ in model.cycleSpace(by: -1) },
            .pinTab: { _ in model.pinActiveTab() },
            .copyURL: { _ in model.copyActiveURL() },
            .switchSpace: { i in model.switchTo(spaceAt: i) },
        ]
        for a in Action.allCases { combos[a] = Self.load(a) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func combo(_ a: Action) -> KeyCombo? { combos[a] }

    /// The label shown for an action, e.g. "⌘T" or "⌃1 … ⌃9".
    func display(_ a: Action) -> String? {
        guard let c = combos[a] else { return nil }
        return a.modifiersOnly ? "\(c.modifierSymbols)1 … \(c.modifierSymbols)9" : c.display
    }

    static let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    /// The keys an action actually takes (the 1–9 row for modifier-only actions).
    private func keys(_ a: Action, _ c: KeyCombo) -> Set<[Int]> {
        a.modifiersOnly ? Set(Self.digitKeys.map { [$0, Int(c.modifiers)] }) : [[c.keyCode, Int(c.modifiers)]]
    }

    /// Another action already using `combo`, if any.
    func conflict(for combo: KeyCombo, excluding a: Action) -> Action? {
        let mine = keys(a, combo)
        return combos.first { other, c in other != a && !keys(other, c).isDisjoint(with: mine) }?.key
    }

    func set(_ a: Action, _ combo: KeyCombo?) {
        combos[a] = combo
        let d = UserDefaults.standard
        d.set(combo != nil, forKey: "shortcut.\(a.rawValue)")
        if let combo, let data = try? JSONEncoder().encode(combo) {
            d.set(data, forKey: "shortcut.\(a.rawValue).combo")
        }
        refresh(force: true)
    }

    func resetToDefaults() {
        for a in Action.allCases {
            UserDefaults.standard.removeObject(forKey: "shortcut.\(a.rawValue)")
            UserDefaults.standard.removeObject(forKey: "shortcut.\(a.rawValue).combo")
            combos[a] = Self.load(a)
        }
        refresh(force: true)
    }

    private static func load(_ a: Action) -> KeyCombo? {
        #if DEBUG
        if Demo.isOn { return a.defaultOn ? a.defaultCombo : nil }   // screenshots show the defaults
        #endif
        let d = UserDefaults.standard
        guard d.object(forKey: "shortcut.\(a.rawValue)") as? Bool ?? a.defaultOn else { return nil }
        if let data = d.data(forKey: "shortcut.\(a.rawValue).combo"),
           let c = try? JSONDecoder().decode(KeyCombo.self, from: data) { return c }
        return a.defaultCombo
    }

    /// Registers the shortcuts while Chrome is frontmost, releases them otherwise.
    func refresh(force: Bool = false) {
        let want = Chrome.isFrontmost && !isRecording
        if force || !want { registered.forEach(HotKeyCenter.shared.unregister); registered = [] }
        guard want, registered.isEmpty else { return }
        for (a, combo) in combos {
            guard let handler = handlers[a] else { continue }
            if a.modifiersOnly {
                for (i, code) in Self.digitKeys.enumerated() {
                    let c = KeyCombo(keyCode: code, modifiers: combo.flags, key: "\(i + 1)")
                    if let id = HotKeyCenter.shared.register(c, handler: { handler(i) }) { registered.append(id) }
                }
            } else if let id = HotKeyCenter.shared.register(combo, handler: { handler(0) }) {
                registered.append(id)
            }
        }
    }
}

extension View {
    /// Shows a shortcut next to a menu item (display only when Chrome isn't in front).
    @ViewBuilder
    func menuShortcut(_ combo: KeyCombo?) -> some View {
        if let combo, let k = combo.keyEquivalent {
            keyboardShortcut(k, modifiers: combo.eventModifiers)
        } else {
            self
        }
    }
}
