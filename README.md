# BrowserSideKick

An Arc-style sidebar for Google Chrome, as a native SwiftUI macOS app.

Work in progress.

## How it works

- **BrowserSideKick.app** (SwiftUI, menu bar agent) shows an Arc-style sidebar attached to the focused Chrome window.
- **Companion extension** (`BrowserSideKick/ChromeExtension`, MV3) runs in each Chrome profile and mirrors
  that profile's windows and tabs to the app over a local WebSocket (`127.0.0.1:47831`), and runs the app's
  commands (open, focus, move, close tabs; create/position windows). Connections must present a per-install
  token, which the app writes into the extension's `config.js` when it installs the extension.

### Model

- **Spaces** map to Chrome profiles (several spaces can share a profile). Every Chrome window belongs to one
  space; new windows inherit the space you were in. The sidebar follows whichever Chrome window is focused.
- **Favorites** (icon grid) are per profile. **Pinned** items and folders are per space. Other tabs in the
  window are **Today** tabs; **Clear** closes them.
- **Archiving** a space keeps every saved and open URL in a searchable archive, and it can be restored.
- **Sidebar modes**: docked beside Chrome, or hidden — move the mouse to the window's left edge to peek.

## Setup

1. Build and run the app in Xcode. The **setup guide** opens on first launch (later: menu bar → Setup Guide…).
2. The guide opens `chrome://extensions` in each profile and copies the extension folder's path.
   Turn on Developer mode, then drag the folder from the guide onto the page (or Load unpacked → ⌘⇧G → paste).
   The folder is `~/Library/Application Support/BrowserSideKick/ChromeExtension`.
3. Profiles turn green once connected. Spaces are linked to profiles in the guide, in Settings → Spaces,
   or from a space's ⋯ menu → Chrome Profile.
4. Optional: Settings → Search → set your Confluence site in the `conf` engine, or import engines from Chrome.
5. Optional: Import from Arc (in the guide, or Settings → Import & Export).

Settings → General has **Open at login** and **Show in Dock**.

### Why an unpacked extension?

Chrome on macOS only installs extensions from the Chrome Web Store (or by enterprise policy). An
unpacked, Developer-mode extension is the one way to ship it inside the app: it keeps working across
Chrome restarts and updates, but has to be loaded once per profile, and a managed (work) profile can
block Developer mode. The manifest carries a fixed `key`, so if it's later published to the Web Store
(unlisted is fine) it keeps the same ID and the app works with either.

## Shortcuts

Only active while Chrome is in front. Rebind or turn off any of them in Settings → Shortcuts; the menu
bar menu shows the current keys.

| Default | Action |
| --- | --- |
| ⌘T | Command bar → new tab (type `drive` ⇥ or `conf` ⇥ to search a site) |
| ⌘L | Command bar for the current tab (off by default) |
| ⌘S | Hide or keep the sidebar open (hidden: peek from the window's left edge) |
| ⌃⌘→ / ⌃⌘← | Next / previous space |
| ⌃1–9 | Go to space 1–9 |
| ⌘D | Save current tab to the space |
| ⇧⌘C | Copy current URL |

## Releasing

`scripts/release.sh` archives a Release build, signs it with the Developer ID certificate,
notarizes and staples the app, wraps it in a drag-to-Applications DMG, and signs, notarizes and
staples the DMG too (the same flow as BlabberFlow). Setup notes are at the top of the script; the
notarization login saved for BlabberFlow (`blabberflow-notary`) works for this app as well.
Output: `build/release/BrowserSideKick-<version>.dmg` and a `BrowserSideKick.dmg` copy for the
GitHub release.
