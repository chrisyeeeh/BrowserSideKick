import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Arc-style sidebar for the focused Chrome window.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarController.self) private var sidebar
    @Environment(\.sidebarWindow) private var fixedWindow
    @Namespace private var rows

    var body: some View {
        let key = model.sidebarKey(fixedWindow)
        let space = model.space(for: fixedWindow)
        VStack(spacing: 0) {
            TopBar()
            if let space {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        FavoritesGrid(profile: space.profileDir)
                        SpaceHeader(space: space)
                        PinnedSection(space: space)
                        TodaySection()
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                    // Rows glide between Today, Pinned and Favorites when they move; titles and
                    // favicons updating don't change the key, so they don't animate.
                    .animation(Motion.rows, value: LayoutKey(model: model, space: space, window: key))
                }
                .scrollIndicators(.never)
                .id(space.id)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 8)), removal: .opacity))
            } else {
                ContentUnavailableView("No spaces", systemImage: "square.stack", description: Text("Add a space below."))
            }
            StatusBanner()
            SpaceSwitcher()
        }
        .animation(Motion.space, value: space?.id)
        .environment(\.rowNamespace, rows)
        .background(SpaceBackground(space: space).animation(Motion.space, value: space?.colorHex))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .trailing) { ResizeHandle() }
        .padding(sidebar.mode == .docked ? 0 : 4)
    }
}

/// The sidebar beside a Chrome window that isn't focused: the same view for that window, where a
/// click brings the window forward (and its sidebar becomes the live one).
struct InactiveSidebar: View {
    @Environment(AppModel.self) private var model
    let key: WindowKey

    var body: some View {
        SidebarView()
            .environment(\.sidebarWindow, key)
            .overlay {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.focus(window: key) }
            }
    }
}

// MARK: - Motion

/// The sidebar's animation curves, in one place so the motion feels of a piece.
enum Motion {
    /// Rows moving, appearing or folding.
    static let rows = Animation.spring(response: 0.32, dampingFraction: 0.86)
    /// Switching spaces.
    static let space = Animation.easeInOut(duration: 0.22)
    /// Hover and press feedback.
    static let hover = Animation.easeOut(duration: 0.12)
    /// A row arriving or leaving on its own (no partner to morph from).
    static let rowTransition = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)),
        removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
}

/// What the sidebar's structure looks like; animating on this skips content-only updates.
private struct LayoutKey: Hashable {
    var favorites: [UUID]
    var pinned: [UUID]
    var collapsed: Bool
    var today: [String]

    init(model: AppModel, space: Space, window: WindowKey?) {
        favorites = model.store.library.favorites[space.profileDir]?.allTabs.map(\.id) ?? []
        pinned = PinnedSection.visibleRows(space, model: model, window: window).map(\.id)
        collapsed = space.isCollapsed
        // Groups folding and tabs joining or leaving groups count as layout changes too.
        today = TodaySection.entries(model: model, window: window).flatMap { entry -> [String] in
            switch entry {
            case .tab(let t): ["tab-\(t.id)"]
            case .group(let g, let tabs, let folded): ["group-\(g.id)"] + (folded ? [] : tabs.map { "tab-\($0.id)" })
            }
        }
    }
}

private struct SidebarWindowKey: EnvironmentKey {
    static let defaultValue: WindowKey? = nil
}

private struct RowNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// The Chrome window a sidebar belongs to; nil follows the focused window.
    var sidebarWindow: WindowKey? {
        get { self[SidebarWindowKey.self] }
        set { self[SidebarWindowKey.self] = newValue }
    }

    /// Shared so a tab's row can morph between Today, Pinned and Favorites.
    var rowNamespace: Namespace.ID? {
        get { self[RowNamespaceKey.self] }
        set { self[RowNamespaceKey.self] = newValue }
    }
}

extension AppModel {
    /// The window a sidebar shows: its own, or the focused one.
    func sidebarKey(_ fixed: WindowKey?) -> WindowKey? { fixed ?? currentWindow }
}

extension View {
    /// Ties a view to a live Chrome tab so it morphs wherever that tab shows up next.
    @ViewBuilder
    func matchedTab(_ id: String, in ns: Namespace.ID?) -> some View {
        if let ns { matchedGeometryEffect(id: id, in: ns) } else { self }
    }
}

// MARK: - Background

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}


