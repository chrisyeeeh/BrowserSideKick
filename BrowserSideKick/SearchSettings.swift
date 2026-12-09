import SQLite3
import SwiftUI

/// Reads a Chrome profile's search engines and site-search shortcuts ("Web Data" → keywords).
enum ChromeSearchEngines {
    static func load(profile: String) -> [SearchEngine] {
        let src = Chrome.userDataDir.appending(path: profile).appending(path: "Web Data")
        // Chrome keeps the database locked while running; read a copy.
        let tmp = FileManager.default.temporaryDirectory.appending(path: "bsk-webdata-\(UUID().uuidString)")
        guard (try? FileManager.default.copyItem(at: src, to: tmp)) != nil else { return [] }
        defer { try? FileManager.default.removeItem(at: tmp) }
        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp.path(percentEncoded: false), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT short_name, keyword, url FROM keywords WHERE url LIKE '%{searchTerms}%' ORDER BY usage_count DESC"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [SearchEngine] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            func col(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
            let name = col(0), keyword = col(1), url = col(2)
            // Skip Chrome's {google:...} templated built-ins we can't expand, except the search term.
            guard !keyword.isEmpty, !url.contains("{google:baseURL}") else { continue }
            let template = url.replacingOccurrences(of: "{searchTerms}", with: "%s")
                .replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
            out.append(SearchEngine(name: name, keyword: keyword, urlTemplate: template))
        }
        return out
    }
}

struct SearchSettings: View {
    @Environment(AppModel.self) private var model
    @State private var message: String?

    var body: some View {
        Form {
            PaneHero(symbol: "magnifyingglass", color: .orange, title: "Search",
                     subtitle: "In the command bar, type a keyword like drive or conf and press Tab to search that site. The first engine is the default.")
            Section {
                HStack(spacing: 8) {
                    Text("Name").frame(width: 130, alignment: .leading)
                    Text("Keyword").frame(width: 80, alignment: .leading)
                    Text("URL (%s = search terms)")
                    Spacer()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                ForEach(model.store.library.searchEngines) { e in
                    HStack(spacing: 8) {
                        TextField("Name", text: binding(e.id, \.name)).frame(width: 130)
                        TextField("Keyword", text: binding(e.id, \.keyword)).frame(width: 80)
                        TextField("URL with %s", text: binding(e.id, \.urlTemplate))
                            .overlay(alignment: .trailing) {
                                if e.urlTemplate.contains("YOUR-SITE") {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).padding(.trailing, 6)
                                        .help("Replace YOUR-SITE with your company's Atlassian address")
                                }
                            }
                        Button { model.store.library.searchEngines.removeAll { $0.id == e.id } } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Remove")
                    }
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                }
                .onMove { model.store.library.searchEngines.move(fromOffsets: $0, toOffset: $1) }
                HStack {
                    Button("Add", systemImage: "plus") { model.store.library.searchEngines.append(SearchEngine(name: "New", keyword: "", urlTemplate: "https://")) }
                    Menu("Import from Chrome") {
                        ForEach(model.chromeProfiles) { p in
                            Button(p.name) { importFrom(p.directory) }
                        }
                    }
                    .fixedSize()
                }
                if let message { Text(message).font(.caption) }
            } header: {
                Text("Search engines")
            } footer: {
                Text(verbatim: "Drag to reorder. For Confluence, use https://<your-company>.atlassian.net/wiki/search?text=%s").foregroundStyle(.secondary)
            }
        }
    }

    private func importFrom(_ profile: String) {
        let found = ChromeSearchEngines.load(profile: profile)
        let have = Set(model.store.library.searchEngines.map { $0.keyword.lowercased() })
        let new = found.filter { !have.contains($0.keyword.lowercased()) }
        model.store.library.searchEngines += new
        message = found.isEmpty ? "No search shortcuts found in that profile." : "Added \(new.count) of \(found.count) shortcuts."
    }

    private func binding(_ id: UUID, _ path: WritableKeyPath<SearchEngine, String>) -> Binding<String> {
        Binding(get: { model.store.library.searchEngines.first { $0.id == id }?[keyPath: path] ?? "" },
                set: { v in
                    if let i = model.store.library.searchEngines.firstIndex(where: { $0.id == id }) {
                        model.store.library.searchEngines[i][keyPath: path] = v
                    }
                })
    }
}
