import SwiftUI

/// Arc-style sidebar for the focused Chrome window.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarController.self) private var sidebar

    var body: some View {
        let space = model.currentSpace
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
                }
                .scrollIndicators(.never)
            } else {
                ContentUnavailableView("No spaces", systemImage: "square.stack", description: Text("Add a space below."))
            }
            StatusBanner()
            SpaceSwitcher()
        }
        .background(SpaceBackground(colorHex: space?.colorHex))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .trailing) { ResizeHandle() }
        .padding(sidebar.mode == .docked ? 0 : 4)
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

private struct SpaceBackground: View {
    let colorHex: String?
    var body: some View {
        ZStack {
            VisualEffect()
            if let c = colorHex.flatMap(Color.init(hex:)) {
                LinearGradient(colors: [c.opacity(0.35), c.opacity(0.15)], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

private struct ResizeHandle: View {
    @Environment(SidebarController.self) private var sidebar
    @State private var start: CGFloat?
    var body: some View {
        Color.clear
            .frame(width: 5)
            .contentShape(Rectangle())
            .onHover { inside in inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if start == nil { start = sidebar.width }
                    sidebar.width = min(480, max(180, (start ?? 260) + v.translation.width))
                }
                .onEnded { _ in start = nil })
    }
}

// MARK: - Top bar

private struct TopBar: View {
    @Environment(AppModel.self) private var model
    @Environment(SidebarController.self) private var sidebar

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
            }
            .buttonStyle(.borderless)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.top, 10)

            Button {
                model.onShowCommandBar?(false)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                    Text(currentHost).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var currentHost: String {
        guard let tab = model.currentLiveWindow?.activeTab else { return "Search or enter URL" }
        if let u = URL(string: tab.url), u.scheme?.hasPrefix("http") == true { return u.shortHost + u.path() }
        return tab.displayTitle
    }
}

// MARK: - Favorites

private struct FavoritesGrid: View {
    @Environment(AppModel.self) private var model
    let profile: String
    @State private var targeted = false

    var body: some View {
        let favorites = model.store.library.favorites[profile]?.allTabs ?? []
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], spacing: 6) {
            ForEach(favorites) { item in
                FavoriteTile(item: item, profile: profile)
            }
        }
        .frame(minHeight: favorites.isEmpty ? 6 : nil)
        .padding(.bottom, 10)
        .background(targeted ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .dropDestination(for: String.self) { items, _ in
            model.drop(items, to: .favorites(profile))
        } isTargeted: { targeted = $0 }
    }
}

private struct FavoriteTile: View {
    @Environment(AppModel.self) private var model
    let item: SidebarItem
    let profile: String

    var body: some View {
        let live = model.liveFavoriteTab(item.id, profile: profile)
        let active = live.map { $0.0 == model.currentWindow && $0.1.active } ?? false
        Button {
            model.open(itemID: item.id)
        } label: {
            FaviconView(favicon: live?.1.favIconUrl.nonEmpty ?? item.faviconURL, pageURL: item.url, size: 20)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(active ? AnyShapeStyle(.background.opacity(0.9)) : AnyShapeStyle(.quaternary.opacity(0.5)),
                            in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    if live != nil && !active { Circle().fill(.secondary).frame(width: 3, height: 3).padding(.bottom, 4) }
                }
        }
        .buttonStyle(.plain)
        .help(item.title)
        .draggable(AppModel.payload(item: item.id))
        .contextMenu { ItemMenu(item: item) }
    }
}

// MARK: - Space header

private struct SpaceHeader: View {
    @Environment(AppModel.self) private var model
    let space: Space
    @State private var renaming = false
    @State private var name = ""
    @State private var emojiPicker = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Button { emojiPicker = true } label: { Text(space.emoji).font(.system(size: 14)) }
                .buttonStyle(.plain)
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
                Text(space.name)
                    .lineLimit(1)
                    .onTapGesture(count: 2) { startRename() }
            }
            Spacer()
            Menu {
                SpaceMenu(space: space, rename: startRename)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .contextMenu { SpaceMenu(space: space, rename: startRename) }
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

    var body: some View {
        if let rename { Button("Rename Space", action: rename) }
        Button("New Folder") { model.newFolder(in: space.id) }
        if model.titleTidyingAvailable {
            Button("Tidy All Titles") { model.tidyAllTitles(in: space.id) }
        }
        Menu("Color") {
            Button("None") { model.store.updateSpace(space.id) { $0.colorHex = nil } }
            ForEach(Color.spacePalette, id: \.self) { hex in
                Button(Color.paletteName(hex)) { model.store.updateSpace(space.id) { $0.colorHex = hex } }
            }
        }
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
    }
}

// MARK: - Pinned items

/// The space's saved tree, flattened to visible rows so the lazy stack only builds what's on screen.
private struct PinnedSection: View {
    @Environment(AppModel.self) private var model
    let space: Space
    @State private var targeted = false

    private struct Row: Identifiable { let item: SidebarItem; let depth: Int; var id: UUID { item.id } }

    private func rows(_ items: [SidebarItem], depth: Int = 0) -> [Row] {
        items.flatMap { item -> [Row] in
            var out = [Row(item: item, depth: depth)]
            if item.isFolder, item.isExpanded { out += rows(item.children ?? [], depth: depth + 1) }
            return out
        }
    }

    var body: some View {
        ForEach(rows(space.items)) { row in
            ItemRow(item: row.item, depth: row.depth, spaceID: space.id)
        }
        // Drop zone at the end of the pinned list.
        Color.clear
            .frame(height: space.items.isEmpty ? 30 : 8)
            .overlay {
                if space.items.isEmpty {
                    Text("Drag tabs here to save them").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .background(targeted ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 4))
            .dropDestination(for: String.self) { items, _ in
                model.drop(items, to: .space(space.id))
            } isTargeted: { targeted = $0 }
    }
}

private struct ItemRow: View {
    @Environment(AppModel.self) private var model
    let item: SidebarItem
    let depth: Int
    let spaceID: UUID
    @State private var hovering = false
    @State private var targeted = false
    @State private var renaming = false
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        let live = item.isFolder ? nil : model.liveTab(for: item.id, in: model.currentWindow)
        let active = live?.active == true
        HStack(spacing: 8) {
            if item.isFolder {
                Image(systemName: item.isExpanded ? "folder" : "folder.fill")
                    .font(.system(size: 12))
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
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
                model.store.updateItem(item.id) { $0.isExpanded.toggle() }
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
            if model.titleTidyingAvailable {
                Button("Tidy Title") { model.tidyTitle(item.id, force: true) }
            }
            if item.originalTitle != nil && item.originalTitle != item.title {
                Button("Use Page Title") { model.restoreOriginalTitle(item.id) }
            }
        }
        if item.isFolder {
            Button(item.isExpanded ? "Collapse" : "Expand") { model.store.updateItem(item.id) { $0.isExpanded.toggle() } }
        }
        Divider()
        Button(item.isFolder ? "Delete Folder" : "Remove from Sidebar", role: .destructive) { model.unpin(itemID: item.id) }
    }
}

// MARK: - Today tabs

private struct TodaySection: View {
    @Environment(AppModel.self) private var model
    @State private var targeted = false

    var body: some View {
        let tabs = model.todayTabs
        HStack {
            Rectangle().fill(.quaternary).frame(height: 1)
            Button {
                model.clearToday()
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
            ForEach(tabs) { tab in
                TabRow(tab: tab)
            }
        }
        .frame(minHeight: 40, alignment: .top)
        .background(targeted ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .dropDestination(for: String.self) { items, _ in
            model.dropOnToday(items)
        } isTargeted: { targeted = $0 }
    }
}

private struct TabRow: View {
    @Environment(AppModel.self) private var model
    let tab: LiveTab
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
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(tab.active ? AnyShapeStyle(.background.opacity(0.9)) : (hovering ? AnyShapeStyle(.quaternary.opacity(0.6)) : AnyShapeStyle(.clear)),
                    in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.activate(tab: tab) }
        .draggable(AppModel.payload(tab: tab)) {
            Label(tab.displayTitle, systemImage: "link").padding(6)
        }
        .contextMenu {
            Button("Save to Space") { model.pin(tab: tab) }
            if let p = model.currentProfile {
                Button("Add to Favorites") { model.pin(tab: tab, to: .favorites(p)) }
            }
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
    @State private var hoverID: UUID?

    var body: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(model.store.library.spaces) { space in
                        let current = space.id == model.currentSpace?.id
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

    static let spacePalette = ["#E5484D", "#F76B15", "#FFC53D", "#46A758", "#12A594", "#0090FF", "#6E56CF", "#D6409F", "#8D8D8D"]

    static func paletteName(_ hex: String) -> String {
        ["#E5484D": "Red", "#F76B15": "Orange", "#FFC53D": "Yellow", "#46A758": "Green", "#12A594": "Teal",
         "#0090FF": "Blue", "#6E56CF": "Purple", "#D6409F": "Pink", "#8D8D8D": "Gray"][hex] ?? hex
    }
}
