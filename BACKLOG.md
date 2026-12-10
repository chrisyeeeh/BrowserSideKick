# Backlog

Status key: **Built, untested** means the code is on the branch but hasn't been compiled or tried
on a Mac yet (it was written in a cloud session with no Xcode). **Local** means it needs a Mac to
work on at all.

**Desktop check, 2026-12-09 (release 1.1):** the branch builds in Debug and Release with no
warnings or errors; no compile fixes were needed. Settings › General (Favorites), Menu Bar and
Import & Export render correctly (debug snapshots). Tried live in the app: Menu Bar › Add Current
Tab pins the front tab with its favicon and title; pasting a link adds it with a tidied title;
Add Current Tab turns off once that tab is pinned; Remove works. **Not tried yet:** anything that
needs the sidebar on screen with Chrome in front (favorites reorder and +N tile, copy URL button,
width popover, Convert to Space, fade-out), opening a pinned link in its profile, the menu bar
menu itself, and a real backup to iCloud Drive / Google Drive / Dropbox.

## 1. Turn a folder into a space — Built, untested

Right-click a folder in a space's saved tabs › **Convert to Space**. The new space:

- takes the folder's name, a 📁 emoji and the same Chrome profile, and sits right after the space
  the folder came from;
- keeps the folder's contents, subfolders included;
- leaves any of those tabs that are open now where they are, as Today tabs.

Code: `AppModel.convertFolderToSpace`, `ItemMenu` in `SidebarView.swift`.

To check on the Mac:
- [ ] Builds.
- [ ] Converting a folder with open tabs: they drop into Today, nothing duplicates.
- [ ] ⌃1–9 order still feels right with the new space in the middle.
- [ ] Decide: should it switch to the new space straight away? It doesn't now, because switching
      opens a new Chrome window.

## 2. Sidebars that stay with every Chrome window — Local

What happens today, and why (from reading `SidebarController.layout()` and `AppModel.reconcile`):

- **Switching to another app hides every sidebar.** By design: `layout()` hides everything when
  Chrome isn't frontmost, because the panels sit at the `.floating` window level and would cover
  other apps' windows if left up.
- **Switching between a work-profile and a personal-profile window sometimes hides the sidebar.**
  Each profile's extension reports focus on its own, so for a moment both profiles (or neither)
  can say they have the focused window. `currentWindow` can land on the window that's now behind;
  the main sidebar then docks beside that one, and the front window's own sidebar is suppressed
  because it would overlap.
- **Hiding with several windows open flickers.** The main sidebar slid away but the others were cut
  instantly (`orderOut`), while Chrome's windows widened back at the same moment.

Plan:
- [ ] Put the panels at the normal window level and order each one directly above its own Chrome
      window (`order(.above, relativeTo:)` with the window number from `CGWindowListCopyWindowInfo`),
      re-ordering when apps activate. Then they stay visible when another app is in front, and that
      app's windows still cover them like any other window. They'd hide only when their Chrome window is
      minimized, on another Space, or hidden. Test that ordering relative to another app's
      window works, plus Stage Manager and Mission Control.
- [ ] Take the front Chrome window from the window server (front-to-back order from
      `CGWindowListCopyWindowInfo`, matched to live windows by bounds) instead of trusting the
      extensions' `focused` flags, so switching profiles can't pick the wrong window.
- [x] Fade the other windows' sidebars out on the same curve as the main one instead of cutting
      them (`SidebarController.fadeOut`). Built, untested.
- [ ] If it still flickers: give Chrome its width back after the slide finishes, not during it
      (`modeChanged`).

## 3. Copy URL button — Built, untested

A link button at the right end of the address field copies the active tab's URL; it turns into a
checkmark for a moment. ⇧⌘C still does the same from the keyboard.

Code: `CopyURLButton` and `TopBar` in `SidebarView.swift`, `AppModel.copyActiveURL(in:)`.

- [ ] Builds; the button doesn't steal the click from the address field.

## 4. Favorites grid: rows, columns, reordering — Built, untested

- Settings › General › Favorites: **Columns** (Automatic, or 2–8) and **Rows** (Show all, or 1–6).
  Fewer columns make wider tiles, and they get taller to match (36–76 pt), with bigger icons.
- Past the row limit, the last tile shows **+N** and unfolds the rest; a chevron folds them again.
- Reordering: before, a dropped tile always went to the **end**: tiles had no drop target of their
  own. Now a dragged favorite takes a tile's place as soon as the pointer reaches it, so the grid
  makes way while you drag, like the Dock. Tabs dragged in from the list land before the tile you
  drop on, with an accent bar showing where.

Code: `FavoritesGrid`, `FavoriteTile`, `FavoriteDropDelegate`, `MoreTile` in `SidebarView.swift`;
`favoriteColumns`/`favoriteRows` on `SidebarController`; `AppModel.reorderFavorite`.

- [ ] Builds.
- [ ] Live reorder works. It reads the dragged item off `NSPasteboard(name: .drag)` in
      `dropEntered`; confirm SwiftUI's `.draggable` string is readable there.
- [ ] Dragging a Today tab onto a tile inserts it before that tile.
- [ ] Favorites still drag out to the saved list and Today.
- [ ] Tile sizes look right at 2, 3 and 4 columns, docked and peeking.

## 5. Automatic backups to iCloud Drive, Google Drive or Dropbox — Built, untested

Settings › Import & Export › Automatic backup:

- **Back up to**: the iCloud Drive, Google Drive and Dropbox folders found on this Mac (it makes a
  "BrowserSideKick Backups" folder inside), or any other folder.