/// Drag the sidebar's right edge to resize it; double-click the edge for the default width.
private struct ResizeHandle: View {
    @Environment(SidebarController.self) private var sidebar
    @State private var start: CGFloat?
    @State private var hovering = false
    var body: some View {
        let range = SidebarController.widthRange
        Color.clear
            .frame(width: 6)
            .overlay(alignment: .trailing) {
                // A faint grip line shows where to grab.
                Capsule()
                    .fill(.secondary.opacity(hovering || start != nil ? 0.5 : 0))
                    .frame(width: 2, height: 36)
                    .padding(.trailing, 1)
            }
            .contentShape(Rectangle())
            .onHover { inside in
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .animation(Motion.hover, value: hovering)
            .onTapGesture(count: 2) { sidebar.width = SidebarController.defaultWidth }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if start == nil { start = sidebar.width }
                    sidebar.width = min(range.upperBound, max(range.lowerBound, (start ?? SidebarController.defaultWidth) + v.translation.width))
                }
                .onEnded { _ in start = nil })
            .help("Drag to resize. Double-click for the default width.")
    }
}

/// A quick width control: a slider plus a few sizes to snap to.
private struct WidthPopover: View {
    @Bindable var sidebar: SidebarController
    private let presets: [(String, CGFloat)] = [("Narrow", 220), ("Default", SidebarController.defaultWidth), ("Wide", 340)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SidebarWidthControl(sidebar: sidebar)
            HStack(spacing: 6) {
                ForEach(presets, id: \.0) { preset in
                    Button(preset.0) { withAnimation(Motion.space) { sidebar.width = preset.1 } }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .tint(abs(sidebar.width - preset.1) < 1 ? Color.accentColor : nil)
                }
            }
        }
        .padding(14)
        .frame(width: 250)
    }
}

// MARK: - Top bar

private struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.sidebarWindow) private var fixedWindow
    @Environment(SidebarController.self) private var sidebar
    @State private var adjustingWidth = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Button {
                    sidebar.toggleMode()
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .help(sidebar.mode == .docked ? "Hide sidebar (peek from the left edge)" : "Keep sidebar open")
                Spacer()
                Button {
                    adjustingWidth.toggle()
                } label: {
                    Image(systemName: "arrow.left.and.right")
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .help("Sidebar width")
                .popover(isPresented: $adjustingWidth, arrowEdge: .bottom) {
                    WidthPopover(sidebar: sidebar)
                }
                .onChange(of: adjustingWidth) { _, open in model.isInteracting = open }
                Menu {
                    Button("New Tab…") { model.onShowCommandBar?(true) }
                    Menu("New Space") {
                        ForEach(model.chromeProfiles) { p in
                            Button("In “\(p.name)”") {
                                let s = model.store.addSpace(name: "New Space", emoji: "✨", profileDir: p.directory)
                                model.switchTo(space: s.id)
                            }
                        }
                    }
                    Button("Archived Spaces…") { model.showArchive() }
                    Divider()
                    Button(sidebar.mode == .docked ? "Hide Sidebar" : "Keep Sidebar Open") { sidebar.toggleMode() }
                    Button("Setup Guide…") { model.showSetupGuide() }
                    Button("Settings…") { model.showSettings() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(width: 22, height: 18)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("BrowserSideKick menu")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.top, 10)

            HStack(spacing: 0) {
                Button {
                    model.onShowCommandBar?(false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                        Text(currentHost).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8)
                    .frame(height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if hasWebPage {
                    CopyURLButton { model.copyActiveURL(in: model.sidebarKey(fixedWindow)) }
                        .padding(.trailing, 3)
                }
            }
            .font(.system(size: 12))
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var hasWebPage: Bool {
        guard let key = model.sidebarKey(fixedWindow), let url = model.liveWindow(key)?.activeTab?.url else { return false }
        return !url.isEmpty
    }

    private var currentHost: String {
        guard let key = model.sidebarKey(fixedWindow), let tab = model.liveWindow(key)?.activeTab else { return "Search or enter URL" }
        if let u = URL(string: tab.url), u.scheme?.hasPrefix("http") == true { return u.shortHost + u.path() }
        return tab.displayTitle
    }
}

/// Copies the active tab's URL, with a checkmark for a moment to say it worked.
private struct CopyURLButton: View {
    let copy: () -> Bool
    @State private var copied = false
    @State private var hovering = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
            guard copy() else { return }
            withAnimation(Motion.hover) { copied = true }
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(for: .seconds(1.4))
                guard !Task.isCancelled else { return }
                withAnimation(Motion.hover) { copied = false }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "link")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(copied ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24, height: 22)
                .background(hovering ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .help(copied ? "Copied" : "Copy URL")
    }
}

// MARK: - Favorites

/// The favorites icon grid. Columns and the most rows shown come from Settings; when there are
/// more favorites than fit, the last tile becomes "+N" and unfolds the rest.
private struct FavoritesGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarController.self) private var sidebar
    let profile: String
    @State private var targeted = false
    @State private var dropTarget: UUID?
    @State private var expanded = false

    static let spacing: CGFloat = 6
    static let minTile: CGFloat = 52

    var body: some View {
        let favorites = model.store.library.favorites[profile]?.allTabs ?? []
        let columns = columnCount
        let height = tileHeight(columns: columns)
        let limit = sidebar.favoriteRows > 0 ? sidebar.favoriteRows * columns : Int.max
        let overflow = favorites.count > limit
        let shown = overflow && !expanded ? Array(favorites.prefix(max(0, limit - 1))) : favorites
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns), spacing: Self.spacing) {
            ForEach(shown) { item in
                FavoriteTile(item: item, profile: profile, height: height, dropTarget: $dropTarget)
            }
            if overflow {
                MoreTile(hidden: favorites.count - shown.count, height: height) {
                    withAnimation(Motion.rows) { expanded.toggle() }
                }
            }
        }
        .frame(minHeight: favorites.isEmpty ? 6 : nil)
        .padding(.bottom, 10)
        .background(targeted ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
        // Dropped between tiles or on empty space: add at the end. A favorite dragged within the
        // grid has already moved into place, so leave it there.
        .dropDestination(for: String.self) { items, _ in
            if items.allSatisfy({ Self.favoriteID(in: $0).map { model.isTopLevelFavorite($0, profile: profile) } ?? false }) { return true }
            return model.drop(items, to: .favorites(profile))
        } isTargeted: { targeted = $0 && !Self.isDraggingFavorite(model: model, profile: profile) }
    }

    /// Fixed columns from Settings, or as many 52 pt tiles as fit.
    private var columnCount: Int {
        if sidebar.favoriteColumns > 0 { return sidebar.favoriteColumns }
        return max(1, Int((contentWidth + Self.spacing) / (Self.minTile + Self.spacing)))
    }

    /// The grid's width: the sidebar less its own padding.
    private var contentWidth: CGFloat { sidebar.width - 16 - (sidebar.mode == .docked ? 0 : 8) }

    /// Fewer columns make wider tiles; they grow taller with them so big tiles stay tile-shaped.
    private func tileHeight(columns: Int) -> CGFloat {
        guard sidebar.favoriteColumns > 0 else { return 40 }
        let w = (contentWidth - Self.spacing * CGFloat(columns - 1)) / CGFloat(columns)
        return min(76, max(36, (w * 0.66).rounded()))
    }

    static func favoriteID(in payload: String) -> UUID? {
        payload.hasPrefix("item:") ? UUID(uuidString: String(payload.dropFirst(5))) : nil
    }

    /// Whether the drag in progress is one of this profile's favorites, read off the drag pasteboard.
    static func isDraggingFavorite(model: AppModel, profile: String) -> Bool {
        draggedFavorite(model: model, profile: profile) != nil
    }

    static func draggedFavorite(model: AppModel, profile: String) -> UUID? {
        guard let payload = NSPasteboard(name: .drag).string(forType: .string),
              let id = favoriteID(in: payload), model.isTopLevelFavorite(id, profile: profile) else { return nil }
        return id
    }
}

