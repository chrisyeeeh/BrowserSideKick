import AppKit
import SwiftUI

/// A curated space color: muted enough to sit behind text, with a tuned partner for Dark Mode.
nonisolated struct ThemeSwatch: Hashable, Identifiable {
    let name: String
    let light: String
    let dark: String
    var id: String { light }

    static let palette: [ThemeSwatch] = [
        ThemeSwatch(name: "Graphite", light: "#6E7681", dark: "#8B949E"),
        ThemeSwatch(name: "Slate", light: "#5C6F8A", dark: "#7D93B2"),
        ThemeSwatch(name: "Midnight", light: "#34406A", dark: "#5A6AA0"),
        ThemeSwatch(name: "Iris", light: "#5F66B5", dark: "#868DDB"),
        ThemeSwatch(name: "Plum", light: "#7E5C93", dark: "#A381B8"),
        ThemeSwatch(name: "Rose", light: "#B85C76", dark: "#D67F98"),
        ThemeSwatch(name: "Terracotta", light: "#B4604A", dark: "#D27E66"),
        ThemeSwatch(name: "Apricot", light: "#D08A5C", dark: "#E6A57A"),
        ThemeSwatch(name: "Sand", light: "#B59A6A", dark: "#CFB68A"),
        ThemeSwatch(name: "Sage", light: "#6E8B6B", dark: "#93B08F"),
        ThemeSwatch(name: "Lagoon", light: "#2F8F83", dark: "#4FB3A5"),
        ThemeSwatch(name: "Ocean", light: "#2D7A9A", dark: "#4BA3C7"),
    ]

    static func matching(_ hex: String?) -> ThemeSwatch? {
        guard let hex else { return nil }
        return palette.first { $0.light.caseInsensitiveCompare(hex) == .orderedSame || $0.dark.caseInsensitiveCompare(hex) == .orderedSame }
    }
}

extension Space {
    /// The space's color for the current appearance, if it has one.
    func tintHex(for scheme: ColorScheme) -> String? {
        guard let light = colorHex else { return nil }
        guard scheme == .dark else { return light }
        if let dark = colorHexDark { return dark }
        return ThemeSwatch.matching(light)?.dark ?? light
    }

    var tintStrength: Double { colorStrength ?? 1 }
}

extension Color {
    /// "#RRGGBB" in sRGB.
    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .gray
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

// MARK: - Background

/// The sidebar's backdrop: system material, washed with the space's color.
struct SpaceBackground: View {
    let space: Space?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            VisualEffect()
            if let space, let hex = space.tintHex(for: scheme), let c = Color(hex: hex) {
                SpaceWash(color: c, strength: space.tintStrength, dark: scheme == .dark)
            }
        }
    }
}

/// A soft, layered wash: stronger at the top, a quiet glow in the corner, fading downward.
struct SpaceWash: View {
    let color: Color
    let strength: Double
    let dark: Bool

