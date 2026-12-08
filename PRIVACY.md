# Privacy

Sidekick Sidebar doesn't collect any data.

- There are no accounts, analytics, crash reporters or ads.
- It never reads passwords, cookies or browsing history from any browser.
- Your Spaces, tabs, folders and settings are stored on your Mac only, in
  `~/Library/Application Support/SidebarApp` (encrypted, with the key in your Keychain).
- Importing from Arc reads Arc's sidebar file on your Mac, only when you choose to import. Arc's files are never changed.
- To tell your Chrome profiles apart, the app reads Chrome's list of profile names and, in each profile's folder,
  only the extension's own small storage folder (where the extension keeps its random profile id). Nothing else in
  your Chrome folders is read.
- The Chrome extension talks only to the app on the same Mac, through Chrome's native messaging. It keeps a random
  id per Chrome profile so each profile can have its own Spaces.
- A small connection log (`connections.log` in the same folder) records when browsers connect and disconnect, with
  short hashes of the profile ids, so connection problems can be diagnosed. It holds no titles, addresses or names
  and is never sent anywhere.
- Help › Record Test Session (off unless you turn it on) writes a log of what the sidebars do, with ids and short
  hashes only, to `test-session-<time>.log` in the same folder, for you to share if you report a problem.
- Site icons: for a tab whose icon it doesn't have yet, the app downloads that site's icon (the address Chrome
  reports for the page's icon, or the site's `/favicon.ico` or `/apple-touch-icon.png`), without cookies, so the site
  sees a plain request for its icon and nothing about you. Icons are kept in the `Favicons` folder next to your
  Spaces, one per site.
- Once a day the app downloads `https://sidekick.howappsrun.com/appcast.xml` to see whether a new version exists.
  That request carries the app's version, like any download, and nothing else. You can turn it off in
  Settings › General.