private struct FavoriteTile: View {
    @Environment(AppModel.self) private var model
    @Environment(\.rowNamespace) private var ns
    @Environment(\.sidebarWindow) private var fixedWindow
    @State private var hovering = false
    let item: SidebarItem
    let profile: String
    var height: CGFloat = 40
    @Binding var dropTarget: UUID?

    var body: some View {
        let live = model.liveFavoriteTab(item.id, profile: profile)
        let active = live.map { $0.0 == model.sidebarKey(fixedWindow) && $0.1.active } ?? false
        Button {
            model.open(itemID: item.id)
        } label: {
            FaviconView(favicon: live?.1.favIconUrl.nonEmpty ?? item.faviconURL, pageURL: item.url,
                        size: min(30, max(20, (height * 0.42).rounded())))
                .frame(maxWidth: .infinity, minHeight: height)
                .background(active ? AnyShapeStyle(.background.opacity(0.9)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                            in: RoundedRectangle(cornerRadius: height > 48 ? 10 : 8))
                .overlay(alignment: .bottom) {
                    if live != nil && !active { Circle().fill(.secondary).frame(width: 3, height: 3).padding(.bottom, 4) }
                }
                .overlay(alignment: .leading) {
                    // Where a tab dragged in from the list will land.
                    if dropTarget == item.id {
                        Capsule().fill(Color.accentColor).frame(width: 3).padding(.vertical, 6).offset(x: -4.5)
                    }
                }
                .scaleEffect(hovering ? 1.04 : 1)
                .matchedTab(live.map { "tab-\($0.1.id)" } ?? "item-\(item.id)", in: ns)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.hover, value: dropTarget)
        .transition(Motion.rowTransition)
        .help(item.title)
        .draggable(AppModel.payload(item: item.id))
        .onDrop(of: [.text], delegate: FavoriteDropDelegate(target: item.id, profile: profile, model: model, dropTarget: $dropTarget))
        .contextMenu { ItemMenu(item: item) }
    }
}

/// Reordering favorites live: a dragged favorite takes a tile's place as soon as the pointer
/// reaches it, so the grid makes way while you drag, like the Dock, and letting go just leaves it
/// there. Tabs and saved items dragged in from the list land before the tile.
private struct FavoriteDropDelegate: DropDelegate {
    let target: UUID
    let profile: String
    let model: AppModel
    @Binding var dropTarget: UUID?