- **How often**: Off, every hour, day or week. It skips a backup when nothing has changed since the last one.
- **Each backup**: replace the last one (a single "BrowserSideKick Backup.json"), or add a new dated
  file each time, keeping the last 10, 30 or 100, or all; older ones go to the Trash.
- **Back Up Now**, the time of the last backup, and any error. Restore… opens in the backup folder.

The files are the same JSON as Export, so Restore reads them. Code: `BackupManager.swift`,
`AutomaticBackupSection` in `DataSettings.swift`.

- [ ] Builds.
- [ ] macOS asks for access to iCloud Drive or the cloud provider the first time; the backup works
      after allowing it, and after a relaunch.
- [ ] Google Drive lands in "My Drive"; Dropbox in the right account.
- [ ] Add-new mode trims to the chosen count.
- [ ] Add to the README once tested.

## 6. Quick width slider — Built, untested

A ↔ button in the sidebar's top bar opens a width slider with Narrow, Default and Wide presets.
The right edge also shows a grip line on hover, and double-clicking it resets to the default
width. The slider in Customize Space and Settings is still there.

Code: `WidthPopover`, `ResizeHandle` in `SidebarView.swift`.

- [ ] Builds; dragging the slider resizes smoothly and Chrome makes room.

## 7. Links pinned to the menu bar — Built, untested

For links that don't belong to any one space (e.g. Claude artifacts). They're listed at the top
of the menu bar menu under **Pinned Links** (folders would show as submenus), and in the Dock menu.

- **Pin:** "Pin Current Tab Here" in the menu bar menu; "Pin to Menu Bar" when you right-click a Today tab
  or a saved tab in the sidebar; or paste a link / "Add Current Tab" in Settings › Menu Bar. Pinning
  is a copy: the tab stays where it is in the sidebar. Titles get tidied like saved tabs.
- **Profile:** Settings › Menu Bar › "Open links in" sets the default (or "The profile in front"),
  and each link can override it.
- **Opening:** if the link is already open in that profile, that tab comes forward; otherwise it
  opens in that profile's front window, a new window if it has none, or launches Chrome in that profile if the
  extension isn't connected.
- Settings › Menu Bar also renames (inline), reorders (drag), opens and removes links.
- They also show up in the ⌘T command bar, badged "Menu Bar".

Stored in `library.json` as `menuBarLinks` and `menuBarProfile`, with a `profileDir` override on
each link, so backups and Export include them. Code: `MenuBarSettings.swift`, `MenuBarLinkItem` in
`MyApp.swift`, the "Menu bar links" section of `AppModel`, `LibraryStore.Location.menuBar`.

- [ ] Builds.
- [ ] Favicons show in the menu. A menu can only show icons that are already cached, so they're
      prefetched at launch and when pinned. Check they appear on the first open after a relaunch.
- [ ] A link set to the work profile opens there while a personal window is in front, and focuses
      an existing tab instead of duplicating it.
- [ ] "Edit Pinned Links…" opens Settings on the Menu Bar pane, including when Settings is already open.

## 8. Smoother unhide — Built, untested

Hiding looked good because Chrome widens back under a sidebar that's sliding away. Unhiding did the
opposite: Chrome narrowed straight away while the sidebar was still invisible, so the window jumped
and left a gap. Now the sidebar slides in over the page first, and Chrome makes room underneath it
just after it lands (`SidebarController.holdPushWhileSliding`, 0.36 s). The other windows' sidebars
wait the same way.

- [ ] Unhide with the window against the screen's left edge: no gap or jump.
- [ ] Toggling quickly (hide, unhide, hide) doesn't leave a window narrowed or a sidebar stuck.
- [ ] The sidebar material is translucent: check that Chrome resizing underneath doesn't show through.

## 9. Tab groups in Today — Built, untested

Chrome tab groups now show in Today, below the saved tabs, drawn like saved folders: a folder icon
in the group's color, the group's name, its tabs indented underneath. Click to fold (a folded group
shows its tab count); a group starts folded if it's collapsed in Chrome, and after that folding in
the sidebar is separate from Chrome's tab strip. **Clear** closes grouped tabs with the rest of Today.
Right-click a group for Save Group as Folder (saves its tabs as a folder in the space; they move up
into it), Ungroup Tabs, and Close Group; hovering shows an × to close it.

Saved tabs that sit in a group still show in the saved list, not under the group, so a group whose
tabs are all saved doesn't appear in Today.

The extension (now 1.2.0) sends each window's groups and each tab's group, listens for group
changes, and has an `ungroupTabs` command. It needs the `tabGroups` permission; the app already tells
an out-of-date extension to reload, which picks up the new manifest. The demo data has a purple
"Research" group so debug snapshots show it.

Code: `TodaySection.entries`, `TabGroupRow`, `LiveTabGroup.tint` in `SidebarView.swift`; the
"Tab groups" section of `AppModel`; `LiveTabGroup` in `ChromeBridge.swift`; `background.js`.

- [ ] Builds; debug snapshot shows the Research group.
- [ ] Each profile's extension reloads to 1.2.0 on its own, and Chrome doesn't turn it off or ask
      about the new permission (it's an unpacked extension, so it shouldn't).
- [ ] Claude in Chrome's group appears and updates live as it opens and closes tabs.
- [ ] Renaming or recoloring a group in Chrome updates the row.
- [ ] Fold animation, and tabs gliding between a group and the saved list.

## 10. Hiding Chrome's tab strip — Not possible from the extension

No extension API can hide or move Chrome's tab strip. Chrome itself now has vertical tabs
(Settings › Appearance › Tab strip position › Side), which removes the strip across the top but
adds Chrome's own tab list on the left (it can collapse to icons). It's a browser setting, so the
app can't turn it on; at most Settings could link to that page.
