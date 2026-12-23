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

// MARK: - Look

/// Typefaces a space's sidebar can use.
nonisolated enum SpaceFont: String, CaseIterable, Identifiable {
    case system, rounded, serif, monospaced
    var id: String { rawValue }
    var name: String { self == .monospaced ? "Mono" : rawValue.capitalized }
    var design: Font.Design {
        switch self {
        case .system: .default
        case .rounded: .rounded
        case .serif: .serif
        case .monospaced: .monospaced
        }
    }
}

extension Space {
    static let strengthRange: ClosedRange<Double> = 0.4...3

    var gradient: Double { min(1, max(0, gradientAmount ?? 1)) }
    var texture: Double { min(1, max(0, textureAmount ?? 0)) }
    var font: SpaceFont { fontStyle.flatMap(SpaceFont.init) ?? .system }

    /// The scheme the sidebar's text and controls draw in: the user's choice, or white text once the
    /// background gets dark (and black text once it gets light), whatever the system appearance.
    func contentScheme(for scheme: ColorScheme) -> ColorScheme {
        switch textTone {
        case "light": return .dark
        case "dark": return .light
        default: break
        }
        guard let hex = tintHex(for: scheme), let c = Color(hex: hex) else { return scheme }
        let wash = WashOpacity(strength: tintStrength, gradient: gradient, dark: scheme == .dark)
        // Mid-tones read better with white text than the bare contrast ratio suggests, more so in
        // light mode, where black text would be the default.
        let threshold = scheme == .dark ? 0.18 : 0.24
        return wash.luminance(of: c, over: SidebarBase.white(scheme, gradient: gradient)) < threshold ? .dark : .light
    }
}

/// The neutral the color sits on.
nonisolated enum SidebarBase {
    static func solid(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.16 : 0.95 }
    /// Roughly what shows behind the color. The see-through material picks up the wallpaper, so it
    /// lands darker than the solid base in light mode.
    static func white(_ scheme: ColorScheme, gradient: Double) -> Double {
        let material = scheme == .dark ? 0.18 : 0.85
        return material * gradient + solid(scheme) * (1 - gradient)
    }
}

/// How opaque the color is down the sidebar. Less gradient pulls every stop toward one flat value.
nonisolated struct WashOpacity {
    let top, middle, bottom, glow: Double

    /// `even` keeps the color nearly as strong at the bottom as at the top. It's for text drawn
    /// against the system appearance (white in light mode), which would wash out where the color fades.
    init(strength: Double, gradient: Double, dark: Bool, even: Bool = false) {
        let k = strength * (dark ? 0.85 : 1)
        func stop(_ full: Double) -> Double { min(1, (0.34 + (full - 0.34) * gradient) * k) }
        top = stop(0.42)
        middle = even ? max(stop(0.24), top * 0.95) : stop(0.24)
        bottom = even ? max(stop(0.14), top * 0.9) : stop(0.14)
        glow = min(1, 0.28 * k) * gradient * 0.8
    }

    /// Relative luminance behind the upper rows, where most of the text is.
    @MainActor func luminance(of color: Color, over base: Double) -> Double {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return base }
        let wash = top + (middle - top) * 0.45
        let cover = 1 - (1 - wash) * (1 - glow * 0.5)
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        func mixed(_ v: CGFloat) -> Double { linear(base * (1 - cover) + Double(v) * cover) }
        return 0.2126 * mixed(c.redComponent) + 0.7152 * mixed(c.greenComponent) + 0.0722 * mixed(c.blueComponent)
    }
}

private struct BaseSchemeKey: EnvironmentKey {
    static let defaultValue: ColorScheme? = nil
}

extension EnvironmentValues {
    /// The system's appearance, for popovers opened from content that draws in another one.
    var baseScheme: ColorScheme? {
        get { self[BaseSchemeKey.self] }
        set { self[BaseSchemeKey.self] = newValue }
    }
}

private struct SpaceContentStyle: ViewModifier {
    let space: Space?
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .fontDesign(space?.font.design ?? .default)
            .environment(\.colorScheme, space?.contentScheme(for: scheme) ?? scheme)
            .environment(\.baseScheme, scheme)
    }
}

