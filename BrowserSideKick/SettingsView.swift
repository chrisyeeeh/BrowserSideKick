import SwiftUI

/// Settings, laid out like System Settings: a sidebar of panes, each opening with a hero card.
struct SettingsView: View {
    enum Page: String, CaseIterable, Identifiable {
        case general, chrome, spaces, menuBar, shortcuts, search, data
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: "General"
            case .chrome: "Chrome"
            case .spaces: "Spaces"
            case .menuBar: "Menu Bar"
            case .shortcuts: "Shortcuts"
            case .search: "Search"
            case .data: "Import & Export"
            }
        }

        var symbol: String {
            switch self {
            case .general: "gearshape.fill"
            case .chrome: "puzzlepiece.extension.fill"
            case .spaces: "square.stack.fill"
            case .menuBar: "menubar.rectangle"
            case .shortcuts: "command"
            case .search: "magnifyingglass"
            case .data: "arrow.up.arrow.down"
            }
        }

        var color: Color {
            switch self {
            case .general: .gray
            case .chrome: .blue
            case .spaces: .purple
            case .menuBar: .teal
            case .shortcuts: .indigo
            case .search: .orange
            case .data: .green
            }
        }
    }

    @State var page: Page = .general
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationSplitView {
            List(Page.allCases, selection: $page) { p in
                Label { Text(p.title) } icon: { SettingsIcon(symbol: p.symbol, color: p.color) }
                    .badge(badge(p))
                    .tag(p)
            }
            .navigationSplitViewColumnWidth(200)
        } detail: {
            Self.pane(page).navigationTitle(page.title)
        }
        .frame(minWidth: 760, minHeight: 540)
        .onAppear {
            model.reloadChromeProfiles()
            takeRequestedPage()
        }
        .onChange(of: model.requestedSettingsPage) { takeRequestedPage() }
    }

    private func takeRequestedPage() {
        guard let p = model.requestedSettingsPage else { return }
        page = p
        model.requestedSettingsPage = nil
    }

    @ViewBuilder
    static func pane(_ page: Page) -> some View {
        Group {
            switch page {
            case .general: GeneralSettings()
            case .chrome: ChromeSettings()
            case .spaces: SpacesSettings()
            case .menuBar: MenuBarSettings()
            case .shortcuts: ShortcutSettings()
            case .search: SearchSettings()
            case .data: DataSettings()
            }
        }
        .formStyle(.grouped)
    }

    private func badge(_ p: Page) -> Int {
        switch p {
        case .general: model.updates.pending == nil ? 0 : 1
        case .chrome: attentionCount
        default: 0
        }
    }

    /// Profiles a space uses that aren't connected yet.
    private var attentionCount: Int {
        Set(model.store.library.spaces.map(\.profileDir)).filter { !model.bridge.isConnected($0) }.count
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(SidebarController.self) private var sidebar
    @Environment(AppModel.self) private var model
    @Environment(AppPreferences.self) private var prefs

    var body: some View {
        @Bindable var sidebar = sidebar
        @Bindable var model = model
        @Bindable var prefs = prefs
        Form {
            PaneHero(symbol: "gearshape.fill", color: .gray, title: "General",
                     subtitle: "How the sidebar sits beside Chrome, and how BrowserSideKick starts.")

            // First when there's something to install, otherwise out of the way at the end.
            if model.updates.pending != nil { UpdateSection() }

            Section("Sidebar") {
                HStack(spacing: 12) {
                    ModeCard(title: "Always open", detail: "Docked beside the focused Chrome window.",
                             symbol: "sidebar.left", selected: sidebar.mode == .docked) { sidebar.mode = .docked }
                    ModeCard(title: "Auto-hide", detail: "Peek by moving the pointer to the window's left edge.",
                             symbol: "rectangle.lefthalf.inset.filled.arrow.left", selected: sidebar.mode == .hidden) { sidebar.mode = .hidden }
                }
                .padding(.vertical, 4)
                LabeledContent("Width") {
                    HStack {
                        Slider(value: $sidebar.width, in: SidebarController.widthRange).frame(maxWidth: 220)
                        Text("\(Int(sidebar.width)) pt").monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                    }
                }
                Toggle(isOn: $sidebar.showOnAllWindows) {
                    Text("Show beside every Chrome window")
                    Text("Side-by-side windows each keep their own sidebar. Click one to bring its window forward.")
                }
                .disabled(sidebar.mode != .docked)
            }

            Section("Favorites") {
                Picker(selection: $sidebar.favoriteColumns) {
                    Text("Automatic").tag(0)
                    Divider()
                    ForEach(2...8, id: \.self) { n in Text("\(n)").tag(n) }
                } label: {
                    Text("Columns")
                    Text("Fewer columns make bigger tiles. Automatic fits as many small tiles as the width allows.")
                }
                Picker(selection: $sidebar.favoriteRows) {
                    Text("Show all").tag(0)
                    Divider()
                    ForEach(1...6, id: \.self) { n in Text(n == 1 ? "1 row" : "\(n) rows").tag(n) }
                } label: {
                    Text("Rows")
                    Text("Past this, the last tile shows how many more there are and unfolds them.")
                }
            }

            Section("Startup") {
                Toggle(isOn: Binding(get: { prefs.launchAtLogin }, set: { prefs.setLaunchAtLogin($0) })) {
                    Text("Open at login")
                    Text("Start BrowserSideKick when you log in to your Mac.")
                }
                if prefs.loginNeedsApproval {
                    LabeledContent {
                        Button("Open Login Items…") { prefs.openLoginItemsSettings() }
                    } label: {
                        Label("Allow BrowserSideKick in System Settings → Login Items.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                if let err = prefs.loginError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
                Toggle(isOn: $prefs.showInDock) {
                    Text("Show in Dock")
                    Text("BrowserSideKick always has a menu bar icon. Also show it in the Dock and the ⌘-Tab switcher.")
                }
            }

            Section("Apple Intelligence") {
                Toggle(isOn: $model.autoTidyTitles) {
                    Text("Tidy titles of saved tabs")
                    Text(model.titleTidyingAvailable
                         ? "Rewrites long page titles into short names when you save a tab, like Arc's Tidy Titles."
                         : "Apple Intelligence isn't available on this Mac, or is turned off in System Settings.")
                }
                .disabled(!model.titleTidyingAvailable)
            }

            Section {
                LabeledContent {
                    Button("Open Setup Guide…") { model.showSetupGuide() }
                } label: {
                    Text("Setup guide")
                    Text("Walks through installing the Chrome extension and linking your profiles.")
                }
            }

            if model.updates.pending == nil { UpdateSection() }
        }
        .onAppear { prefs.refreshLoginStatus() }
    }
}

private struct ModeCard: View {
    let title: String
    let detail: String
    let symbol: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: symbol).font(.title2).foregroundStyle(selected ? Color.accentColor : .secondary)
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.5))
                }
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            .background(selected ? Color.accentColor.opacity(0.1) : Color.primary.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Chrome

private struct ChromeSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            PaneHero(symbol: "puzzlepiece.extension.fill", color: .blue, title: "Chrome",
                     subtitle: "A small companion extension lets BrowserSideKick see and arrange Chrome's windows and tabs. It only talks to this Mac.")

            Section {
                ExtensionFolderTile().padding(.vertical, 4)
            } header: {
                Text("Companion extension")
            } footer: {
                Text("In each Chrome profile, open the Extensions page and turn on **Developer mode** (top right). Then drag the folder above onto the page, or click **Load unpacked**, press ⌘⇧G, paste the path and press Return.")
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(model.chromeProfiles) { p in ProfileConnectionRow(profile: p) }
            } header: {
                Text("Profiles")
            } footer: {
                if !model.unidentifiedConnections.isEmpty {
                    Text("\(model.unidentifiedConnections.count) Chrome profile(s) are connected but not identified. Click Link next to each so BrowserSideKick knows which is which.")
                        .foregroundStyle(.orange)
                }
            }

            if let err = model.bridge.listenerError {
                Section { Label(err, systemImage: "exclamationmark.octagon.fill").foregroundStyle(.red) }
            }
        }
    }
}

