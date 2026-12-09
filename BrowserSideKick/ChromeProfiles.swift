import AppKit
import Foundation

nonisolated struct ChromeProfile: Identifiable, Hashable {
    var id: String { directory }
    /// Folder name under Chrome's user data dir, e.g. "Default", "Profile 1".
    let directory: String
    let name: String
    let email: String
}

/// Reads Chrome's profiles and launches Chrome in a given profile.
enum Chrome {
    static let bundleID = "com.google.Chrome"
    static let userDataDir = URL.homeDirectory.appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)

    static func profiles() -> [ChromeProfile] {
        let url = userDataDir.appending(path: "Local State")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any]
        else { return [] }
        return cache.compactMap { dir, value in
            guard let info = value as? [String: Any] else { return nil }
            return ChromeProfile(directory: dir,
                                 name: info["name"] as? String ?? dir,
                                 email: info["user_name"] as? String ?? "")
        }
        .sorted { a, b in
            if a.directory == "Default" { return true }
            if b.directory == "Default" { return false }
            return a.directory.localizedStandardCompare(b.directory) == .orderedAscending
        }
    }

    static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    static var isFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID
    }

    /// Opens a window in the given profile (starting Chrome if needed), optionally at a URL.
    static func open(profile: String, url: String? = nil) {
        var args = ["-na", "Google Chrome", "--args", "--profile-directory=\(profile)"]
        if let url { args.append(url) }
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/open")
        p.arguments = args
        try? p.run()
    }

    /// Tells the companion extension in `profile` which profile it is in.
    static func linkExtension(profile: String) {
        var c = URLComponents(string: "https://bind.browsersidekick.invalid/")!
        c.queryItems = [URLQueryItem(name: "profile", value: profile)]
        open(profile: profile, url: c.url!.absoluteString)
    }

    static func activate() {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
    }
}

/// Copies the companion extension out of the app bundle to a stable folder the user can
/// "Load unpacked" from, and writes the per-install token it uses to authenticate.
enum ExtensionInstaller {
    static let folder = LibraryStore.directory.appending(path: "ChromeExtension", directoryHint: .isDirectory)

    static var token: String {
        let key = "bridgeToken"
        if let t = UserDefaults.standard.string(forKey: key) { return t }
        let t = UUID().uuidString + UUID().uuidString
        UserDefaults.standard.set(t, forKey: key)
        return t
    }

    static func install() {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["manifest.json", "background.js", "icon128.png"] {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            guard let src = Bundle.main.url(forResource: base, withExtension: ext) else { continue }
            let dst = folder.appending(path: name)
            try? fm.removeItem(at: dst)
            try? fm.copyItem(at: src, to: dst)
        }
        let config = "self.BSK_TOKEN = \"\(token)\";\n"
        try? config.write(to: folder.appending(path: "config.js"), atomically: true, encoding: .utf8)
    }

    static func revealInFinder() {
        install()
        NSWorkspace.shared.activateFileViewerSelecting([folder.appending(path: "manifest.json")])
    }
}
