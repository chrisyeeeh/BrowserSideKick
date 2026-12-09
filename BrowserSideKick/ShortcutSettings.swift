import AppKit
import SwiftUI

struct ShortcutSettings: View {
    @Environment(ShortcutManager.self) private var shortcuts

    private let groups: [(String, [ShortcutManager.Action])] = [
        ("Sidebar and command bar", [.toggleSidebar, .commandBar, .commandBarCurrent]),
        ("Spaces", [.nextSpace, .previousSpace, .switchSpace]),
        ("Tabs", [.pinTab, .copyURL]),
    ]

    var body: some View {
        Form {
            PaneHero(symbol: "command", color: .indigo, title: "Shortcuts",
                     subtitle: "These work only while Chrome is in front. Click a shortcut to change it, or clear it to give the keys back to Chrome.")
            ForEach(groups, id: \.0) { title, actions in
                Section(title) {
                    ForEach(actions) { a in
                        LabeledContent {
                            ShortcutRecorder(action: a)
                        } label: {
                            Text(a.title)
                            if let d = a.detail { Text(d) }
                        }
                    }
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") { shortcuts.resetToDefaults() }
                }
            }
        }
    }
}

/// Click to record a new key combination; Esc cancels, Delete clears.
struct ShortcutRecorder: View {
    @Environment(ShortcutManager.self) private var shortcuts
    let action: ShortcutManager.Action
    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        HStack(spacing: 6) {
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange).transition(.opacity)
            }
            Button(action: toggle) {
                Text(label)
                    .font(.system(.body, design: .rounded).weight(.medium))
                    .foregroundStyle(recording ? Color.accentColor : (shortcuts.combo(action) == nil ? .secondary : .primary))
                    .frame(minWidth: 96)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(recording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(recording ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .help(recording ? "Press the new shortcut. Esc cancels, Delete turns it off." : "Click to change")

            Button {
                stop()
                shortcuts.set(action, shortcuts.combo(action) == nil ? action.defaultCombo : nil)
            } label: {
                Image(systemName: shortcuts.combo(action) == nil ? "arrow.uturn.backward.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help(shortcuts.combo(action) == nil ? "Turn back on with the default shortcut" : "Turn off")
        }
        .animation(.default, value: message)
        .onDisappear(perform: stop)
    }

    private var label: String {
        if recording { return action.modifiersOnly ? "Type ⌃/⌥/⌘ + 1" : "Type shortcut…" }
        return shortcuts.display(action) ?? "Off"
    }

    private func toggle() { recording ? stop() : start() }

    private func start() {
        message = nil
        recording = true
        shortcuts.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { shortcuts.isRecording = false }
        recording = false
    }

    private func handle(_ event: NSEvent) {
        let plain = event.modifierFlags.intersection(KeyCombo.modifierMask).isEmpty
        if plain, event.keyCode == 53 { stop(); return }                       // Esc
        if plain, event.keyCode == 51 || event.keyCode == 117 { stop(); shortcuts.set(action, nil); return } // Delete
        guard var combo = KeyCombo(event: event) else {
            message = "Include ⌘, ⌃ or ⌥"
            return
        }
        if action.modifiersOnly {
            combo = KeyCombo(keyCode: action.defaultCombo.keyCode, modifiers: combo.flags, key: "1")
        }
        if let other = shortcuts.conflict(for: combo, excluding: action) {
            message = "Used by “\(other.title)”"
            return
        }
        message = nil
        stop()
        shortcuts.set(action, combo)
    }
}