// MARK: - Spaces

private struct SpacesSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            PaneHero(symbol: "square.stack.fill", color: .purple, title: "Spaces",
                     subtitle: "Each space is linked to a Chrome profile and opens with that profile's logins, history and extensions.")

            Section {
                ForEach(model.store.library.spaces) { space in
                    SpaceRow(space: space)
                }
                .onMove { model.store.library.spaces.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("Spaces")
            } footer: {
                Text("Drag to reorder. The first nine get the Go to Space 1–9 shortcut.").foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Menu("Add Space", systemImage: "plus") {
                        ForEach(model.chromeProfiles) { p in
                            Button("In “\(p.name)”") {
                                model.store.addSpace(name: "New Space", emoji: "✨", profileDir: p.directory)
                            }
                        }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Archived Spaces…", systemImage: "archivebox") { model.showArchive() }
                }
            }
        }
    }
}

private struct SpaceRow: View {
    @Environment(AppModel.self) private var model
    let space: Space
    @State private var emojiPicker = false
    @State private var theming = false

    var body: some View {
        HStack(spacing: 10) {
            Button { emojiPicker = true } label: {
                Text(space.emoji)
                    .font(.system(size: 18))
                    .frame(width: 34, height: 34)
                    .background((space.colorHex.flatMap(Color.init(hex:)) ?? .secondary).opacity(0.22),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $emojiPicker) {
                EmojiPicker(emoji: space.emoji) { e in model.store.updateSpace(space.id) { $0.emoji = e } }
            }
            .help("Choose emoji")

            TextField("Name", text: Binding(get: { space.name }, set: { v in model.store.updateSpace(space.id) { $0.name = v } }))
                .textFieldStyle(.plain)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .font(.body.weight(.medium))

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                ProfileAvatar(profile: model.chromeProfile(space.profileDir), size: 18)
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(model.bridge.isConnected(space.profileDir) ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                            .overlay { Circle().strokeBorder(.background, lineWidth: 1.5) }
                            .offset(x: 2, y: 2)
                    }
                    .help(model.bridge.isConnected(space.profileDir) ? "Connected" : "Not connected yet")
                ProfilePicker(spaceID: space.id)
                    .labelsHidden()
                    .fixedSize()
            }
            .help("The Chrome profile this space opens in")

            Button { theming = true } label: {
                ThemeDot(space: space)
            }
            .buttonStyle(.plain)
            .help("Space color")
            .popover(isPresented: $theming, arrowEdge: .bottom) { SpaceThemePicker(spaceID: space.id) }

            Button { model.archive(space: space.id) } label: { Image(systemName: "archivebox") }
                .buttonStyle(.borderless)
                .help("Archive space. Its links stay searchable in Archived Spaces.")
                .disabled(model.store.library.spaces.count <= 1)
        }
        .padding(.vertical, 2)
    }
}

/// A space's light and dark colors as a split dot.
private struct ThemeDot: View {
    let space: Space
    var body: some View {
        let light = space.tintHex(for: .light).flatMap(Color.init(hex:))
        let dark = space.tintHex(for: .dark).flatMap(Color.init(hex:))
        ZStack {
            if let light, let dark {
                Circle().fill(light)
                Circle().fill(dark).mask(Rectangle().offset(x: 9))
            } else {
                Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 1)
                Image(systemName: "paintpalette").font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 18, height: 18)
        .overlay { Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 0.5) }
    }
}
