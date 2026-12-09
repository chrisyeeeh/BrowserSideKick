import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Import from Arc, backups, and bookmark export.
struct DataSettings: View {
    @Environment(AppModel.self) private var model
    @State private var arc: ArcImporter.Result?
    @State private var message: String?

    var body: some View {
        Form {
            PaneHero(symbol: "arrow.up.arrow.down", color: .green, title: "Import & Export",
                     subtitle: "Bring your spaces over from Arc, and keep backups of everything BrowserSideKick stores.")
            Section("Arc") {
                LabeledContent {
                    HStack {
                        Button("Choose File…") { if let url = openPanel([.json]) { loadArc(url) } }
                        Button("Import…") { loadArc(ArcImporter.sidebarURL) }
                            .disabled(!ArcImporter.isAvailable)
                    }
                } label: {
                    Text("Import from Arc")
                    Text(ArcImporter.isAvailable
                         ? "Spaces with emoji and color, pinned tabs, folders and favorites. Nothing in Arc changes."
                         : "Arc's sidebar file wasn't found. Choose it from Arc's folder instead.")
                }
            }
            Section("Backup") {
                LabeledContent {
                    Button("Export…") { save("BrowserSideKick Backup.json", .json) { try model.exportJSON(to: $0) } }
                } label: {
                    Text("Export backup")
                    Text("All spaces, favorites, archived spaces and search engines, as JSON.")
                }
                LabeledContent {
                    Button("Restore…") {
                        guard let url = openPanel([.json]) else { return }
                        let alert = NSAlert()
                        alert.messageText = "Replace all spaces with this backup?"
                        alert.informativeText = "Your current spaces, favorites and archive are replaced."
                        alert.addButton(withTitle: "Replace")
                        alert.addButton(withTitle: "Cancel")
                        guard alert.runModal() == .alertFirstButtonReturn else { return }
                        run { try model.importBackup(from: url) }
                    }
                } label: {
                    Text("Restore backup")
                    Text("Replaces everything with a backup you exported.")
                }
            }
            Section("Chrome") {
                LabeledContent {
                    Button("Export…") { save("BrowserSideKick Bookmarks.html", .html) { try model.exportBookmarks(to: $0) } }
                } label: {
                    Text("Export as bookmarks")
                    Text("Import it in Chrome from Bookmarks → Import Bookmarks and Settings → Bookmarks HTML File.")
                }
            }
            if let message {
                Section { Label(message, systemImage: "checkmark.circle").font(.callout) }
            }
        }
        .sheet(item: Binding(get: { arc.map(ArcSheetItem.init) }, set: { arc = $0?.result })) { item in
            ArcImportSheet(result: item.result) { message = $0 }
        }
    }

    private func loadArc(_ url: URL) {
        do { arc = try ArcImporter.load(from: url) } catch { message = error.localizedDescription }
    }

    private func run(_ work: () throws -> Void) {
        do { try work(); message = "Done." } catch { message = error.localizedDescription }
    }

    private func openPanel(_ types: [UTType]) -> URL? {
        let p = NSOpenPanel()
        p.allowedContentTypes = types
        p.directoryURL = ArcImporter.sidebarURL.deletingLastPathComponent()
        return p.runModal() == .OK ? p.url : nil
    }

    private func save(_ name: String, _ type: UTType, _ write: (URL) throws -> Void) {
        let p = NSSavePanel()
        p.nameFieldStringValue = name
        p.allowedContentTypes = [type]
        guard p.runModal() == .OK, let url = p.url else { return }
        run { try write(url) }
    }
}

struct ArcSheetItem: Identifiable {
    let id = UUID()
    let result: ArcImporter.Result
}

struct ArcImportSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var result: ArcImporter.Result
    let done: (String) -> Void
    @State private var includeUnpinned = false
    @State private var profileMap: [String: String] = [:]

    init(result: ArcImporter.Result, done: @escaping (String) -> Void) {
        _result = State(initialValue: result)
        self.done = done
    }

    private var arcProfiles: [String] {
        Array(Set(result.spaces.map(\.arcProfile)).union(result.favorites.keys)).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import from Arc").font(.title3.bold())
            List {
                Section("Spaces") {
                    ForEach($result.spaces) { $s in
                        Toggle(isOn: $s.include) {
                            HStack {
                                Text("\(s.space.emoji)  \(s.space.name)")
                                Spacer()
                                Text("\(s.space.items.allTabs.count) saved").foregroundStyle(.secondary).font(.caption)
                            }
                        }
                    }
                }
                Section("Arc profile → Chrome profile") {
                    ForEach(arcProfiles, id: \.self) { arcProfile in
                        Picker(arcProfile == "Default" ? "Arc default profile" : "Arc “\(arcProfile)”", selection: Binding(
                            get: { profileMap[arcProfile] ?? defaultMapping(arcProfile) },
                            set: { profileMap[arcProfile] = $0 })) {
                            ForEach(model.chromeProfiles) { p in Text(p.name).tag(p.directory) }
                        }
                    }
                }
            }
            .frame(minHeight: 300)
            Toggle("Also import Arc's unpinned (Today) tabs as a folder", isOn: $includeUnpinned)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Import") {
                    var map: [String: String] = [:]
                    for p in arcProfiles { map[p] = profileMap[p] ?? defaultMapping(p) }
                    model.importArc(result, includeUnpinned: includeUnpinned, profileMap: map)
                    done("Imported \(result.spaces.filter(\.include).count) spaces from Arc.")
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private func defaultMapping(_ arcProfile: String) -> String {
        if model.chromeProfiles.contains(where: { $0.directory == arcProfile }) { return arcProfile }
        return model.chromeProfiles.first?.directory ?? "Default"
    }
}
