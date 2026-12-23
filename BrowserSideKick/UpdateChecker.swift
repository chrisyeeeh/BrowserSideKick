import AppKit
import CryptoKit
import Observation
import Security
import SwiftUI

/// Finds new versions on GitHub Releases and installs them in place.
///
/// A download is only installed if it matches the checksum GitHub lists and is this app, signed with
/// our Developer ID, at the version the release claims.
@Observable
final class UpdateChecker {
    struct Release: Equatable, Sendable {
        let version: String
        let download: URL
        /// Lowercase hex, when GitHub lists one.
        let sha256: String?
        let page: URL
    }

    enum State: Equatable {
        case idle, checking, upToDate
        case available(Release)
        case installing(Release)
        /// `release` is set when an install failed, so it can be tried again.
        case failed(String, release: Release?)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked = UserDefaults.standard.object(forKey: "updateLastChecked") as? Date
    var checksAutomatically = UserDefaults.standard.object(forKey: "updateChecksAutomatically") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(checksAutomatically, forKey: "updateChecksAutomatically")
            if checksAutomatically { start() } else { timer?.cancel(); timer = nil }
        }
    }
    @ObservationIgnored private var timer: Task<Void, Never>?

    /// The new version waiting to be installed, if there is one.
    var pending: Release? {
        switch state {
        case .available(let r), .installing(let r): r
        case .failed(_, let r): r
        default: nil
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .installing: true
        default: false
        }
    }

    static let currentVersion: String = {
        #if DEBUG
        // BSK_FAKE_VERSION=1.0 makes the published release look new.
        if let v = ProcessInfo.processInfo.environment["BSK_FAKE_VERSION"] { return v }
        #endif
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }()

    private static let feed = URL(string: "https://api.github.com/repos/chrisyeeeh/BrowserSideKick/releases/latest")!
    private static let day: TimeInterval = 24 * 60 * 60

    // MARK: Checking

    /// Checks now, then daily while the app runs. Looks hourly at whether a day has passed, so a Mac
    /// that was asleep catches up.
    func start() {
        if ProcessInfo.processInfo.environment["BSK_SNAPSHOT_DIR"] != nil { return }
        guard checksAutomatically, timer == nil else { return }
        timer = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                guard let self else { return }
                if first || Date().timeIntervalSince(self.lastChecked ?? .distantPast) >= Self.day {
                    await self.check(quietly: true)
                }
                first = false
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    /// `quietly` keeps a failed background check (offline, say) out of Settings.
    func check(quietly: Bool = false) async {
        guard !isBusy else { return }
        let before = state
        state = .checking
        do {
            let release = try await Self.latest()
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked, forKey: "updateLastChecked")
            state = Self.isVersion(release.version, newerThan: Self.currentVersion) ? .available(release) : .upToDate
        } catch {
            state = quietly ? before : .failed("Couldn't check for updates. \(error.localizedDescription)", release: nil)
        }
    }

    private static func latest() async throws -> Release {
        struct Payload: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL; let digest: String? }
            let tag_name: String
            let html_url: URL
            let assets: [Asset]
        }
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("GitHub didn't answer. Try again later.") }
        let p = try JSONDecoder().decode(Payload.self, from: data)
        guard let dmg = p.assets.first(where: { $0.name == "BrowserSideKick.dmg" }) ?? p.assets.first(where: { $0.name.hasSuffix(".dmg") }),
              dmg.browser_download_url.scheme == "https" else { throw UpdateError("The latest release has no download yet.") }
        let digest = dmg.digest.flatMap { $0.hasPrefix("sha256:") ? $0.dropFirst(7).lowercased() : nil }
        let version = p.tag_name.hasPrefix("v") ? String(p.tag_name.dropFirst()) : p.tag_name
        return Release(version: version, download: dmg.browser_download_url, sha256: digest, page: p.html_url)
    }

    /// Compares dotted numbers: 1.10 is newer than 1.9, and 1.1.0 is the same as 1.1.
    nonisolated static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    // MARK: Installing

    /// Downloads and verifies the pending version, swaps it in for this copy, and reopens the app.
    func install(relaunch: Bool = true) async {
        guard !isBusy, let release = pending else { return }
        state = .installing(release)
        let app = Bundle.main.bundleURL
        do {
            try await Self.replace(app, with: release)
        } catch {
            state = .failed("Couldn't install \(release.version). \(error.localizedDescription)", release: release)
            return
        }
        if relaunch { Self.relaunch(app) }
    }

    @concurrent nonisolated private static func replace(_ app: URL, with release: Release) async throws {
        let fm = FileManager.default
        // Opened from the disk image, or moved aside by Gatekeeper: there's no real copy to replace.
        guard !app.path.hasPrefix("/Volumes/"), !app.path.contains("/AppTranslocation/") else {
            throw UpdateError("Move BrowserSideKick to your Applications folder first, then open it from there.")
        }
        guard fm.isWritableFile(atPath: app.path), fm.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw UpdateError("Your account can't change the app in this folder. Download the new version and replace it yourself.")
        }

        let (file, response) = try await URLSession.shared.download(from: release.download)
        defer { try? fm.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download failed. Try again later.") }
        if let expected = release.sha256 {
            let actual = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
            guard actual == expected else { throw UpdateError("The download was damaged. Try again.") }
        }

        // On the app's own volume, so the final swap is a rename.
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? fm.removeItem(at: staging) }
        let image = staging.appending(path: "update.dmg"), mount = staging.appending(path: "mount")
        let staged = staging.appending(path: "BrowserSideKick.app")
        try fm.moveItem(at: file, to: image)
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        do {
            defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
            try run("/usr/bin/ditto", [mount.appending(path: "BrowserSideKick.app").path, staged.path])
        }

        try verify(staged, version: release.version)
        _ = try fm.replaceItemAt(app, withItemAt: staged)
    }

    /// Throws unless `app` is an intact BrowserSideKick from our Developer ID, at `version`, that this
    /// Mac can run.
    nonisolated static func verify(_ app: URL, version: String) throws {
        let rule = """
        anchor apple generic and identifier "com.chrisyeh.BrowserSideKick" \
        and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
        and certificate leaf[subject.OU] = "H6978Q2SN2"
        """
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate),
                                         requirement) == errSecSuccess
        else { throw UpdateError("The download isn't signed by the developer, so it wasn't installed.") }

        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundleShortVersionString"] as? String == version
        else { throw UpdateError("The download isn't version \(version), so it wasn't installed.") }
        if let minimum = info["LSMinimumSystemVersion"] as? String {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            guard !isVersion(minimum, newerThan: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)") else {
                throw UpdateError("It needs macOS \(minimum) or later.")
            }
        }
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) throws {
        let p = Process()
        p.executableURL = URL(filePath: tool)
        p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateError("The download couldn't be opened.") }
    }

    /// Quits (which saves the library) and opens the new copy once this one is gone.
    private static func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"",
                       "relaunch", "\(ProcessInfo.processInfo.processIdentifier)", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    #if DEBUG
    func debugSet(_ s: State) { state = s }
    #endif
}