private struct SystemStyle: ViewModifier {
    @Environment(\.baseScheme) private var base
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.fontDesign(.default).environment(\.colorScheme, base ?? scheme)
    }
}

extension View {
    /// Draws the sidebar's content in the space's text color and font.
    func spaceContentStyle(_ space: Space?) -> some View { modifier(SpaceContentStyle(space: space)) }
    /// Undoes `spaceContentStyle` inside a popover, which has the system's own background.
    func systemStyle() -> some View { modifier(SystemStyle()) }
}

// MARK: - Background

/// The sidebar's backdrop: system material, washed with the space's color. Turning the gradient
/// down also fades the material out, since the wallpaper behind it makes a gradient of its own.
struct SpaceBackground: View {
    let space: Space?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            VisualEffect()
            if let space {
                Color(white: SidebarBase.solid(scheme)).opacity(1 - space.gradient)
                SpaceFill(space: space, scheme: scheme)
            }
        }
    }
}

/// A space's color and grain, without what's behind them.
struct SpaceFill: View {
    let space: Space
    let scheme: ColorScheme

    var body: some View {
        ZStack {
            if let hex = space.tintHex(for: scheme), let c = Color(hex: hex) {
                SpaceWash(color: c, strength: space.tintStrength, gradient: space.gradient, dark: scheme == .dark,
                          even: space.contentScheme(for: scheme) != scheme)
            }
            if space.texture > 0 { GrainTexture(amount: space.texture) }
        }
        .allowsHitTesting(false)
    }
}

/// A soft, layered wash: stronger at the top, a quiet glow in the corner, fading downward.
struct SpaceWash: View {
    let color: Color
    let strength: Double
    var gradient: Double = 1
    let dark: Bool
    var even = false

