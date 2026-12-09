import AppKit
import CryptoKit
import Foundation
import Observation

/// Automatic backups of the library (spaces, saved tabs, favorites, archive, search engines) to
/// a folder the user picks, usually one that iCloud Drive, Google Drive or Dropbox syncs, so a
/// copy lives off this Mac. Each backup is the same JSON as Settings › Export, so Restore reads it.
@Observable
final class BackupManager {
    enum Frequency: String, CaseIterable, Identifiable {
        case off, hourly, daily, weekly
        var id: String { rawValue }

        var title: String {
            switch self {
            case .off: "Off"
            case .hourly: "Every hour"
            case .daily: "Every day"
            case .weekly: "Every week"
            }
        }

        var interval: TimeInterval? {
            switch self {
            case .off: nil
            case .hourly: 3_600
            case .daily: 86_400
            case .weekly: 604_800
            }
        }
    }

    enum Style: String, CaseIterable, Identifiable {
        /// One file, replaced each time.
        case replace
        /// A new dated file each time; the oldest beyond `keep` go to the Trash.
        case addNew
        var id: String { rawValue }
    }

    /// A synced folder found on this Mac.
    struct CloudLocation: Identifiable, Hashable {
        let name: String
        let symbol: String
        let url: URL
        var id: URL { url }
    }

    var frequency: Frequency {
        didSet { UserDefaults.standard.set(frequency.rawValue, forKey: Keys.frequency); schedule() }
    }
    var style: Style {
        didSet { UserDefaults.standard.set(style.rawValue, forKey: Keys.style) }
    }
    /// How many dated backups to keep when adding a new file each time; 0 keeps them all.
    var keep: Int {
        didSet { UserDefaults.standard.set(keep, forKey: Keys.keep) }
    }
    private(set) var folder: URL?
    private(set) var lastBackup: Date?
    private(set) var lastError: String?

    static let fileStem = "BrowserSideKick Backup"
    static let folderName = "BrowserSideKick Backups"
    static let keepChoices = [10, 30, 100, 0]

    @ObservationIgnored private let store: LibraryStore
    @ObservationIgnored private var timer: Timer?

    private enum Keys {
        static let frequency = "backupFrequency"
        static let style = "backupStyle"
        static let keep = "backupKeep"
        static let folder = "backupFolderBookmark"
        static let last = "backupLast"
        static let lastDigest = "backupLastDigest"
        static let lastFile = "backupLastFile"
    }

    init(store: LibraryStore) {
        self.store = store
        let d = UserDefaults.standard
        frequency = Frequency(rawValue: d.string(forKey: Keys.frequency) ?? "") ?? .off
        style = Style(rawValue: d.string(forKey: Keys.style) ?? "") ?? .replace
        keep = d.object(forKey: Keys.keep) as? Int ?? 30
        lastBackup = d.object(forKey: Keys.last) as? Date
        folder = Self.resolveFolder()
    }

    /// Starts the schedule. Snapshot and demo runs never back up.
    func start() {
        if ProcessInfo.processInfo.environment["BSK_SNAPSHOT_DIR"] != nil { return }
        #if DEBUG
        if Demo.isOn { return }
        #endif
        schedule()
    }

    // MARK: Folder

