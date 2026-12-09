import AppKit
import SwiftUI

/// First-run walkthrough: install the extension in each Chrome profile, link spaces to
/// profiles, and learn the shortcuts. Also reachable from the menu bar and Settings.
struct SetupGuide: View {
    @Environment(AppModel.self) private var model
    @Environment(AppPreferences.self) private var prefs
    let close: () -> Void

    enum Step: Int, CaseIterable { case welcome, extensionInstall, spaces, ready }
    @State private var step: Step

    init(step: Step = .welcome, close: @escaping () -> Void) {
        _step = State(initialValue: step)
        self.close = close
    }

    var body: some View {
        VStack(spacing: 0) {
            StepDots(current: step.rawValue, count: Step.allCases.count)
                .padding(.top, 34)
                .padding(.bottom, 8)
            ScrollView {
                Group {
                    switch step {
                    case .welcome: WelcomeStep()
                    case .extensionInstall: ExtensionStep()
                    case .spaces: SpacesStep()
                    case .ready: ReadyStep()
                    }
                }
                .padding(.horizontal, 44)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
                .id(step)
            }
            .scrollBounceBehavior(.basedOnSize)
            Divider()
            HStack {
                if step != .welcome {
                    Button("Back") { go(-1) }
                }
                Spacer()
                if step == .extensionInstall, model.bridge.profiles.isEmpty {
                    Button("Skip for Now") { go(1) }
                }
                Button(step == .ready ? "Start Using BrowserSideKick" : "Continue") {
                    if step == .ready { finish() } else { go(1) }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .controlSize(.large)
            .padding(16)
        }
        .frame(width: 640, height: 620)
        .background(alignment: .top) {
            LinearGradient(colors: [Color.accentColor.opacity(0.10), .clear], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        }
        .onAppear { model.reloadChromeProfiles() }
    }

    private func go(_ delta: Int) {
        guard let next = Step(rawValue: step.rawValue + delta) else { return }
        withAnimation(.snappy) { step = next }
    }

    private func finish() {
        prefs.onboardingDone = true
        close()
    }
}

// MARK: - Steps

private struct WelcomeStep: View {
    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            VStack(spacing: 6) {
                Text("Welcome to BrowserSideKick").font(.largeTitle.weight(.semibold))
                Text("An Arc-style sidebar for Google Chrome.").font(.title3).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 16) {
                FeatureRow(symbol: "square.stack.fill", color: .purple, title: "Spaces for every context",
                           detail: "Each space has an emoji and is linked to a Chrome profile, so work and personal stay apart.")
                FeatureRow(symbol: "pin.fill", color: .orange, title: "Pinned tabs and folders",
                           detail: "Save the tabs you come back to. Everything else is today's, and clears in one click.")
                FeatureRow(symbol: "command", color: .indigo, title: "A ⌘T command bar",
                           detail: "Jump to open or saved tabs, or type drive or conf and Tab to search those sites.")
            }
            .padding(.top, 8)
            .frame(maxWidth: 440)
            Text("Setup takes about two minutes.").font(.callout).foregroundStyle(.secondary).padding(.top, 4)
        }
    }
}

private struct ExtensionStep: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StepHeader(symbol: "puzzlepiece.extension.fill", color: .blue, title: "Add the extension to Chrome",
                       subtitle: "A small companion extension lets BrowserSideKick see your Chrome windows and tabs. It only talks to this Mac. Do this once in each Chrome profile you use.")

            VStack(alignment: .leading, spacing: 12) {
                NumberedStep(n: 1, text: "Click **Open Extensions** next to a profile below. The folder's path is copied for you.")
                NumberedStep(n: 2, text: "On that page, turn on **Developer mode** in the top-right corner.")
                NumberedStep(n: 3, text: "Drag this folder onto the page. Or click **Load unpacked**, press **⌘⇧G**, paste and press Return.")
                ExtensionFolderTile()
                    .padding(12)
                    .card()
                    .padding(.leading, 34)
            }

            VStack(spacing: 0) {
                ForEach(Array(model.chromeProfiles.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Divider() }
                    ProfileConnectionRow(profile: p).padding(.horizontal, 12).padding(.vertical, 8)
                }
                if model.chromeProfiles.isEmpty {
                    Text("No Chrome profiles found. Is Google Chrome installed?").foregroundStyle(.secondary).padding()
                }
            }
            .card()