    var body: some View {
        let o = WashOpacity(strength: strength, gradient: gradient, dark: dark, even: even)
        ZStack {
            LinearGradient(stops: [
                .init(color: color.opacity(o.top), location: 0),
                .init(color: color.opacity(o.middle), location: 0.45),
                .init(color: color.opacity(o.bottom), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [color.opacity(o.glow), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
                .blendMode(dark ? .plusLighter : .normal)
        }
    }
}

/// Fine film grain, like Arc's: a small tile of light and dark specks, so it shows on any color.
struct GrainTexture: View {
    let amount: Double

    var body: some View {
        if let tile = Self.tile {
            Image(decorative: tile, scale: 2)
                .resizable(resizingMode: .tile)
                .opacity(amount)
        }
    }

    private static let tile: CGImage? = {
        let side = 256
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for i in 0..<(side * side) {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17   // xorshift: same grain every launch
            let alpha = UInt8((seed >> 24) % 72)
            let speck: UInt8 = (seed >> 40) & 1 == 0 ? 0 : alpha        // premultiplied black or white
            pixels[i * 4] = speck; pixels[i * 4 + 1] = speck; pixels[i * 4 + 2] = speck; pixels[i * 4 + 3] = alpha
        }
        guard let data = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}

// MARK: - Picker

/// Choose how a space's sidebar looks, with a live preview in both appearances: color (with an
/// optional separate Dark Mode color), gradient, texture and text.
/// In the sidebar it also carries a sidebar-width slider.
struct SpaceThemePicker: View {
    @Environment(AppModel.self) private var model
    let spaceID: UUID
    var sidebar: SidebarController? = nil
    /// Which color the swatches change, when Dark Mode has its own.
    @State private var editingDark = false
    @State var mixing = false

    private var space: Space? { model.store.space(spaceID) }

    var body: some View {
        if let space {
            let ownDark = (space.customDark ?? false) && space.colorHex != nil
            let dark = ownDark && editingDark
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ThemePreview(space: space, scheme: .light)
                    ThemePreview(space: space, scheme: .dark)
                }

                if ownDark {
                    Picker("Color for", selection: $editingDark) {
                        Text("Light Mode").tag(false)
                        Text("Dark Mode").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                SwatchGrid(selected: dark ? space.colorHexDark : space.colorHex, isDark: dark, allowsNone: !dark, mixing: $mixing) {
                    setColor($0, dark: dark)
                }
                if mixing {
                    ColorMixer(hex: (dark ? space.colorHexDark : space.colorHex) ?? ThemeSwatch.palette[1].light) {
                        setColor($0, dark: dark, animated: false)
                    }
                    .id(dark)
                    .transition(.opacity)
                }

                Toggle("Different color in Dark Mode", isOn: Binding(get: { space.customDark ?? false }, set: { on in
                    update { s in
                        s.customDark = on
                        s.colorHexDark = on ? s.tintHex(for: .dark) : nil
                    }
                    editingDark = on
                }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(space.colorHex == nil)

                AmountSlider(title: "Intensity", value: space.tintStrength, range: Space.strengthRange,
                             label: "\(Int((space.tintStrength / Space.strengthRange.upperBound * 100).rounded()))%") { v in
                    update(animated: false) { $0.colorStrength = v }
                }
                .disabled(space.colorHex == nil)

                AmountSlider(title: "Gradient", value: space.gradient, range: 0...1, label: percent(space.gradient), isOn: space.gradient > 0) { on in
                    update { $0.gradientAmount = on ? nil : 0 }
                } onChange: { v in
                    update(animated: false) { $0.gradientAmount = v }
                }
                .help("Off is a flat, solid color with no wallpaper showing through")

                AmountSlider(title: "Texture", value: space.texture, range: 0...1, label: percent(space.texture), isOn: space.texture > 0) { on in
                    update { $0.textureAmount = on ? 0.5 : nil }
                } onChange: { v in
                    update(animated: false) { $0.textureAmount = v }
                }
                .help("Adds a fine grain over the color")

                Divider()
                LabeledContent {
                    Picker("Text", selection: Binding(get: { space.textTone ?? "auto" }, set: { v in update { $0.textTone = v == "auto" ? nil : v } })) {
                        Text("Auto").tag("auto")
                        Text("White").tag("light")
                        Text("Black").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                } label: { caption("Text") }
                .help("Auto switches to white text when the sidebar gets dark")
                LabeledContent {
                    Picker("Font", selection: Binding(get: { space.font }, set: { v in update { $0.fontStyle = v == .system ? nil : v.rawValue } })) {
                        ForEach(SpaceFont.allCases) { Text($0.name).fontDesign($0.design).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } label: { caption("Font") }

                if let sidebar {
                    Divider()
                    SidebarWidthControl(sidebar: sidebar)
                }
            }
            .controlSize(.small)
            .padding(16)
            .frame(width: 300)
            .animation(Motion.rows, value: space.customDark)
            .animation(Motion.rows, value: mixing)
        }
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(.secondary)
    }

    private func setColor(_ hex: String?, dark: Bool, animated: Bool = true) {
        update(animated: animated) { s in
            if dark {
                s.colorHexDark = hex
            } else {
                s.colorHex = hex
                if !(s.customDark ?? false) { s.colorHexDark = nil }
            }
        }
    }

    /// Dragging updates apply at once; animating each step would make the color trail the pointer.
    private func update(animated: Bool = true, _ change: (inout Space) -> Void) {
        withAnimation(animated ? Motion.space : nil) { model.store.updateSpace(spaceID, change) }
    }
}

/// A captioned slider, optionally with a switch that turns the effect off.
private struct AmountSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let label: String
    var isOn: Bool? = nil
    var onToggle: (Bool) -> Void = { _ in }
    let onChange: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Text(isOn == false ? "Off" : label).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                if let isOn {
                    Toggle(title, isOn: Binding(get: { isOn }, set: onToggle))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                }
            }
            Slider(value: Binding(get: { value }, set: onChange), in: range) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
        }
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

/// A small sidebar in one appearance, drawn from the space's own name and tabs.
private struct ThemePreview: View {
    let space: Space
    let scheme: ColorScheme

    var body: some View {
        let titles = Array((space.items.allTabs.map(\.title) + ["Saved tab", "Open tab", "Another tab"]).prefix(3))
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(space.emoji)
                Text(space.name).fontWeight(.semibold).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: scheme == .dark ? "moon.fill" : "sun.max.fill").font(.system(size: 8)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 2)
            ForEach(Array(titles.enumerated()), id: \.offset) { i, title in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2.5).fill(.secondary).frame(width: 9, height: 9)
                    Text(title).lineLimit(1).foregroundStyle(i == 2 ? .secondary : .primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 5)
                .frame(height: 19)
                .background(i == 0 ? AnyShapeStyle(.background.opacity(0.9)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 10))
        .padding(6)
        .frame(maxWidth: .infinity)
        .frame(height: 112)
        .spaceContentStyle(space)
        .background {
            Color(white: SidebarBase.white(scheme, gradient: space.gradient))
            SpaceFill(space: space, scheme: scheme)
        }
        .environment(\.colorScheme, scheme)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scheme == .dark ? "Dark Mode preview" : "Light Mode preview")
    }
}

private struct SwatchGrid: View {
    let selected: String?
    let isDark: Bool
    var allowsNone = true
    @Binding var mixing: Bool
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
            Button { mixing.toggle() } label: {
                Circle()
                    .fill(AngularGradient(colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                    .overlay {
                        Circle().fill(isCustomSelected ? (selected.flatMap(Color.init(hex:)) ?? .clear) : .white.opacity(0.0))
                            .padding(5)
                    }
                    .overlay { Circle().strokeBorder(.white.opacity(0.3), lineWidth: 0.5) }
                    .ring(isCustomSelected || mixing)
            }
            .buttonStyle(.plain)
            .help("Custom color…")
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

/// Mix any color in place: a saturation and brightness field, a hue strip and a hex code. It lives
/// in the popover because the system color window takes focus from Chrome, which hides the sidebar.
private struct ColorMixer: View {
    let hex: String
    let onChange: (String) -> Void
    @State private var hue = 0.0
    @State private var saturation = 0.0
    @State private var brightness = 0.0
    @State private var code = ""

    private var mixed: Color { Color(hue: hue, saturation: saturation, brightness: brightness) }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ZStack {
                    Color(hue: hue, saturation: 1, brightness: 1)
                    LinearGradient(colors: [.white, .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { knob.position(x: saturation * geo.size.width, y: (1 - brightness) * geo.size.height) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    saturation = unit(v.location.x / geo.size.width)
                    brightness = 1 - unit(v.location.y / geo.size.height)
                    send()
                })
            }
            .frame(height: 96)
            .accessibilityLabel("Saturation and brightness")

            HStack(spacing: 10) {
                GeometryReader { geo in
                    Capsule()
                        .fill(LinearGradient(colors: stride(from: 0.0, through: 1, by: 1 / 12).map { Color(hue: $0, saturation: 1, brightness: 1) },
                                             startPoint: .leading, endPoint: .trailing))
                        .overlay { knob.position(x: hue * geo.size.width, y: geo.size.height / 2) }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            hue = unit(v.location.x / geo.size.width)
                            send()
                        })
                }
                .frame(height: 12)
                .accessibilityLabel("Hue")
                TextField("Hex", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                    .frame(width: 74)
                    .onSubmit {
                        if let c = Color(hex: code) { onChange(c.hexString) } else { code = hex }
                    }
            }
        }
        .onAppear { load(hex) }
        .onChange(of: hex) { _, new in
            // Our own picks come back here; reloading them would lose the hue of a gray.
            if new.caseInsensitiveCompare(mixed.hexString) != .orderedSame { load(new) }
            code = new.uppercased()
        }
    }

    private var knob: some View {
        Circle()
            .strokeBorder(.white, lineWidth: 2)
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.45), radius: 1.5)
    }

    private func unit(_ v: Double) -> Double { min(1, max(0, v)) }

    private func send() { onChange(mixed.hexString) }

    private func load(_ hex: String) {
        guard let c = Color(hex: hex).flatMap({ NSColor($0).usingColorSpace(.sRGB) }) else { return }
        if c.saturationComponent > 0 { hue = c.hueComponent }
        saturation = c.saturationComponent
        brightness = c.brightnessComponent
        code = hex.uppercased()
    }
}