    func dropEntered(info: DropInfo) {
        if let id = FavoritesGrid.draggedFavorite(model: model, profile: profile) {
            guard id != target else { return }
            withAnimation(Motion.rows) { model.reorderFavorite(id, onto: target, profile: profile) }
        } else {
            dropTarget = target
        }
    }

    func dropExited(info: DropInfo) {
        if dropTarget == target { dropTarget = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dropTarget = nil
        if FavoritesGrid.draggedFavorite(model: model, profile: profile) != nil { return true }   // already in place
        if let payload = NSPasteboard(name: .drag).string(forType: .string) {
            return withAnimation(Motion.rows) { model.drop([payload], to: .favorites(profile), before: target) }
        }
        // The drag pasteboard had no plain string: read the payload from the drop itself.
        let providers = info.itemProviders(for: [.text])
        let model = model, profile = profile, target = target
        for provider in providers {
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = (object as? NSString).map({ $0 as String }) else { return }
                Task { @MainActor in
                    withAnimation(Motion.rows) { _ = model.drop([payload], to: .favorites(profile), before: target) }
                }
            }
        }
        return !providers.isEmpty
    }
}

/// The last tile when favorites overflow the row limit: "+N" unfolds the rest, a chevron folds them.
private struct MoreTile: View {
    let hidden: Int
    let height: CGFloat
    let toggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: toggle) {
            Group {
                if hidden > 0 {
                    Text("+\(hidden)").font(.system(size: 13, weight: .semibold).monospacedDigit())
                } else {
                    Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold))
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(.quaternary.opacity(hovering ? 0.7 : 0.3), in: RoundedRectangle(cornerRadius: height > 48 ? 10 : 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .help(hidden > 0 ? "Show \(hidden) more" : "Show fewer")
    }
}

// MARK: - Space header

private struct SpaceHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarController.self) private var sidebar
    let space: Space
    @State private var customizing = false
    @State private var renaming = false
    @State private var name = ""
    @State private var emojiPicker = false
    @State private var hovering = false
    @State private var targeted = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Button { emojiPicker = true } label: { Text(space.emoji).font(.system(size: 14)) }
                .buttonStyle(.plain)
                .help("Change emoji")
                .popover(isPresented: $emojiPicker) {
                    EmojiPicker(emoji: space.emoji) { e in model.store.updateSpace(space.id) { $0.emoji = e } }
                }
                .onChange(of: emojiPicker) { _, open in model.isInteracting = open }
            if renaming {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { commit() }
                    .onExitCommand { renaming = false }
                    .onAppear { focused = true }
            } else {
                Text(space.name).lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(space.isCollapsed ? 0 : 90))
                    .opacity(hovering || space.isCollapsed ? 0.8 : 0)
                if space.isCollapsed, !space.items.isEmpty {
                    Text("\(space.items.allTabs.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
            }
            Spacer(minLength: 4)
            Menu {
                SpaceMenu(space: space, rename: startRename, customize: { customizing = true })
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 22, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering ? 1 : 0.55)
            .help("Space options")
            .popover(isPresented: $customizing, arrowEdge: .trailing) {
                SpaceThemePicker(spaceID: space.id, sidebar: sidebar)
            }
            .onChange(of: customizing) { _, open in model.isInteracting = open }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .frame(height: 30)
        .background(hovering || targeted ? AnyShapeStyle(.quaternary.opacity(targeted ? 0.9 : 0.5)) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .animation(Motion.rows, value: space.isCollapsed)
        .onTapGesture { if !renaming { toggleFurl() } }
        .help(space.isCollapsed ? "Show saved tabs" : "Fold saved tabs away")
        .dropDestination(for: String.self) { items, _ in
            model.drop(items, to: .space(space.id))
        } isTargeted: { targeted = $0 }
        .contextMenu { SpaceMenu(space: space, rename: startRename, customize: { customizing = true }) }
    }

    private func toggleFurl() {
        withAnimation(Motion.rows) {
            model.store.updateSpace(space.id) { $0.pinnedCollapsed = !$0.isCollapsed }
        }
    }

    private func startRename() { name = space.name; renaming = true }
    private func commit() {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { model.store.updateSpace(space.id) { $0.name = n } }
        renaming = false
    }
}

struct SpaceMenu: View {
    @Environment(AppModel.self) private var model
    let space: Space
    var rename: (() -> Void)?
    var customize: (() -> Void)?