            Label("Profiles turn green on their own once the extension is running.", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SpacesStep: View {
    @Environment(AppModel.self) private var model
    @State private var arc: ArcImporter.Result?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            StepHeader(symbol: "square.stack.fill", color: .purple, title: "Link spaces to profiles",
                       subtitle: "Each space opens in the Chrome profile it's linked to. We made one space per profile. Rename them, pick emoji, or link them elsewhere.")

            VStack(spacing: 0) {
                ForEach(Array(model.store.library.spaces.enumerated()), id: \.element.id) { i, space in
                    if i > 0 { Divider() }
                    HStack(spacing: 10) {
                        Text(space.emoji).font(.system(size: 20)).frame(width: 30)
                        TextField("Name", text: Binding(get: { space.name },
                                                        set: { v in model.store.updateSpace(space.id) { $0.name = v } }))
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .font(.body.weight(.medium))
                        Spacer()
                        ProfileAvatar(profile: model.chromeProfile(space.profileDir), size: 20)
                        ProfilePicker(spaceID: space.id).labelsHidden().fixedSize()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                }
            }
            .card()

            if ArcImporter.isAvailable {
                HStack(spacing: 14) {
                    SettingsIcon(symbol: "arrow.down.doc.fill", color: .pink, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Coming from Arc?").font(.headline)
                        Text(message ?? "Bring over your spaces, pinned tabs, folders and favorites.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Import from Arc…") {
                        do { arc = try ArcImporter.load(from: ArcImporter.sidebarURL) } catch { message = error.localizedDescription }
                    }
                }
                .padding(14)
                .card()
            }
            Text("You can change all of this later in Settings → Spaces.").font(.callout).foregroundStyle(.secondary)
        }
        .sheet(item: Binding(get: { arc.map(ArcSheetItem.init) }, set: { arc = $0?.result })) { item in
            ArcImportSheet(result: item.result) { message = $0 }
        }
    }
}

private struct ReadyStep: View {
    @Environment(AppPreferences.self) private var prefs
    @Environment(ShortcutManager.self) private var shortcuts

    var body: some View {
        @Bindable var prefs = prefs
        VStack(alignment: .leading, spacing: 18) {
            StepHeader(symbol: "checkmark.seal.fill", color: .green, title: "You're all set",
                       subtitle: "The sidebar appears beside Chrome whenever Chrome is in front. A few keys worth knowing:")

            VStack(spacing: 0) {
                let rows: [ShortcutManager.Action] = [.commandBar, .toggleSidebar, .nextSpace, .switchSpace, .pinTab]
                ForEach(Array(rows.enumerated()), id: \.element) { i, a in
                    if i > 0 { Divider() }
                    HStack {
                        Text(a.title)
                        Spacer()
                        Text(shortcuts.display(a) ?? "Off")
                            .font(.system(.body, design: .rounded).weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                }
            }
            .card()

            Label("When the sidebar is hidden, move the pointer to the left edge of a Chrome window to peek it.", systemImage: "cursorarrow.motionlines")
                .font(.callout).foregroundStyle(.secondary)

            VStack(spacing: 0) {
                SwitchRow(title: "Open BrowserSideKick at login",
                          isOn: Binding(get: { prefs.launchAtLogin }, set: { prefs.setLaunchAtLogin($0) }))
                Divider()
                SwitchRow(title: "Show in Dock", isOn: $prefs.showInDock)
            }
            .card()
            Text("Change shortcuts any time in Settings → Shortcuts.").font(.callout).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Pieces

private struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: $isOn).toggleStyle(.switch).labelsHidden()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct StepDots: View {
    let current: Int
    let count: Int
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Color.accentColor : Color.secondary.opacity(i < current ? 0.5 : 0.2))
                    .frame(width: i == current ? 22 : 7, height: 7)
            }
        }
        .animation(.snappy, value: current)
    }
}

private struct StepHeader: View {
    let symbol: String
    let color: Color
    let title: String
    let subtitle: String
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            SettingsIcon(symbol: symbol, color: color, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title.weight(.semibold))
                Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct FeatureRow: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            SettingsIcon(symbol: symbol, color: color, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct NumberedStep: View {
    let n: Int
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.callout.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor.gradient, in: Circle())
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension View {
    /// A quiet rounded card, used to group rows in the setup guide.
    func card() -> some View {
        background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            }
    }
}
