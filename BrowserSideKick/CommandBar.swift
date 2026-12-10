import AppKit
import Observation
import SwiftUI

/// The ⌘T command bar: open a URL, search (with keyword shortcuts like "drive" + Tab),
/// or jump to a saved, open or archived tab.
@Observable
final class CommandBarController {
    var query = ""
    var engine: SearchEngine?
    var selection = 0
    private(set) var newTab = true
    /// Bumped on every open so the view can re-focus its text field.
    private(set) var openCount = 0
    /// Searchable snapshot, built once when the bar opens instead of on every keystroke.
    private(set) var index: [CommandResult] = []

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let panel = FloatingPanel()
    @ObservationIgnored private var resignObserver: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
    }

    func install<Content: View>(content: Content) {
        panel.level = .modalPanel
        panel.contentView = NSHostingView(rootView: content)
        panel.becomesKeyOnlyIfNeeded = false
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    var isOpen: Bool { panel.isVisible }

    func toggle(newTab: Bool) {
        if isOpen { close() } else { open(newTab: newTab) }
    }

    func open(newTab: Bool) {
        self.newTab = newTab
        engine = nil
        selection = 0
        query = newTab ? "" : (model.currentLiveWindow?.activeTab?.url ?? "")
        index = buildIndex()
        openCount += 1
        let size = NSSize(width: 640, height: 420)
        let anchor = model.currentLiveWindow.map { liveRect($0.bounds) } ?? NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: anchor.midX - size.width / 2, y: anchor.maxY - size.height - anchor.height * 0.18,
                              width: size.width, height: size.height), display: false)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
    }

    private func liveRect(_ b: LiveBounds) -> NSRect {
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: CGFloat(b.left), y: h - CGFloat(b.top) - CGFloat(b.height), width: CGFloat(b.width), height: CGFloat(b.height))
    }

    // MARK: Results

    private func buildIndex() -> [CommandResult] {
        var out: [CommandResult] = []
        let spaces = Dictionary(model.store.library.spaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var openURLs = Set<String>()
        for (window, tab) in model.allOpenTabs where !tab.url.hasPrefix("chrome://newtab") {
            openURLs.insert(urlKey(tab.url))
            let space = model.windowSpaces[window].flatMap { spaces[$0] }
            out.append(CommandResult(kind: .openTab(window, tab), title: tab.displayTitle, subtitle: tab.url,
                                     badge: space.map { "\($0.emoji) Switch to Tab" } ?? "Switch to Tab",
                                     favicon: tab.favIconUrl, url: tab.url))
        }
        for space in model.store.library.spaces {
            for item in space.items.allTabs {
                guard let url = item.url, !openURLs.contains(urlKey(url)) else { continue }
                out.append(CommandResult(kind: .saved(item.id), title: item.title, subtitle: url,
                                         badge: "\(space.emoji) \(space.name)", favicon: item.faviconURL, url: url))
            }
        }
        for (_, favs) in model.store.library.favorites {
            for item in favs.allTabs {
                guard let url = item.url, !openURLs.contains(urlKey(url)) else { continue }
                out.append(CommandResult(kind: .saved(item.id), title: item.title, subtitle: url, badge: "★ Favorite",
                                         favicon: item.faviconURL, url: url))
            }
        }
        for item in model.store.library.menuBarLinks.allTabs {
            guard let url = item.url, !openURLs.contains(urlKey(url)) else { continue }
            out.append(CommandResult(kind: .saved(item.id), title: item.title, subtitle: url, badge: "Menu Bar",
                                     favicon: item.faviconURL, url: url))
        }
        for a in model.store.library.archivedSpaces {
            for item in a.allLinks {
                guard let url = item.url else { continue }
                out.append(CommandResult(kind: .url(url), title: item.title, subtitle: url,
                                         badge: "Archived · \(a.space.emoji) \(a.space.name)", favicon: item.faviconURL, url: url))
            }
        }
        return out
    }

    /// Engine whose keyword is typed: "drive" alone (press Tab) or "drive query".
    var keywordMatch: (engine: SearchEngine, rest: String?)? {
        guard engine == nil else { return nil }
        let parts = query.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, let e = model.store.library.searchEngines.first(where: { $0.keyword.caseInsensitiveCompare(first) == .orderedSame }) else { return nil }
        return (e, parts.count > 1 ? String(parts[1]) : nil)
    }

    var results: [CommandResult] {
        let q = query.trimmingCharacters(in: .whitespaces)
        if let engine {
            return q.isEmpty ? [] : [CommandResult(kind: .search(engine, q), title: q, subtitle: nil, badge: "Search \(engine.name)", favicon: nil, url: nil)]
        }
        guard !q.isEmpty else { return Array(index.filter { if case .openTab = $0.kind { return true } else { return false } }.prefix(8)) }

        var top: [CommandResult] = []
        if let (e, rest) = keywordMatch, let rest, !rest.isEmpty {
            top.append(CommandResult(kind: .search(e, rest), title: rest, subtitle: nil, badge: "Search \(e.name)", favicon: nil, url: nil))
        }
        if let url = Self.urlIfTyped(q) {
            top.append(CommandResult(kind: .url(url), title: url, subtitle: nil, badge: "Open", favicon: nil, url: url))
        }

        let words = q.lowercased().split(separator: " ")
        let scored: [(Int, CommandResult)] = index.compactMap { r in
            let title = r.title.lowercased(), sub = (r.subtitle ?? "").lowercased()
            guard words.allSatisfy({ title.contains($0) || sub.contains($0) }) else { return nil }
            var score = 0
            if title.hasPrefix(words[0]) { score += 30 }
            if words.allSatisfy({ title.contains($0) }) { score += 20 }
            switch r.kind {
            case .openTab: score += 10
            case .saved: score += 6
            default: break
            }
            return (score, r)
        }
        let matches = scored.sorted { $0.0 > $1.0 }.prefix(7).map(\.1)

        let fallback = model.store.library.searchEngines.first ?? SearchEngine.defaults[0]
        let search = CommandResult(kind: .search(fallback, q), title: q, subtitle: nil, badge: "Search \(fallback.name)", favicon: nil, url: nil)
        // A typed URL or keyword search goes first; otherwise the best match, then a web search.
        return top.isEmpty ? (matches.isEmpty ? [search] : [matches[0], search] + matches.dropFirst()) : top + matches + [search]
    }

    static func urlIfTyped(_ s: String) -> String? {
        if s.contains(" ") { return nil }
        if s.hasPrefix("http://") || s.hasPrefix("https://") || s.hasPrefix("chrome://") || s.hasPrefix("file://") { return s }
        if s.hasPrefix("localhost") { return "http://" + s }
        let host = s.split(separator: "/").first.map(String.init) ?? s
        if host.contains("."), let tld = host.split(separator: ".").last, tld.count >= 2, tld.allSatisfy(\.isLetter) {
            return "https://" + s
        }
        return nil
    }

    // MARK: Actions

    func run(_ r: CommandResult) {
        close()
        switch r.kind {
        case .openTab(let window, let tab):
            model.activate(tab: tab, in: window)
        case .saved(let id):
            model.open(itemID: id)
        case .url(let url):
            go(url)
        case .search(let engine, let q):
            if let url = engine.url(for: q) { go(url.absoluteString) }
        }
    }

    private func go(_ url: String) {
        if newTab { model.openURL(url) } else { model.navigateActiveTab(url) }
    }

    /// Tab: turn a typed keyword into a search engine chip (like Chrome's site search).
    func acceptKeyword() -> Bool {
        guard let (e, rest) = keywordMatch, rest == nil || rest!.isEmpty else { return false }
        engine = e
        query = ""
        selection = 0
        return true
    }
}