    var body: some View {
        if let rename { Button("Rename Space", action: rename) }
        Button(space.isCollapsed ? "Show Saved Tabs" : "Fold Saved Tabs") {
            withAnimation(Motion.rows) { model.store.updateSpace(space.id) { $0.pinnedCollapsed = !$0.isCollapsed } }
        }
        Button("New Folder") { model.newFolder(in: space.id) }
        if model.titleTidyingAvailable {
            Button("Tidy All Titles") { model.tidyAllTitles(in: space.id) }
        }
        if let customize { Button("Customize Space…", action: customize) }
        Menu("Chrome Profile: \(model.profileName(space.profileDir))") {
            ForEach(model.linkableProfiles) { p in
                Toggle(isOn: Binding(get: { space.profileDir == p.directory },
                                     set: { if $0 { model.link(space: space.id, toProfile: p.directory) } })) {
                    Text(p.name)
                    Text(model.bridge.isConnected(p.directory) ? (p.email.isEmpty ? p.directory : p.email) : "Not connected")
                }
            }
            Divider()
            Button("Manage Profiles…") { model.showSettings() }
        }
        Divider()
        Button("Archive Space…") { model.archive(space: space.id) }
            .disabled(model.store.library.spaces.count <= 1)
        Divider()
        Button("Settings…") { model.showSettings() }
    }
}

// MARK: - Pinned items

/// The space's saved tree, flattened to visible rows so the lazy stack only builds what's on screen.
private struct PinnedSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.sidebarWindow) private var fixedWindow
    let space: Space
    @State private var targeted = false

    struct Row: Identifiable { let item: SidebarItem; let depth: Int; var id: UUID { item.id } }

    /// Rows to show. A furled space keeps only its active tab visible, like Arc.
    static func visibleRows(_ space: Space, model: AppModel, window: WindowKey?) -> [Row] {
        func walk(_ items: [SidebarItem], _ depth: Int) -> [Row] {
            items.flatMap { item -> [Row] in
                var out = [Row(item: item, depth: depth)]
                if item.isFolder, item.isExpanded { out += walk(item.children ?? [], depth + 1) }
                return out
            }
        }
        guard space.isCollapsed else { return walk(space.items, 0) }
        return space.items.allTabs
            .filter { model.liveTab(for: $0.id, in: model.sidebarKey(window))?.active == true }
            .map { Row(item: $0, depth: 0) }
    }

    var body: some View {
        ForEach(Self.visibleRows(space, model: model, window: fixedWindow)) { row in
            ItemRow(item: row.item, depth: row.depth, spaceID: space.id)
                .transition(Motion.rowTransition)
        }
        if !space.isCollapsed {
            // Drop zone at the end of the pinned list.
            Color.clear
                .frame(height: space.items.isEmpty ? 30 : 8)
                .overlay {
                    if space.items.isEmpty {
                        Text("Drag tabs here to save them").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .background(targeted ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .animation(Motion.hover, value: targeted)
                .dropDestination(for: String.self) { items, _ in
                    model.drop(items, to: .space(space.id))
                } isTargeted: { targeted = $0 }
                .transition(.opacity)
        }
    }
}

private struct ItemRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.rowNamespace) private var ns
    @Environment(\.sidebarWindow) private var fixedWindow
    let item: SidebarItem
    let depth: Int
    let spaceID: UUID
    @State private var hovering = false
    @State private var targeted = false
    @State private var renaming = false
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        let live = item.isFolder ? nil : model.liveTab(for: item.id, in: model.sidebarKey(fixedWindow))
        let active = live?.active == true
        HStack(spacing: 8) {
            if item.isFolder {
                Image(systemName: item.isExpanded ? "folder" : "folder.fill")
                    .font(.system(size: 12))
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                    .contentTransition(.symbolEffect(.replace))
            } else {
                FaviconView(favicon: live?.favIconUrl.nonEmpty ?? item.faviconURL, pageURL: item.url)
                    .opacity(live == nil ? 0.75 : 1)
            }
            if renaming {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { commitRename() }
                    .onExitCommand { renaming = false }
                    .onAppear { focused = true }
            } else {
                Text(item.title)
                    .lineLimit(1)
                    .foregroundStyle(live == nil && !item.isFolder ? .secondary : .primary)
            }
            Spacer(minLength: 0)
            if hovering && live != nil {
                Button { model.closeLiveTab(for: item.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10, weight: .semibold))
                    .help("Close tab (stays saved)")
            }
        }
        .font(.system(size: 13))
        .padding(.leading, 8 + CGFloat(depth) * 14)
        .padding(.trailing, 8)
        .frame(height: 30)
        .background(rowBackground(active: active), in: RoundedRectangle(cornerRadius: 7))
        .shadow(color: .black.opacity(active ? 0.06 : 0), radius: 1, y: 0.5)
        .matchedTab(live.map { "tab-\($0.id)" } ?? "item-\(item.id)", in: ns)
        .animation(Motion.hover, value: hovering)
        .animation(Motion.hover, value: targeted)
        .overlay(alignment: .top) {
            if targeted && !item.isFolder { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
        .overlay {
            if targeted && item.isFolder { RoundedRectangle(cornerRadius: 7).stroke(Color.accentColor, lineWidth: 1.5) }
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { startRename() }
        .simultaneousGesture(TapGesture().onEnded {
            if item.isFolder {
                withAnimation(Motion.rows) { model.store.updateItem(item.id) { $0.isExpanded.toggle() } }
            } else {
                model.open(itemID: item.id)
            }
        })
        .draggable(AppModel.payload(item: item.id)) {
            Label(item.title, systemImage: item.isFolder ? "folder" : "link").padding(6)
        }
        .dropDestination(for: String.self) { payloads, _ in
            if item.isFolder {
                model.drop(payloads, to: .space(spaceID), intoFolder: item.id)
            } else {
                model.drop(payloads, to: .space(spaceID), before: item.id)
            }
        } isTargeted: { targeted = $0 }
        .contextMenu { ItemMenu(item: item, rename: startRename) }
    }

    private func rowBackground(active: Bool) -> AnyShapeStyle {
        if active { return AnyShapeStyle(.background.opacity(0.9)) }
        if hovering { return AnyShapeStyle(.quaternary.opacity(0.6)) }
        return AnyShapeStyle(.clear)
    }

    private func startRename() { name = item.title; renaming = true }
    private func commitRename() {
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { model.store.updateItem(item.id) { $0.title = n; $0.titleIsCustom = true } }
        renaming = false
    }
}

struct ItemMenu: View {
    @Environment(AppModel.self) private var model
    let item: SidebarItem
    var rename: (() -> Void)?

    var body: some View {
        if let rename { Button("Rename", action: rename) }
        if !item.isFolder {
            Button("Go Back to Saved URL") { model.resetToSavedURL(item.id) }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.url ?? "", forType: .string)
            }
            if let url = item.url, model.store.location(of: item.id) != .menuBar {
                Button("Pin to Menu Bar") { model.pinToMenuBar(title: item.title, url: url, favicon: item.faviconURL) }
            }
            if model.titleTidyingAvailable {
                Button("Tidy Title") { model.tidyTitle(item.id, force: true) }
            }
            if item.originalTitle != nil && item.originalTitle != item.title {
                Button("Use Page Title") { model.restoreOriginalTitle(item.id) }
            }
        }
        if item.isFolder {
            Button(item.isExpanded ? "Collapse" : "Expand") {
                withAnimation(Motion.rows) { model.store.updateItem(item.id) { $0.isExpanded.toggle() } }
            }
            if case .space? = model.store.location(of: item.id) {
                Button("Convert to Space") {
                    withAnimation(Motion.rows) { _ = model.convertFolderToSpace(item.id) }
                }
            }
        }
        Divider()
        Button(item.isFolder ? "Delete Folder" : "Remove from Sidebar", role: .destructive) {
            withAnimation(Motion.rows) { model.unpin(itemID: item.id) }
        }
    }
}

