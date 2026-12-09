import SwiftUI

/// Archived spaces, searchable by title and URL, with restore.
struct ArchiveView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var selection: UUID?

    private var archives: [ArchivedSpace] { model.store.library.archivedSpaces }

    private func matches(_ link: SidebarItem) -> Bool {
        query.isEmpty || link.title.localizedCaseInsensitiveContains(query) || (link.url ?? "").localizedCaseInsensitiveContains(query)
    }

    private var filtered: [ArchivedSpace] {
        guard !query.isEmpty else { return archives }
        return archives.filter { a in a.space.name.localizedCaseInsensitiveContains(query) || a.allLinks.contains(where: matches) }
    }

    var body: some View {
        NavigationSplitView {
            List(filtered, selection: $selection) { a in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(a.space.emoji)  \(a.space.name)")
                    Text("\(a.allLinks.count) links · \(a.archivedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .tag(a.id)
            }
            .overlay {
                if archives.isEmpty {
                    ContentUnavailableView("No archived spaces", systemImage: "archivebox",
                                           description: Text("Archiving a space keeps all of its saved and open links here."))
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            if let a = archives.first(where: { $0.id == selection }) ?? filtered.first {
                ArchiveDetail(archive: a, matches: matches)
            } else {
                ContentUnavailableView.search
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search archived links")
        .frame(minWidth: 640, minHeight: 420)
    }
}

private struct ArchiveDetail: View {
    @Environment(AppModel.self) private var model
    let archive: ArchivedSpace
    let matches: (SidebarItem) -> Bool

    var body: some View {
        List {
            section("Saved", archive.space.items.allTabs)
            section("Open when archived", archive.openTabs)
        }
        .toolbar {
            ToolbarItemGroup {
                Button("Restore Space") { model.restore(archived: archive.id) }
                Button("Delete", role: .destructive) { model.deleteArchived(archive.id) }
            }
        }
        .navigationTitle("\(archive.space.emoji) \(archive.space.name)")
    }

    @ViewBuilder
    private func section(_ title: String, _ links: [SidebarItem]) -> some View {
        let shown = links.filter(matches)
        if !shown.isEmpty {
            Section(title) {
                ForEach(shown) { link in
                    Button {
                        if let url = link.url { model.openURL(url) }
                    } label: {
                        HStack(spacing: 8) {
                            FaviconView(favicon: link.faviconURL, pageURL: link.url)
                            VStack(alignment: .leading) {
                                Text(link.title).lineLimit(1)
                                Text(link.url ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Copy Link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(link.url ?? "", forType: .string)
                        }
                    }
                }
            }
        }
    }
}
