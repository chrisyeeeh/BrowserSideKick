import Foundation
import Observation

/// Loads and saves the `Library` as JSON in Application Support.
@Observable
final class LibraryStore {
    var library: Library {
        didSet { if library != oldValue { scheduleSave() } }
    }

    static let directory: URL = {
        let dir = URL.applicationSupportDirectory.appending(path: "BrowserSideKick", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private let fileURL = LibraryStore.directory.appending(path: "library.json")
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init() {
        #if DEBUG
        if Demo.isOn { library = Demo.library(); return }
        #endif
        if let data = try? Data(contentsOf: fileURL),
           let lib = try? JSONDecoder().decode(Library.self, from: data) {
            library = lib
        } else {
            library = Library()
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        // Debug snapshot runs must not overwrite the library of a copy that's in use.
        if ProcessInfo.processInfo.environment["BSK_SNAPSHOT_DIR"] != nil { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(library) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Spaces

    func space(_ id: UUID?) -> Space? {
        guard let id else { return nil }
        return library.spaces.first { $0.id == id }
    }

    func updateSpace(_ id: UUID, _ change: (inout Space) -> Void) {
        guard let i = library.spaces.firstIndex(where: { $0.id == id }) else { return }
        change(&library.spaces[i])
    }

    @discardableResult
    func addSpace(name: String, emoji: String, profileDir: String) -> Space {
        let space = Space(name: name, emoji: emoji, profileDir: profileDir)
        library.spaces.append(space)
        return space
    }

    func deleteSpace(_ id: UUID) {
        library.spaces.removeAll { $0.id == id }
    }

    // MARK: - Items (pinned trees and favorites)

    /// Where an item lives: a space's pinned tree, a profile's favorites, or the menu bar menu.
    enum Location: Hashable {
        case space(UUID)
        case favorites(String)
        case menuBar
    }

    func location(of itemID: UUID) -> Location? {
        for s in library.spaces where s.items.find(itemID) != nil { return .space(s.id) }
        for (p, favs) in library.favorites where favs.find(itemID) != nil { return .favorites(p) }
        if library.menuBarLinks.find(itemID) != nil { return .menuBar }
        return nil
    }

    func item(_ id: UUID) -> SidebarItem? {
        for s in library.spaces { if let i = s.items.find(id) { return i } }
        for favs in library.favorites.values { if let i = favs.find(id) { return i } }
        return library.menuBarLinks.find(id)
    }

    func withItems(_ loc: Location, _ change: (inout [SidebarItem]) -> Void) {
        switch loc {
        case .space(let id): updateSpace(id) { change(&$0.items) }
        case .favorites(let p):
            var favs = library.favorites[p] ?? []
            change(&favs)
            library.favorites[p] = favs
        case .menuBar: change(&library.menuBarLinks)
        }
    }

    func updateItem(_ id: UUID, _ change: (inout SidebarItem) -> Void) {
        guard let loc = location(of: id) else { return }
        withItems(loc) { $0.update(id, change) }
    }

    @discardableResult
    func removeItem(_ id: UUID) -> SidebarItem? {
        guard let loc = location(of: id) else { return nil }
        var removed: SidebarItem?
        withItems(loc) { removed = $0.remove(id) }
        return removed
    }

    /// Moves an existing item to a new place. Refuses to move a folder into itself.
    func moveItem(_ id: UUID, to loc: Location, before: UUID?, intoFolder: UUID?) {
        if let target = intoFolder ?? before, target == id { return }
        if let moving = item(id), let target = intoFolder ?? before, moving.children?.find(target) != nil { return }
        guard let item = removeItem(id) else { return }
        withItems(loc) { $0.insert(item, before: before, intoFolder: intoFolder) }
    }
}