// MARK: - Today tabs

private struct TodaySection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.sidebarWindow) private var fixedWindow
    @State private var targeted = false

    var body: some View {
        let tabs = model.todayTabs(in: fixedWindow)
        HStack {
            Rectangle().fill(.quaternary).frame(height: 1)
            Button {
                withAnimation(Motion.rows) { model.clearToday() }
            } label: {
                Label("Clear", systemImage: "arrow.down")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(tabs.isEmpty)
            .help("Close all unsaved tabs in this window")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 4)

        Button {
            model.onShowCommandBar?(true)
        } label: {
            Label("New Tab", systemImage: "plus")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        VStack(spacing: 1) {
            ForEach(Self.entries(model: model, window: fixedWindow)) { entry in
                switch entry {
                case .tab(let tab):
                    TabRow(tab: tab).transition(Motion.rowTransition)
                case .group(let group, let members, let folded):
                    if let key = model.sidebarKey(fixedWindow) {
                        TabGroupRow(group: group, tabs: members, window: key, folded: folded)
                            .transition(Motion.rowTransition)
                        if !folded {
                            ForEach(members) { tab in
                                TabRow(tab: tab, depth: 1).transition(Motion.rowTransition)
                            }
                        }
                    }
                }
            }
        }
        .frame(minHeight: 40, alignment: .top)
        .background(targeted ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .dropDestination(for: String.self) { items, _ in
            model.dropOnToday(items)
        } isTargeted: { targeted = $0 }
    }
}

extension TodaySection {
    /// A Today row: a lone tab, or a Chrome tab group with its unsaved tabs.
    enum Entry: Identifiable {
        case tab(LiveTab)
        case group(LiveTabGroup, [LiveTab], folded: Bool)

        var id: String {
            switch self {
            case .tab(let t): "tab-\(t.id)"
            case .group(let g, _, _): "group-\(g.id)"
            }
        }
    }

    /// A window's Today tabs in tab order, with each group's tabs gathered under it. Saved tabs
    /// aren't here (they show above), so a group whose tabs are all saved doesn't show.
    static func entries(model: AppModel, window: WindowKey?) -> [Entry] {
        guard let key = model.sidebarKey(window) else { return [] }
        let groups = Dictionary((model.liveWindow(key)?.groups ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Entry] = []
        var slot: [Int: Int] = [:]   // group id -> index in `out`
        for tab in model.todayTabs(in: key) {
            guard let gid = tab.group, let group = groups[gid] else { out.append(.tab(tab)); continue }
            if let i = slot[gid], case .group(let g, let members, let folded) = out[i] {
                out[i] = .group(g, members + [tab], folded: folded)
            } else {
                slot[gid] = out.count
                out.append(.group(group, [tab], folded: model.isFolded(group, in: key)))
            }
        }
        return out
    }
}

/// A Chrome tab group in Today, drawn like a saved folder (its icon in the group's color).
/// Click to fold; Clear closes its tabs along with the rest of Today.
private struct TabGroupRow: View {
    @Environment(AppModel.self) private var model
    let group: LiveTabGroup
    let tabs: [LiveTab]
    let window: WindowKey
    let folded: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: folded ? "folder.fill" : "folder")
                .font(.system(size: 12))
                .frame(width: 16)
                .foregroundStyle(group.tint)
                .contentTransition(.symbolEffect(.replace))
            Text(group.title.isEmpty ? "Tab Group" : group.title).lineLimit(1)
            Spacer(minLength: 0)
            if folded {
                Text("\(tabs.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
            }
            if hovering {
                Button { withAnimation(Motion.rows) { model.close(tabs: tabs, in: window) } } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10, weight: .semibold))
                    .help("Close the group's tabs")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(hovering ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .onTapGesture { withAnimation(Motion.rows) { model.toggleFold(group, in: window) } }
        .help(folded ? "Show the group's tabs" : "Fold the group away")
        .contextMenu {
            Button(folded ? "Expand" : "Collapse") { withAnimation(Motion.rows) { model.toggleFold(group, in: window) } }
            Button("Save Group as Folder") { withAnimation(Motion.rows) { model.saveGroupAsFolder(group, tabs: tabs, in: window) } }
            Button("Ungroup Tabs") { model.ungroup(tabs, in: window) }
            Divider()
            Button("Close Group") { withAnimation(Motion.rows) { model.close(tabs: tabs, in: window) } }
        }
    }
}

extension LiveTabGroup {
    /// Chrome's group colors, as near as the system palette gets.
    var tint: Color {
        switch color {
        case "blue": .blue
        case "red": .red
        case "yellow": .yellow
        case "green": .green
        case "pink": .pink
        case "purple": .purple
        case "cyan": .cyan
        case "orange": .orange
        default: .gray
        }
    }
}

private struct TabRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.rowNamespace) private var ns
    let tab: LiveTab
    /// Indent: 1 for a tab inside a group.
    var depth = 0
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            FaviconView(favicon: tab.favIconUrl, pageURL: tab.url)
            Text(tab.displayTitle).lineLimit(1)
            Spacer(minLength: 0)
            if tab.audible { Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).foregroundStyle(.secondary) }
            if hovering {
                Button { model.close(tab: tab) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10, weight: .semibold))
            }
        }
        .font(.system(size: 13))
        .padding(.leading, 8 + CGFloat(depth) * 14)
        .padding(.trailing, 8)
        .frame(height: 30)
        .background(tab.active ? AnyShapeStyle(.background.opacity(0.9)) : (hovering ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear)),
                    in: RoundedRectangle(cornerRadius: 7))
        .shadow(color: .black.opacity(tab.active ? 0.06 : 0), radius: 1, y: 0.5)
        .matchedTab("tab-\(tab.id)", in: ns)
        .animation(Motion.hover, value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.activate(tab: tab) }
        .draggable(AppModel.payload(tab: tab)) {
            Label(tab.displayTitle, systemImage: "link").padding(6)
        }
        .contextMenu {
            Button("Save to Space") { withAnimation(Motion.rows) { model.pin(tab: tab) } }
            if let p = model.currentProfile {
                Button("Add to Favorites") { withAnimation(Motion.rows) { model.pin(tab: tab, to: .favorites(p)) } }
            }
            Button("Pin to Menu Bar") { model.pinToMenuBar(tab: tab) }
            Menu("Move to Space") {
                ForEach(model.store.library.spaces.filter { $0.id != model.currentSpace?.id }) { s in
                    Button("\(s.emoji) \(s.name)") { model.move(tab: tab, toSpace: s.id) }
                }
            }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(tab.url, forType: .string)
            }
            Divider()
            Button("Close Tab") { model.close(tab: tab) }
        }
    }
}

