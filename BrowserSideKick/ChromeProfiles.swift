import AppKit
import Foundation

nonisolated struct ChromeProfile: Identifiable, Hashable {
    var id: String { directory }
    /// Folder name under Chrome's user data dir, e.g. "Default", "Profile 1".
    let directory: String
    let name: String
    let email: String
    /// Chrome's profile color as 0xRRGGBB, if set.
    var colorRGB: Int? = nil
    /// The account picture Chrome keeps for the profile, if any.
    var pictureURL: URL? = nil
}

/// Reads Chrome's profiles and launches Chrome in a given profile.
enum Chrome {
    static let bundleID = "com.google.Chrome"
    static let userDataDir = URL.homeDirectory.appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)

    static func profiles() -> [ChromeProfile] {
        #if DEBUG
        if Demo.isOn { return Demo.profiles }
        #endif
        let url = userDataDir.appending(path: "Local State")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any]
        else { return [] }
        return cache.compactMap { dir, value in
            guard let info = value as? [String: Any] else { return nil }
            let color = (info["profile_highlight_color"] as? Int).map { $0 & 0xFFFFFF }
            let picture = (info["gaia_picture_file_name"] as? String).flatMap { file -> URL? in
                guard !file.isEmpty else { return nil }
                let url = userDataDir.appending(path: dir).appending(path: file)
                return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
            }
            return ChromeProfile(directory: dir,
                                 name: info["name"] as? String ?? dir,
                                 email: info["user_name"] as? String ?? "",
                                 colorRGB: color, pictureURL: picture)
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

    /// Opens chrome://extensions in a profile, where the companion extension is loaded.
    ///
    /// Chrome ignores chrome:// URLs passed on the command line, so we open a marked blank tab in
    /// the profile, then point that exact tab at chrome://extensions over Apple Events. Returns
    /// false if that wasn't possible (Automation permission refused, or Chrome too slow); the
    /// caller then asks the user to paste the address, which is put on the clipboard.
    @discardableResult
    static func openExtensionsPage(profile: String) async -> Bool {
        let marker = "about:blank#bsk-\(UUID().uuidString.prefix(8))"
        open(profile: profile, url: marker)
        let source = """
        tell application "Google Chrome"
            repeat with w in windows
                repeat with t in tabs of w
                    if URL of t is "\(marker)" then
                        set URL of t to "chrome://extensions/"
                        set index of w to 1
                        activate
                        return "ok"
                    end if
                end repeat
            end repeat
        end tell
        return "wait"
        """
        for _ in 0..<24 {
            try? await Task.sleep(for: .milliseconds(250))
            let (result, code) = await runAppleScript(source)
            if result == "ok" { return true }
            if code == -1743 || code == -1744 { break } // Automation not allowed
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("chrome://extensions", forType: .string)
        return false
    }

    /// Runs off the main thread: the first run may wait on the Automation permission prompt.
    private static func runAppleScript(_ source: String) async -> (String?, Int?) {
        await Task.detached {
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
            return (result?.stringValue, error?[NSAppleScript.errorNumber] as? Int)
        }.value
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

    static var path: String { folder.path(percentEncoded: false) }

    static func revealInFinder() {
        install()
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    /// Puts the folder path on the clipboard, for ⌘⇧G in Chrome's "Load unpacked" dialog.
    static func copyPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }
}
