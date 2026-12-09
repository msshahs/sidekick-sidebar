# Changelog

## [1.0.2] - 2026-12-08

- Theme editor: type a colour code (like #444e6c) to use any colour. Dark colours show exactly as typed.
- Import from Arc: Arc's see-through dark Spaces now come in as light as Arc shows them, not as their darker saved colour.

## [1.0.1] - 2026-12-07

- Safari support is removed (it crashed on some Macs): Sidekick Sidebar works with Chrome only. Saved Safari Spaces
  and Favorites are dropped when the app starts, with their tabs kept in the Archive; a sidebar left with no Space
  gets an empty Home for the first Chrome profile. The welcome no longer asks about Safari, and the app no longer
  asks macOS to control other apps (no Apple Events permission).
- Settings › Advanced › Reset Everything…: removes all Spaces, tabs, the Archive, routes and settings (the saved data
  and its backups go to the Trash), gives Chrome its open pages back in a normal window, and restarts into Getting
  Started.
- Settings › Profiles › Delete All Spaces…: deletes every Space of the selected profile (their tabs go to the Archive)
  and leaves it one empty Home. Other sidebar windows stay on their own Space.
- With "Show scroll bars: Always" (System Settings › Appearance), the sidebar list showed a second, system scroll bar
  in its own track beside the sidebar's thin one. The list now shows only the thin one.
- Site icons for every tab, pinned tab, folder child, Favorite and archived tab. Before, only tabs imported from Arc
  could show one (read from Arc's own icon cache), so everything else showed a grey square. Icons now come from the
  icon Chrome reports for the page, else the site's /favicon.ico or apple-touch-icon, and are kept per site in the
  app's data folder (so they show for tabs that aren't open, and after a restart). A site without any icon shows its
  first letter on a coloured tile.
- The Library opened by a two-finger swipe (or from a second sidebar window) could not be closed: its back button and
  Esc still belonged to the sidebar that first opened the Library. Its content now belongs to the sidebar that opened
  it each time, and swiping back (fingers to the left) also returns to the Spaces.
- Darker themes. A dark Space is now its colour, solid and deep, with nothing light over it (a black Space is black,
  not grey); a brighter colour set to dark is deepened. The colours that were shown before become the light set
  (light Spaces keep Arc's frosted look). The Default Space follows the Mac: pale lavender in Light mode, near-black
  in Dark mode. The theme picker gets a "Dark" page of deep solid colours (navy, plum, forest, charcoal, black, teal,
  wine, indigo, espresso). Text and icons pass WCAG AA contrast (4.5:1) on every colour, background, hover and
  selected row (secondary text is a little darker in light Spaces for that).
- Folder contents read as inside their folder: like Arc, a folder's tabs (and nested folders) shift right 16 pt per
  level, their hover and selection highlight included (before, only the icon and title moved, so the highlight
  started at the folder's own edge).
- Closing the tab that's showing picks the next one the way Arc does, and never switches Space: the tab shown just
  before it if it's in the same Space and open, else the tab above it, else the one below, else nothing (the Space
  shows empty). Before, nothing was picked, so Chrome brought its next window forward, often another Space's tab, and
  the sidebar followed it there. Clear and Archive Tabs Below leave nothing selected instead of opening each next tab.
- Theme editor opens on the Space's own colour and mode (its swatch ringed, on its page); the ring shows on white and
  black swatches too; light and dark work without picking a colour (they pin the Default look); the mode buttons say
  what they do.
- The Library's background is the Space's colour, deep and solid (no washed-out light themes), and its text passes
  AA. The command bar's selected row and hints, and the icon picker's selected tab, pass AA too.
- Menus list only what works: Share Space, Live Folders, Export into Folder, Share Folder, Change Icon, Mute, Edit,
  and the Favorite's dead items are gone. Move to lists only the other Spaces. The folder's Delete says it keeps the
  tabs ("Delete Folder, Keep Its Tabs"); "Remove from Favorites" says where the tab goes.
- After dragging a page, its sidebar is put back on top of it (another app could sit between them).
- Rearranging displays no longer splits or merges sidebar windows; each follows its page.
- Quitting Chrome and opening it again: its start window is glued to its sidebar at once.
- A page taken over while it finished loading shows its title in the sidebar (not its address).
- A page in full screen: its sidebar steps aside, and comes back glued when the page leaves full screen.
- After a restart, a sidebar window remembered for a Chrome profile that isn't open any more (no page) no longer floats
  over another profile's window (or comes back with a Dock click); it goes once another profile is up in Chrome.
- ⌘Tab back to Chrome: the sidebar always comes back above its page (it is re-stacked again just after Chrome's
  windows actually come forward, and just after a new page window appears).
- Chrome opened after Sidekick Sidebar (re)started: its New Tab start window now moves beside its sidebar. It was
  left where it was (under the sidebar) when the remembered sidebar window still listed last session's closed pages,
  or already had the frame the start window fits to.
- Typing one of Chrome's own pages in the sidebar ("chrome://extensions", "about:blank", "view-source:…", "file:///…")
  opens it instead of searching Google for it; "edge://" and "brave://" open the same Chrome page. Not in Safari.
- Using a sidebar on one screen never brings the other screen's sidebar forward: when Chrome briefly focuses another
  of its windows while showing the page you clicked, that window no longer becomes active or rises over other apps.
  When Chrome comes to the front, only sidebars whose pages came forward are re-stacked.
- ⌘S hides or shows only the sidebar you're in (its page or its sidebar), on that screen; one press that reaches
  both the shortcut and the menu counts once. The shortcuts stay on while any of your sidebar pages has focus, so
  ⌘S no longer reaches Chrome's "Save Page As…" after switching between profiles or screens.
- Edge reveal: the edge is a small band, easy to hold even where another display continues past it, and the mouse
  on another display never reveals a sidebar by itself.
- A new Chrome profile's plain New Tab window (and Chrome's start window) moves beside its new sidebar at once; a page
  typed into it is taken over right where it is.
- A fresh setup with no last tab leaves Chrome's start window as a blank new tab instead of opening the first
  Favorite.
- Importing Spaces into a profile that only had the untouched starter "Home" removes that Home.
- Profiles are named like their Chrome profiles (no more "Chrome" for the first one).
- Closing a sidebar window's last page from the sidebar (its × or ⌘W) closes that sidebar window too, like closing
  it in Chrome.
- Chrome extension 1.1.3: "fit" for plain New Tab windows; a taken-over tab keeps its window's place; a page typed into
  a new profile's first window (opened while Chrome was already running) is taken over too.

## [1.0.0] - 2026-12-02

First public release.

- A vertical sidebar beside Chrome and Safari: Spaces, pinned tabs, folders, Favorites, split view and a command bar.
- Import from Arc in one click: Spaces, pins, folders, Favorites and link rules.
- Each tab opens in its own browser window without a tab bar.
- Archive of closed tabs with restore, and ⌘Z to reopen the last one.
- Profiles: separate Spaces per Chrome profile and for Safari.
- Encrypted local storage with daily backups.
- Chrome stays connected through app updates and restarts: the extension's helper waits for the app instead of
  quitting, so the sidebar reconnects within a second of the app starting; a connection left hanging by a stopped
  app is noticed and replaced.
- A sidebar for each browser window, like Arc: glued to its page's left edge and moving with it to any screen
  (displays above or left of the main one too). Each Chrome profile and Safari gets its own sidebar window at once,
  with its own Space and selected tab over the same Spaces. Dragging one page of several to another screen makes it
  a new sidebar window there; a page dropped where its sidebar doesn't fit is moved or shrunk to fit. Other apps
  cover a sidebar the way they cover its page; nothing on another screen hides it. New Window (⌘N), Close Window
  (⇧⌘W); the layout is remembered.
- Chrome is always started through macOS (Launch Services), never as the app's own child process, so macOS no longer
  asks about Sidekick Sidebar "modifying apps" when Chrome updates itself.
- Automatic updates (daily check, can be turned off).
- A one-minute welcome: finds your Chrome profiles (and which extension belongs to which), lets you choose which Arc
  Spaces to import and into which profile, asks for Safari only if you want it, a short tour with looping demos,
  and a few preferences. Skip at any step; replay from Help › Welcome & Tour. Nothing is imported silently any more.
- Pause Sidekick Sidebar (⌃⌥⌘S, the app menu, the Dock menu or Settings) to get normal Chrome tabs back instantly: your
  open tabs move, still loaded, into one normal Chrome window. Resume puts them back in the sidebar.
