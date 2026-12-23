<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="BrowserSideKick app icon">
</p>

<h1 align="center">BrowserSideKick</h1>

<p align="center">
  <strong>An Arc-style sidebar for Google Chrome.</strong><br>
  Spaces, pinned tabs and a ⌘T command bar, docked beside every Chrome window. Native, fast, and everything stays on your Mac.
</p>

<p align="center">
  <a href="https://github.com/chrisyeeeh/BrowserSideKick/releases/latest/download/BrowserSideKick.dmg"><strong>Download for Mac</strong></a>
  ·
  <a href="https://github.com/chrisyeeeh/BrowserSideKick/releases">All releases</a>
  ·
  <a href="https://buymeacoffee.com/Chrisyeh">Buy me a coffee</a>
</p>

![The BrowserSideKick sidebar docked beside a Chrome window, with the command bar finding saved, open and archived tabs](docs/screenshots/hero.jpg)

## What it does

- **Spaces, one per context.** Each space has an emoji, a color and its own saved tabs, and is linked to a Chrome profile, so work and personal keep their own logins and history. Switch with a click, ⌃1–9, or ⌃⌘← / ⌃⌘→.
- **Pinned tabs and folders.** Save the tabs you come back to. Everything else is a Today tab, and **Clear** closes them in one go. Fold a space's saved tabs under its name, like Arc.
- **Favorites** per profile, as an icon row at the top.
- **A ⌘T command bar.** Jump to open, saved or archived tabs, or type a keyword like `drive` or `conf` and press Tab to search that site. Import your keywords from Chrome.
- **A sidebar beside every window.** Docked next to Chrome, or hidden until you move the pointer to the window's left edge. Side-by-side windows each keep their own sidebar.
- **Tidy titles with Apple Intelligence.** Long page titles become short names when you save a tab, on-device.
- **Import from Arc.** Brings over your spaces, emoji, colors, pinned tabs, folders and favorites. Export a backup or Chrome bookmarks any time.
- **Archive a space** and its links stay searchable.