// MARK: - Status

private struct StatusBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let err = model.bridge.listenerError ?? model.lastError {
            Text(err)
                .font(.caption)
                .foregroundStyle(.red)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onTapGesture { model.lastError = nil }
        } else if model.bridge.profiles.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Chrome isn't connected").font(.caption.weight(.semibold))
                Text("Add the companion extension to each Chrome profile.")
                    .font(.caption2).foregroundStyle(.secondary)
                Button("Open Setup Guide") { model.showSetupGuide() }.font(.caption)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Space switcher

private struct SpaceSwitcher: View {
    @Environment(AppModel.self) private var model
    @Environment(\.sidebarWindow) private var fixedWindow
    @State private var hoverID: UUID?

    var body: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(model.store.library.spaces) { space in
                        let current = space.id == model.space(for: fixedWindow)?.id
                        Button {
                            model.switchTo(space: space.id)
                        } label: {
                            Text(space.emoji)
                                .font(.system(size: current ? 15 : 13))
                                .frame(width: 28, height: 28)
                                .background(current ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: Circle())
                                .opacity(current || hoverID == space.id ? 1 : 0.6)
                        }
                        .buttonStyle(.plain)
                        .help(space.name)
                        .onHover { hoverID = $0 ? space.id : nil }
                        .dropDestination(for: String.self) { items, _ in
                            items.compactMap { p in p.hasPrefix("tab:") ? Int(p.dropFirst(4)) : nil }
                                .compactMap { id in model.currentLiveWindow?.tabs.first { $0.id == id } }
                                .forEach { model.move(tab: $0, toSpace: space.id) }
                            return true
                        }
                        .contextMenu { SpaceMenu(space: space) }
                    }
                }
            }
            .scrollIndicators(.never)
            Menu {
                ForEach(model.chromeProfiles) { p in
                    Button("New Space in “\(p.name)”") {
                        let s = model.store.addSpace(name: "New Space", emoji: "✨", profileDir: p.directory)
                        model.switchTo(space: s.id)
                    }
                }
                Divider()
                Button("Archived Spaces…") { model.showArchive() }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .onAppear { model.reloadChromeProfiles() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
    }
}