    /// Backs up into a "BrowserSideKick Backups" folder inside a synced location.
    func use(_ location: CloudLocation) {
        let url = location.url.appending(path: Self.folderName, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            setFolder(url)
            backUpNow()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Lets the user pick any folder.
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Back Up Here"
        panel.message = "Choose a folder for backups, such as one in iCloud Drive, Google Drive or Dropbox."
        panel.directoryURL = folder ?? Self.cloudLocations().first?.url
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setFolder(url)
        backUpNow()
    }

    func stopBackingUp() {
        setFolder(nil)
        frequency = .off
    }

    func showInFinder() {
        guard let folder else { return }
        if let last = UserDefaults.standard.string(forKey: Keys.lastFile), FileManager.default.fileExists(atPath: last) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: last)])
        } else {
            NSWorkspace.shared.open(folder)
        }
    }

    private func setFolder(_ url: URL?) {
        folder = url
        lastError = nil
        let d = UserDefaults.standard
        if let url, let bookmark = try? url.bookmarkData() {
            d.set(bookmark, forKey: Keys.folder)
        } else {
            d.removeObject(forKey: Keys.folder)
        }
        // A new folder holds none of our files yet, so the next backup must write even if unchanged.
        d.removeObject(forKey: Keys.lastDigest)
        schedule()
    }

    /// The saved folder, followed through renames and moves by its bookmark.
    private static func resolveFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: Keys.folder) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: Keys.folder) }
        return url
    }

    /// iCloud Drive, Google Drive and Dropbox folders that exist on this Mac.
    static func cloudLocations() -> [CloudLocation] {
        let fm = FileManager.default
        let home = URL.homeDirectory
        var out: [CloudLocation] = []
        let iCloud = home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs", directoryHint: .isDirectory)
        if fm.fileExists(atPath: iCloud.path) {
            out.append(CloudLocation(name: "iCloud Drive", symbol: "icloud", url: iCloud))
        }
        // Google Drive and Dropbox both sync through File Provider folders in ~/Library/CloudStorage.
        let storage = home.appending(path: "Library/CloudStorage", directoryHint: .isDirectory)
        let providers = (try? fm.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil)) ?? []
        for dir in providers.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = dir.lastPathComponent
            if name.hasPrefix("GoogleDrive-") {
                // Files you own live in "My Drive"; the folder name carries the account.
                let myDrive = dir.appending(path: "My Drive", directoryHint: .isDirectory)
                let account = String(name.dropFirst("GoogleDrive-".count))
                out.append(CloudLocation(name: "Google Drive (\(account))", symbol: "externaldrive.badge.icloud",
                                         url: fm.fileExists(atPath: myDrive.path) ? myDrive : dir))
            } else if name == "Dropbox" || name.hasPrefix("Dropbox-") {
                let label = name == "Dropbox" ? "Dropbox" : "Dropbox (\(name.dropFirst("Dropbox-".count)))"
                out.append(CloudLocation(name: label, symbol: "shippingbox", url: dir))
            }
        }
        // Older Dropbox installs sync ~/Dropbox directly.
        let legacyDropbox = home.appending(path: "Dropbox", directoryHint: .isDirectory)
        if !out.contains(where: { $0.name.hasPrefix("Dropbox") }), fm.fileExists(atPath: legacyDropbox.path) {
            out.append(CloudLocation(name: "Dropbox", symbol: "shippingbox", url: legacyDropbox))
        }
        return out
    }

    /// "iCloud Drive › BrowserSideKick Backups", or the folder's path from the home folder.
    var folderDescription: String? {
        guard let folder else { return nil }
        let path = folder.standardizedFileURL.path
        for loc in Self.cloudLocations() {
            let base = loc.url.standardizedFileURL.path
            if path == base { return loc.name }
            if path.hasPrefix(base + "/") {
                let rest = path.dropFirst(base.count + 1).split(separator: "/").joined(separator: " › ")
                return "\(loc.name) › \(rest)"
            }
        }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    // MARK: Backing up

    private func schedule() {
        timer?.invalidate()
        timer = nil
        guard frequency != .off, folder != nil else { return }
        runIfDue()
        // Checking is cheap (encode, hash, compare), so look often and back up when due.
        timer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.runIfDue() }
        }
    }

    /// Backs up when the schedule says so, and only if something changed since the last backup.
    func runIfDue() {
        guard let interval = frequency.interval, folder != nil else { return }
        if let lastBackup, Date.now.timeIntervalSince(lastBackup) < interval - 60 { return }
        backUp(onlyIfChanged: true)
    }

    func backUpNow() { backUp(onlyIfChanged: false) }

    private func backUp(onlyIfChanged: Bool) {
        guard let folder else { return }
        let d = UserDefaults.standard
        do {
            let data = try LibraryExporter.json(store.library)
            let digest = Data(SHA256.hash(data: data)).base64EncodedString()
            if onlyIfChanged, digest == d.string(forKey: Keys.lastDigest),
               let last = d.string(forKey: Keys.lastFile), FileManager.default.fileExists(atPath: last) {
                return   // the latest backup already holds exactly this
            }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = style == .replace ? "\(Self.fileStem).json" : "\(Self.fileStem) \(Self.stamp(.now)).json"
            let url = folder.appending(path: name, directoryHint: .notDirectory)
            try data.write(to: url, options: .atomic)
            if style == .addNew { prune(folder) }
            lastBackup = .now
            lastError = nil
            d.set(lastBackup, forKey: Keys.last)
            d.set(digest, forKey: Keys.lastDigest)
            d.set(url.path, forKey: Keys.lastFile)
        } catch {
            lastError = "Couldn't back up: \(error.localizedDescription)"
        }
    }

    /// Moves dated backups past the newest `keep` to the Trash. Only touches files this app named.
    private func prune(_ folder: URL) {
        guard keep > 0 else { return }
        let fm = FileManager.default
        let dated = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(Self.fileStem + " ") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }   // the stamp sorts by time
        for old in dated.dropFirst(keep) { try? fm.trashItem(at: old, resultingItemURL: nil) }
    }

    /// "2026-12-09 at 14.30.05": sorts by time and is safe in any file system.
    private static func stamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f.string(from: date)
    }
}
