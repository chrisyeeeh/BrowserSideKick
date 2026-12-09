import SwiftUI

/// Links pinned to the menu bar menu, outside any space, and the Chrome profile they open in.
struct MenuBarSettings: View {
    @Environment(AppModel.self) private var model
    @State private var newURL = ""

    var body: some View {
        let links = model.store.library.menuBarLinks
        Form {
            PaneHero(symbol: "menubar.rectangle", color: .teal, title: "Menu Bar",
                     subtitle: "Pin links that don't belong to any one space, like artifacts or dashboards. They're at the top of BrowserSideKick's menu bar menu and its Dock menu.")

            Section {
                Picker(selection: Binding(get: { model.store.library.menuBarProfile ?? "" },
                                          set: { model.store.library.menuBarProfile = $0.isEmpty ? nil : $0 })) {
                    Text("The profile in front").tag("")
                    Divider()
                    ForEach(model.chromeProfiles) { p in Text(p.name).tag(p.directory) }
                } label: {
                    Text("Open links in")
                    Text("The Chrome profile pinned links open in, unless a link has its own below. A link that's already open there comes forward instead of opening twice.")
                }
            }

            Section {
                if links.isEmpty {
                    Text("No pinned links yet.").foregroundStyle(.secondary)
                }
                ForEach(links) { link in MenuBarLinkRow(item: link) }
                    .onMove { model.store.library.menuBarLinks.move(fromOffsets: $0, toOffset: $1) }
                HStack {
                    TextField("Paste a link", text: $newURL)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(add)
                    Button("Add", action: add)
                        .disabled(normalized(newURL) == nil)
                    Button("Add Current Tab") { model.pinActiveTabToMenuBar() }
                        .disabled(model.currentLiveWindow?.activeTab == nil || model.activeTabIsInMenuBar)
                }
            } header: {
                Text("Pinned links")
            } footer: {
                Text("Drag to reorder. You can also pin a tab from the menu bar menu (Pin Current Tab Here) or by right-clicking it in the sidebar.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func add() {
        guard let url = normalized(newURL) else { return }
        // If it's open in Chrome, use that tab's title and icon.
        if let (_, tab) = model.allOpenTabs.first(where: { urlsMatch($0.tab.url, url) }) {
            model.pinToMenuBar(tab: tab)
        } else {
            let title = URL(string: url).map { $0.shortHost + ($0.path() == "/" ? "" : $0.path()) } ?? url
            model.pinToMenuBar(title: title, url: url)
        }
        newURL = ""
    }

    /// The typed link with a scheme, or nil if it doesn't look like one.
    private func normalized(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        let withScheme = t.contains("://") ? t : "https://\(t)"
        guard let u = URL(string: withScheme), u.host() != nil, u.scheme?.hasPrefix("http") == true else { return nil }
        return withScheme
    }
}

private struct MenuBarLinkRow: View {
    @Environment(AppModel.self) private var model
    let item: SidebarItem

    var body: some View {
        HStack(spacing: 10) {
            FaviconView(favicon: item.faviconURL, pageURL: item.url, size: 18)
            VStack(alignment: .leading, spacing: 1) {
                TextField("Name", text: Binding(get: { item.title },
                                                set: { v in model.store.updateItem(item.id) { $0.title = v; $0.titleIsCustom = true } }))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .font(.body.weight(.medium))
                Text(item.url ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Picker("Profile", selection: Binding(get: { item.profileDir ?? "" },
                                                 set: { v in model.store.updateItem(item.id) { $0.profileDir = v.isEmpty ? nil : v } })) {
                Text("Default").tag("")
                Divider()
                ForEach(model.chromeProfiles) { p in Text(p.name).tag(p.directory) }
            }
            .labelsHidden()
            .fixedSize()
            .help("The Chrome profile this link opens in")
            Button { model.openMenuBarLink(item.id) } label: { Image(systemName: "arrow.up.forward.square") }
                .buttonStyle(.borderless)
                .help("Open")
            Button { withAnimation { _ = model.store.removeItem(item.id) } } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .help("Remove from the menu bar")
        }
        .padding(.vertical, 2)
    }
}
