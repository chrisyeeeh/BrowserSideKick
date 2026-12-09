import AppKit
import SwiftUI

// Shared building blocks for Settings and the setup guide.

/// A System Settings–style icon: a white symbol on a rounded, gently lit color tile.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(color.gradient)
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 0.5, y: 0.5)
            }
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.25), radius: size * 0.08, y: size * 0.04)
    }
}

/// The centered hero card at the top of a settings pane.
struct PaneHero: View {
    let symbol: String
    let color: Color
    let title: String
    let subtitle: String

    var body: some View {
        Section {
            VStack(spacing: 8) {
                SettingsIcon(symbol: symbol, color: color, size: 52)
                Text(title).font(.title2.weight(.semibold))
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }
}

/// A small capsule showing a state, e.g. "Connected".
struct StatusPill: View {
    enum Tone { case good, warning, neutral }
    let text: String
    let tone: Tone

    private var color: Color {
        switch tone {
        case .good: .green
        case .warning: .orange
        case .neutral: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.caption.weight(.medium))
        }
        .foregroundStyle(tone == .neutral ? AnyShapeStyle(.secondary) : AnyShapeStyle(color))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
    }
}

/// A Chrome profile's account picture, or its initial on the profile's color.
struct ProfileAvatar: View {
    let profile: ChromeProfile
    var size: CGFloat = 28

    var body: some View {
        Group {
            if let image = Self.picture(profile.pictureURL) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Circle()
                    .fill(color.gradient)
                    .overlay {
                        Text(profile.name.prefix(1).uppercased())
                            .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(color.opacity(0.9), lineWidth: profile.pictureURL == nil ? 0 : 1.5) }
    }

    private static var pictures: [URL: NSImage] = [:]
    private static func picture(_ url: URL?) -> NSImage? {
        guard let url else { return nil }
        if let cached = pictures[url] { return cached }
        let image = NSImage(contentsOf: url)
        pictures[url] = image
        return image
    }

    private var color: Color {
        guard let rgb = profile.colorRGB else { return .gray }
        return Color(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

/// The extension folder as a tile the user can drag straight onto chrome://extensions.
struct ExtensionFolderTile: View {
    @State private var copied = false

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: ExtensionInstaller.path))
                .resizable()
                .frame(width: 48, height: 48)
                .onDrag {
                    ExtensionInstaller.install()
                    return NSItemProvider(object: ExtensionInstaller.folder as NSURL)
                }
                .help("Drag onto the chrome://extensions page")
            VStack(alignment: .leading, spacing: 3) {
                Text("BrowserSideKick Extension").font(.headline)
                Text(ExtensionInstaller.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 8) {
                    Button(copied ? "Copied" : "Copy Path", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        ExtensionInstaller.copyPath()
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                    }
                    Button("Show in Finder", systemImage: "folder") { ExtensionInstaller.revealInFinder() }
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
    }
}

/// How a Chrome profile is connected to the app.
enum ProfileConnection {
    case connected, unidentified, missing

    var pill: StatusPill {
        switch self {
        case .connected: StatusPill(text: "Connected", tone: .good)
        case .unidentified: StatusPill(text: "Needs linking", tone: .warning)
        case .missing: StatusPill(text: "Not installed", tone: .neutral)
        }
    }
}

extension AppModel {
    func connection(for profile: String) -> ProfileConnection {
        if bridge.isConnected(profile) { return .connected }
        return unidentifiedConnections.isEmpty ? .missing : .unidentified
    }

    func chromeProfile(_ dir: String) -> ChromeProfile {
        chromeProfiles.first { $0.directory == dir } ?? ChromeProfile(directory: dir, name: dir, email: "")
    }
}

/// One Chrome profile with its connection state and the action that moves setup forward.
struct ProfileConnectionRow: View {
    @Environment(AppModel.self) private var model
    let profile: ChromeProfile
    @State private var opening = false
    @State private var fallback = false

    var body: some View {
        let state = model.connection(for: profile.directory)
        HStack(spacing: 10) {
            ProfileAvatar(profile: profile)
            VStack(alignment: .leading, spacing: 1) {
                Text(profile.name)
                Text(profile.email.isEmpty ? profile.directory : profile.email)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if fallback && state == .missing {
                Text("Paste chrome://extensions in the address bar (copied)")
                    .font(.caption).foregroundStyle(.orange)
                    .multilineTextAlignment(.trailing)
            } else {
                state.pill
            }
            switch state {
            case .connected:
                EmptyView()
            case .unidentified:
                Button("Link") { Chrome.linkExtension(profile: profile.directory) }
                    .help("Opens a page in this profile that tells the extension which profile it's in")
            case .missing:
                Button {
                    ExtensionInstaller.install()
                    opening = true
                    fallback = false
                    Task {
                        let ok = await Chrome.openExtensionsPage(profile: profile.directory)
                        // The folder path goes on the clipboard for "Load unpacked" unless the
                        // clipboard is holding chrome://extensions for the user to paste.
                        if ok { ExtensionInstaller.copyPath() }
                        fallback = !ok
                        opening = false
                    }
                } label: {
                    if opening { ProgressView().controlSize(.small).frame(width: 96) } else { Text("Open Extensions") }
                }
                .disabled(opening)
                .help("Opens chrome://extensions in this profile and copies the extension folder's path")
            }
        }
        .padding(.vertical, 2)
    }
}

/// A picker that links a space to a Chrome profile, showing each profile's state.
struct ProfilePicker: View {
    @Environment(AppModel.self) private var model
    let spaceID: UUID

    var body: some View {
        let current = model.store.space(spaceID)?.profileDir ?? ""
        Picker("Chrome profile", selection: Binding(get: { current }, set: { model.link(space: spaceID, toProfile: $0) })) {
            ForEach(model.linkableProfiles) { p in
                Text(p.name).tag(p.directory)
            }
        }
    }
}
