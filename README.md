# Sidekick Sidebar

Sidekick Sidebar is a free Mac app that gives you a vertical sidebar for your tabs, the way Arc did it: Spaces,
pinned tabs, folders, Favorites, a command bar and an archive of everything you closed. It is an alternative for
Arc users who want to keep that way of working in Chrome.

It is not a browser. Your pages still open in Chrome. The sidebar sits at the edge of the screen, and
each tab you click opens in a clean browser window with no tab bar of its own.

## A sidebar for each browser window

Like Arc, the sidebar is part of the window: it sits at the left edge of its page and moves with it, on any screen.
Each Chrome profile gets its own sidebar window as soon as one of its windows comes to the front, with
its own Space and selected tab (the Spaces themselves are shared). Drag a page to another screen and its sidebar
comes along; drag one page out of several and it becomes a new sidebar window there. Other apps cover a sidebar just
as they cover its page. Window › New Window (⌘N) makes another one for the same profile; Close Window (⇧⌘W) closes
one without closing or archiving anything.

## Pause any time

Pause Sidekick Sidebar to get normal Chrome tabs back instantly: press ⌃⌥⌘S, or use the app menu, the Dock icon's
menu or Settings › General. Your open tabs move, still loaded, into one normal Chrome window with its tab bar, and
the sidebar stays out of the way. Resume (the same shortcut, or click the Dock icon) puts them back in the sidebar.
It stays paused until you resume, even after a restart.

## A one-minute welcome

The first time it opens, a short welcome sets things up: it finds your Chrome profiles and helps you add the
extension to each, shows what's in Arc so you can bring all of it or pick Spaces (and which Chrome profile each goes
to), and shows the handful of shortcuts worth knowing. Skip it at any step.
Replay it any time from Help › Welcome & Tour.

## Import from Arc

Import everything in one click, or choose Spaces and where each goes. You can do it again any time from
Settings › Advanced › Import from Arc or the welcome. It only adds what isn't there yet, and Arc's own files are
only read, never changed.

## Your data stays on your Mac

- It never reads your passwords, cookies or browsing history. Those stay inside each browser.
- Your Spaces and tabs are saved in an encrypted file on your Mac, with the key in your Mac's Keychain.
- There is no account, no analytics, no crash reporter and no ads. Nothing about you or your tabs is sent anywhere.
- It goes online for two things only: a daily check for a new version (a small list of releases; you can turn it
  off in Settings › General), and each site's icon for your tabs, fetched once without cookies and kept on your Mac.

## What you need

- macOS 15 or later.
- Chrome: add the Sidekick Sidebar Bridge extension to each Chrome profile you want in the sidebar. It is the
  small piece that lets the app open and follow its own Chrome windows.

## Install

Download the latest DMG from https://sidekick.howappsrun.com or the Releases page, open it and drag Sidekick Sidebar to Applications. The app is
signed and notarized by Apple, and it updates itself.

## Build it yourself

You need Xcode 16 or later.

```sh
swift test                     # unit tests
scripts/make-app.sh            # a development build in ~/Applications/Sidebar Dev.app
```

To try the Chrome side, load `Extension/Chrome` as an unpacked extension (chrome://extensions › Developer mode ›
Load unpacked). An unpacked copy gets its own extension id: add that id to `ChromeHelper.extensionIDs` in
`Sources/SidebarCore/Bridge.swift` so the app accepts it.

## Safety rules the app follows

- Hiding a tab, a Space or the sidebar never closes anything.
- Tabs close one at a time. Every closed tab goes to the Archive, and ⌘Z brings the last one back.
- Saves are atomic, with a daily backup kept for 14 days.
- It only acts on browser windows it can prove are its own.

## License

MIT. See [LICENSE](LICENSE).

Sidekick Sidebar is an independent project. It is not made by or affiliated with The Browser Company or Arc.