    var body: some View {
        let k = strength * (dark ? 0.85 : 1)
        ZStack {
            LinearGradient(stops: [
                .init(color: color.opacity(0.42 * k), location: 0),
                .init(color: color.opacity(0.24 * k), location: 0.45),
                .init(color: color.opacity(0.14 * k), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [color.opacity(0.28 * k), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
                .blendMode(dark ? .plusLighter : .normal)
                .opacity(0.8)
        }
    }
}

// MARK: - Picker

/// Choose a space's color (with an optional separate Dark Mode color) and intensity.
/// In the sidebar it also carries a sidebar-width slider.
struct SpaceThemePicker: View {
    @Environment(AppModel.self) private var model
    let spaceID: UUID
    var sidebar: SidebarController? = nil

    private var space: Space? { model.store.space(spaceID) }

    var body: some View {
        if let space {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(space.emoji)  \(space.name)").font(.headline).lineLimit(1)
                    Spacer()
                    ThemePreview(space: space, scheme: .light)
                    ThemePreview(space: space, scheme: .dark)
                }

                SwatchGrid(selected: space.colorHex, custom: true, isDark: false) { hex in
                    update { s in
                        s.colorHex = hex
                        if !(s.customDark ?? false) { s.colorHexDark = nil }
                    }
                }

                Toggle(isOn: Binding(get: { space.customDark ?? false }, set: { on in
                    update { s in
                        s.customDark = on
                        s.colorHexDark = on ? s.tintHex(for: .dark) : nil
                    }
                })) {
                    Text("Different color in Dark Mode")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(space.colorHex == nil)

                if space.customDark ?? false, space.colorHex != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Dark Mode", systemImage: "moon.fill").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        SwatchGrid(selected: space.colorHexDark, custom: true, isDark: true, allowsNone: false) { hex in
                            update { $0.colorHexDark = hex }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Intensity").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(space.tintStrength * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                    }
                    Slider(value: Binding(get: { space.tintStrength }, set: { v in update { $0.colorStrength = v } }), in: 0.4...1.6)
                        .controlSize(.small)
                }
                .disabled(space.colorHex == nil)

                if let sidebar {
                    Divider()
                    SidebarWidthControl(sidebar: sidebar)
                }
            }
            .padding(16)
            .frame(width: 300)
            .animation(Motion.rows, value: space.customDark)
        }
    }

    private func update(_ change: (inout Space) -> Void) {
        withAnimation(Motion.space) { model.store.updateSpace(spaceID, change) }
    }
}

struct SidebarWidthControl: View {
    @Bindable var sidebar: SidebarController

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Sidebar width").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(sidebar.width)) pt").font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
            }
            HStack(spacing: 8) {
                Image(systemName: "sidebar.left").font(.caption).foregroundStyle(.tertiary)
                Slider(value: $sidebar.width, in: SidebarController.widthRange).controlSize(.small)
                Image(systemName: "sidebar.left").font(.body).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct ThemePreview: View {
    let space: Space
    let scheme: ColorScheme

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(scheme == .dark ? Color(white: 0.16) : Color(white: 0.95))
            .overlay {
                if let hex = space.tintHex(for: scheme), let c = Color(hex: hex) {
                    SpaceWash(color: c, strength: space.tintStrength, dark: scheme == .dark)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .overlay { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: scheme == .dark ? "moon.fill" : "sun.max.fill")
                    .font(.system(size: 7))
                    .foregroundStyle(scheme == .dark ? Color.white.opacity(0.7) : Color.black.opacity(0.45))
                    .padding(3)
            }
            .frame(width: 34, height: 24)
            .help(scheme == .dark ? "Dark Mode" : "Light Mode")
    }
}

private struct SwatchGrid: View {
    let selected: String?
    let custom: Bool
    let isDark: Bool
    var allowsNone = true
    let onPick: (String?) -> Void

    private var isCustomSelected: Bool {
        guard let selected else { return false }
        return ThemeSwatch.matching(selected) == nil
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 10), count: 7), alignment: .leading, spacing: 10) {
            if allowsNone {
                Button { onPick(nil) } label: {
                    Circle()
                        .strokeBorder(.secondary.opacity(0.5), lineWidth: 1)
                        .overlay { Rectangle().fill(.secondary.opacity(0.6)).frame(width: 1, height: 22).rotationEffect(.degrees(45)) }
                        .clipShape(Circle())
                        .ring(selected == nil)
                }
                .buttonStyle(.plain)
                .help("No color")
            }
            ForEach(ThemeSwatch.palette) { s in
                let hex = isDark ? s.dark : s.light
                Button { onPick(hex) } label: {
                    Circle()
                        .fill(LinearGradient(colors: [Color(hex: hex)!.opacity(0.85), Color(hex: hex)!], startPoint: .top, endPoint: .bottom))
                        .overlay { Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5) }
                        .shadow(color: Color(hex: hex)!.opacity(0.35), radius: 2, y: 1)
                        .ring(ThemeSwatch.matching(selected) == s)
                }
                .buttonStyle(.plain)
                .help(s.name)
            }
            if custom {
                Button { ColorPanelBridge.shared.open(initial: selected) { onPick($0) } } label: {
                    Circle()
                        .fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                        .overlay {
                            Circle().fill(isCustomSelected ? (selected.flatMap(Color.init(hex:)) ?? .clear) : .white.opacity(0.0))
                                .padding(5)
                        }
                        .overlay { Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.5) }
                        .ring(isCustomSelected)
                }
                .buttonStyle(.plain)
                .help("Custom color…")
            }
        }
        .frame(width: 26 * 7 + 10 * 6, alignment: .leading)
    }
}

private extension View {
    func ring(_ on: Bool) -> some View {
        frame(width: 22, height: 22)
            .padding(2)
            .overlay { Circle().strokeBorder(Color.accentColor, lineWidth: on ? 2 : 0) }
            .animation(Motion.hover, value: on)
    }
}

/// Opens the system color panel and reports picks as hex.
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()
    private var onPick: ((String) -> Void)?

    func open(initial: String?, onPick: @escaping (String) -> Void) {
        self.onPick = onPick
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        if let initial, let c = Color(hex: initial) { panel.color = NSColor(c) }
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        panel.level = .floating
        panel.orderFrontRegardless()
    }

    @objc private func changed(_ sender: NSColorPanel) {
        onPick?(Color(nsColor: sender.color).hexString)
    }
}