// MARK: - Emoji picker

struct EmojiPicker: View {
    let emoji: String
    let onPick: (String) -> Void
    @State private var custom = ""
    @Environment(\.dismiss) private var dismiss

    private static let choices = Array("🏠💼🚀🎨📚🧠🌍✈️🎵🎮🛒💡🔬📈🧾⚖️🤖🌱🍳🏋️❤️⭐️🔥🌊🌙☀️🎯📝📦🧩🗂️🛠️🎬📷🏝️🇪🇸🇺🇸🎓💬📜").map(String.init)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(28)), count: 8), spacing: 4) {
                ForEach(Self.choices, id: \.self) { e in
                    Button(e) { onPick(e); dismiss() }
                        .buttonStyle(.plain)
                        .font(.system(size: 18))
                        .frame(width: 28, height: 28)
                        .background(e == emoji ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            HStack {
                TextField("Any emoji (⌃⌘Space)", text: $custom)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { pickCustom() }
                Button("Use") { pickCustom() }.disabled(custom.isEmpty)
            }
        }
        .padding(12)
        .frame(width: 270)
    }

    private func pickCustom() {
        guard let first = custom.first else { return }
        onPick(String(first))
        dismiss()
    }
}

// MARK: - Helpers

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension Color {
    nonisolated init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