nonisolated struct UpdateError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// MARK: - Settings

/// Settings › General: the new version when there is one, otherwise the current one and a check button.
struct UpdateSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var updates = model.updates
        Section("Updates") {
            LabeledContent {
                action
            } label: {
                if let release = updates.pending {
                    Label("BrowserSideKick \(release.version) is available", systemImage: "arrow.down.circle.fill")
                        .fontWeight(.semibold)
                    HStack(spacing: 4) {
                        Text("You have \(UpdateChecker.currentVersion).")
                        Link("What's new", destination: release.page)
                    }
                } else {
                    Text("BrowserSideKick \(UpdateChecker.currentVersion)")
                    status
                }
            }
            if case .failed(let message, _) = updates.state {
                Text(message).font(.caption).foregroundStyle(.red)
            }
            Toggle(isOn: $updates.checksAutomatically) {
                Text("Check for updates automatically")
                Text("Once a day, from GitHub. Nothing is installed until you click Update.")
            }
        }
    }

    @ViewBuilder private var status: some View {
        if model.updates.state == .upToDate {
            Text("You have the latest version.")
        } else if let date = model.updates.lastChecked {
            Text("Last checked \(date.formatted(.relative(presentation: .named))).")
        }
    }

    @ViewBuilder private var action: some View {
        let updates = model.updates
        switch updates.state {
        case .checking:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…") }
        case .installing:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Installing…") }
        case .available:
            Button("Update") { Task { await updates.install() } }
                .buttonStyle(.borderedProminent)
                .help("Installs the new version and reopens BrowserSideKick")
        case .failed(_, let release?):
            HStack {
                Link("Download…", destination: release.page)
                Button("Try Again") { Task { await updates.install() } }
            }
        default:
            Button("Check Now") { Task { await updates.check() } }
        }
    }
}