struct CommandResult {
    enum Kind {
        case openTab(WindowKey, LiveTab)
        case saved(UUID)
        case url(String)
        case search(SearchEngine, String)
    }
    let kind: Kind
    let title: String
    let subtitle: String?
    let badge: String
    let favicon: String?
    let url: String?
}

struct CommandBarView: View {
    @Environment(CommandBarController.self) private var bar
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var bar = bar
        let results = bar.results
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let engine = bar.engine {
                    Text(engine.name)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.2), in: Capsule())
                } else {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                }
                TextField(bar.engine == nil ? "Search or enter URL…" : "Search \(bar.engine!.name)…", text: $bar.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
                    .onSubmit { if results.indices.contains(bar.selection) { bar.run(results[bar.selection]) } }
                    .onKeyPress(.tab) { bar.acceptKeyword() ? .handled : .ignored }
                    .onKeyPress(.downArrow) { bar.selection = min(bar.selection + 1, max(0, results.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { bar.selection = max(bar.selection - 1, 0); return .handled }
                    .onKeyPress(.escape) { bar.close(); return .handled }
                    .onKeyPress(.delete) {
                        if bar.query.isEmpty && bar.engine != nil { bar.engine = nil; return .handled }
                        return .ignored
                    }
                    .onChange(of: bar.query) { bar.selection = 0 }
                if let (e, rest) = bar.keywordMatch, rest == nil {
                    Text("Tab to search \(e.name)").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 54)

            if !results.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.offset) { i, r in
                                ResultRow(result: r, selected: i == bar.selection)
                                    .id(i)
                                    .onTapGesture { bar.run(r) }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: bar.selection) { _, s in proxy.scrollTo(s) }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(VisualEffect())
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.separator, lineWidth: 0.5))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { focused = true }
        .onChange(of: bar.openCount) { focused = true }
    }
}

private struct ResultRow: View {
    let result: CommandResult
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            switch result.kind {
            case .search: Image(systemName: "magnifyingglass").frame(width: 16).foregroundStyle(.secondary)
            case .url where result.favicon == nil: Image(systemName: "globe").frame(width: 16).foregroundStyle(.secondary)
            default: FaviconView(favicon: result.favicon, pageURL: result.url)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(result.title).lineLimit(1)
                if let sub = result.subtitle {
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            Text(result.badge).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: result.subtitle == nil ? 32 : 42)
        .background(selected ? AnyShapeStyle(Color.accentColor.opacity(0.22)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}
