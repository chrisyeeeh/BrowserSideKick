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

1. Build and run the app in Xcode.
2. In each Chrome profile: `chrome://extensions` → Developer mode → Load unpacked →
   `~/Library/Application Support/BrowserSideKick/ChromeExtension` (Settings → Chrome → Show Folder).
3. Settings → Chrome → **Link** each profile.

4. Optional: Settings → Search → set your Confluence site in the `conf` shortcut, or import engines from Chrome.
5. Optional: Settings → Import & Export → **Import from Arc**.

## Shortcuts (only while Chrome is in front; each can be turned off)

| Keys | Action |
| --- | --- |
| ⌘T | Command bar → new tab (type `drive` ⇥ or `conf` ⇥ to search a site) |
| ⌘L | Command bar for the current tab (off by default) |
| ⌘S | Hide / show sidebar (hidden: peek from the window's left edge) |
| ⌘D | Save current tab to the space |
| ⇧⌘C | Copy current URL |
| ⌃1–9 | Switch space |
