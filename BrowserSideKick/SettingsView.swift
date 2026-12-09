import SwiftUI

struct SettingsView: View {
    let shortcuts: ShortcutManager

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Chrome", systemImage: "puzzlepiece.extension") { ChromeSettings() }
            Tab("Spaces", systemImage: "square.stack") { SpacesSettings() }
            Tab("Shortcuts", systemImage: "command") { ShortcutSettings(shortcuts: shortcuts) }
            Tab("Search", systemImage: "magnifyingglass") { SearchSettings() }
            Tab("Import & Export", systemImage: "arrow.up.arrow.down") { DataSettings() }
        }
        .frame(width: 680, height: 500)
    }
}

private struct GeneralSettings: View {
    @Environment(SidebarController.self) private var sidebar

    var body: some View {
        @Bindable var sidebar = sidebar
        Form {
            Picker("Sidebar", selection: $sidebar.mode) {
                Text("Always open (docked beside Chrome)").tag(SidebarController.Mode.docked)
                Text("Hidden — peek from the window's left edge").tag(SidebarController.Mode.hidden)
            }
            .pickerStyle(.radioGroup)
            LabeledContent("Width") {
                Slider(value: $sidebar.width, in: 180...480) { Text("Width") }.labelsHidden()
            }
        }
        .formStyle(.grouped)
    }
}

private struct ChromeSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section("1. Install the companion extension in each Chrome profile") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("In Chrome, open **chrome://extensions**, turn on **Developer mode**, click **Load unpacked**, and choose this folder:")
                    Text(ExtensionInstaller.folder.path(percentEncoded: false))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    HStack {
                        Button("Show Folder in Finder") { ExtensionInstaller.revealInFinder() }
                        Button("Copy chrome://extensions") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("chrome://extensions", forType: .string)
                        }
                    }
                    Text("Repeat in every profile you use for a space.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("2. Link each profile") {
                ForEach(model.chromeProfiles) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.name)
                            Text(p.email.isEmpty ? p.directory : "\(p.directory) · \(p.email)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.bridge.isConnected(p.directory) {
                            Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Link") { Chrome.linkExtension(profile: p.directory) }
                                .help("Opens a link in this profile that tells the extension which profile it's in")
                        }
                    }
                }
                if !model.unidentifiedConnections.isEmpty {
                    Text("\(model.unidentifiedConnections.count) connected profile(s) aren't identified yet — click Link on the matching profile.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            if let err = model.bridge.listenerError {
                Section { Text(err).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.reloadChromeProfiles() }
    }
}

private struct SpacesSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            ForEach(model.store.library.spaces) { space in
                HStack {
                    TextField("Emoji", text: binding(space.id, \.emoji)).frame(width: 40)
                    TextField("Name", text: binding(space.id, \.name))
                    Picker("Profile", selection: binding(space.id, \.profileDir)) {
                        ForEach(model.chromeProfiles) { p in Text(p.name).tag(p.directory) }
                        if !model.chromeProfiles.contains(where: { $0.directory == space.profileDir }) {
                            Text(space.profileDir).tag(space.profileDir)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    Button {
                        model.archive(space: space.id)
                    } label: { Image(systemName: "archivebox") }
                    .help("Archive space")
                    .disabled(model.store.library.spaces.count <= 1)
                }
            }
            .onMove { from, to in model.store.library.spaces.move(fromOffsets: from, toOffset: to) }
            HStack {
                Button("Add Space") {
                    model.store.addSpace(name: "New Space", emoji: "✨", profileDir: model.chromeProfiles.first?.directory ?? "Default")
                }
                Button("Archived Spaces…") { model.showArchive() }
            }
        }
        .formStyle(.grouped)
    }

    private func binding(_ id: UUID, _ path: WritableKeyPath<Space, String>) -> Binding<String> {
        Binding(get: { model.store.space(id)?[keyPath: path] ?? "" },
                set: { v in model.store.updateSpace(id) { $0[keyPath: path] = v } })
    }
}