| | |
| --- | --- |
| ![The sidebar in light mode](docs/screenshots/sidebar-light.jpg) | ![The sidebar in dark mode](docs/screenshots/sidebar-dark.jpg) |
| ![The command bar searching saved, open and archived tabs](docs/screenshots/command-bar.jpg) | ![Choosing a space's color, with a separate Dark Mode color and the sidebar width](docs/screenshots/theme.jpg) |
| ![The setup guide adding the companion extension to each Chrome profile](docs/screenshots/setup-extension.jpg) | ![Settings, Spaces: each space linked to a Chrome profile](docs/screenshots/settings-spaces.jpg) |
| ![Settings, Shortcuts: every shortcut can be rebound](docs/screenshots/settings-shortcuts.jpg) | ![Settings, General: sidebar behavior and startup](docs/screenshots/settings-general.jpg) |

## Requirements

- macOS 26 or later.
- Google Chrome 116 or later.
- Apple Intelligence for tidy titles (optional).

## Install

1. [Download BrowserSideKick.dmg](https://github.com/chrisyeeeh/BrowserSideKick/releases/latest/download/BrowserSideKick.dmg). It's signed with a Developer ID and notarized by Apple.
2. Open it and drag **BrowserSideKick** into **Applications**, then run it from there.
3. The setup guide opens. For each Chrome profile you use, click **Open Extensions**, turn on **Developer mode**, and drag the extension folder from the guide onto the page. Profiles turn green once connected.
4. Link your spaces to profiles, or import from Arc, and you're set.

When a new version is out, Settings › General shows it with an **Update** button that installs it and reopens the app.

### Why Developer mode?

The sidebar needs a small companion extension in Chrome to see and arrange your windows and tabs. Chrome on macOS only installs extensions from the Chrome Web Store, so the app ships the extension's files and you load them once per profile. It keeps working across Chrome restarts and updates, and the app reloads it when a new version ships. If your work profile is managed by your company, it may block Developer mode.

## Shortcuts

They work only while Chrome is in front. Rebind or turn off any of them in Settings › Shortcuts; the menu bar menu shows the current keys.

| Default | Action |
| --- | --- |
| ⌘T | Command bar in a new tab (`drive` ⇥ or `conf` ⇥ searches that site) |
| ⌘L | Command bar for the current tab (off by default) |
| ⌘S | Hide or keep the sidebar open |
| ⌃⌘→ / ⌃⌘← | Next / previous space |
| ⌃1 … ⌃9 | Go to space 1–9 |
| ⌘D | Save the current tab to the space |
| ⇧⌘C | Copy the current URL |

## Privacy

Everything stays on your Mac. There are no accounts, servers or analytics. Your spaces and saved tabs live in `~/Library/Application Support/BrowserSideKick/library.json`. The extension talks only to the app, over a WebSocket on `127.0.0.1` that checks a secret generated on your Mac at install. Title tidying uses the on-device Apple Intelligence model. The app makes two kinds of network request: site icons, straight from the sites in your tabs, and a daily check for a new version on GitHub, which you can turn off in Settings › General.

## How it works

- **The app** (SwiftUI, a menu bar app) draws the sidebar in floating panels placed against Chrome's windows, keeps your library, and handles shortcuts, the command bar and Settings.
- **The companion extension** (`BrowserSideKick/ChromeExtension`, Manifest V3) runs in each Chrome profile. It sends the app a snapshot of that profile's windows and tabs whenever they change, and carries out the app's commands: open, focus, move and close tabs, and create, focus and position windows.
- **The model:** every Chrome window belongs to one space; new windows inherit the space you were in, and after a Chrome restart windows are matched back to spaces by their tabs. A saved tab is bound to at most one tab per window. Favorites are per profile.

### Why a Mac app and not just an extension?

A Chrome extension only sees the profile it's installed in, so an extension alone would give you a separate sidebar for each profile. The app ties them together: one sidebar whose spaces span your work and personal profiles, with each profile's extension reporting to it. Being a Mac app also lets it:

- **Sit beside the window.** The sidebar docks next to Chrome instead of taking width from inside it, and can hide until you move the pointer to the window's edge. Chrome's own side panel can't do either.
- **Own shortcuts Chrome keeps from extensions**, like ⌘T for the command bar.
- **Live in the menu bar and Dock**, open at login, and read Arc's sidebar file to import it.
- **Keep your library in a file you own**, not in one profile's extension storage.

The cost is the setup: the extension is loaded once per profile in Developer mode, and the app places its sidebars around Chrome's windows from the outside.

You need Xcode 26 or later to build it. Open `BrowserSideKick.xcodeproj`, choose your own team under **Signing & Capabilities**, and press ⌘R. There are no third-party dependencies.

| File | What's in it |
| --- | --- |
| `AppModel.swift` | Spaces, windows and tabs: reconciling Chrome's snapshots and every sidebar action |
| `ChromeBridge.swift` | The local WebSocket server the extension connects to |
| `SidebarController.swift` | Placing the sidebar panels beside Chrome's windows, peeking and docking |
| `SidebarView.swift` | The sidebar itself |
| `CommandBar.swift` | The ⌘T command bar and keyword search |
| `HotKeys.swift` | Global shortcuts (Carbon hotkeys, only while Chrome is in front) |
| `ArcImporter.swift` | Reading Arc's sidebar, and backups and bookmark export |
| `TitleTidier.swift` | Tidy titles with Foundation Models |
| `ChromeExtension/` | The companion extension |

### Releasing

`scripts/release.sh` archives a Release build, signs it with your Developer ID, notarizes and staples the app, wraps it in a DMG, and notarizes the DMG too. Setup notes are at the top of the script.

### Screenshots

The screenshots come from made-up data in a Debug build. Run the app with `BSK_DEMO=1 BSK_SNAPSHOT_DIR=<folder>` to render them again.

## Contributing

Issues and pull requests are welcome. Please keep it on-device: no network calls beyond site icons, no analytics, no third-party services.

## Support

BrowserSideKick is free and made by one person. If it saves you time, you can [buy me a coffee](https://buymeacoffee.com/Chrisyeh).

## License

[MIT](LICENSE) © 2026 Christopher Yeh

BrowserSideKick isn't affiliated with Google or The Browser Company. Chrome is a trademark of Google LLC, and Arc is a trademark of The Browser Company.
