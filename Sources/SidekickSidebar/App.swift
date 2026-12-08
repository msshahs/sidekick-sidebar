import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SidebarCore
import Sparkle
import SwiftUI

@main
struct SidekickSidebarApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate

  var body: some Scene {
    // The sidebar is an AppKit panel (see AppDelegate); this never-shown scene only carries the menus and shortcuts.
    Window("Menus", id: "menus") { EmptyView() }
      .defaultLaunchBehavior(.suppressed)
      .commands { SpaceCommands(current: delegate.current) }
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  /// Our own data folder. Arc's folder is only ever read, on first launch, to import.
  /// SIDEBAR_DATA_DIR lets tests run fully separate from the user's real sidebar (own data, own socket).
  static let folder = ProcessInfo.processInfo.environment["SIDEBAR_DATA_DIR"].map { URL(filePath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/SidebarApp")
  static let testing = ProcessInfo.processInfo.environment["SIDEBAR_DATA_DIR"] != nil
  /// Test runs fetch no site icons (made-up addresses) unless SIDEBAR_FETCH_ICONS asks for it.
  static let fetchIconsInTests = ProcessInfo.processInfo.environment["SIDEBAR_FETCH_ICONS"] != nil
  /// Test runs with SIDEBAR_HEADLESS: nothing appears on screen (no Dock icon, invisible windows, no global
  /// shortcuts), so tests never get in the way of whoever is using the Mac.
  static let headless = testing && ProcessInfo.processInfo.environment["SIDEBAR_HEADLESS"] != nil
  #if DEBUG
  let store = Store(folder: folder, keys: FileKeys(url: folder.appending(path: "dev.key")))
  #else
  // Data saved by a development build (its dev.key) stays readable. Test runs never touch the Keychain: they keep
  // a key file in their own test folder.
  let store = Store(folder: folder, keys: testing ? FileKeys(url: folder.appending(path: "dev.key"))
                                                  : KeychainKeys(service: "SidebarApp", adopting: folder.appending(path: "dev.key")))
  #endif

  override init() {
    if !Self.testing, Bundle.main.bundleIdentifier != DefaultsMigration.oldDomain {
      DefaultsMigration.run(from: UserDefaults.standard.persistentDomain(forName: DefaultsMigration.oldDomain), into: .standard)
    }
    super.init()
  }

  /// Sparkle updates, only in builds that carry the update key (release builds; development builds never update).
  /// Daily checks by default (Info.plist). The "updateFeedURL" default points a test build at a local feed.
  static let updater: SPUStandardUpdaterController? = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") == nil
    ? nil : SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: feed, userDriverDelegate: nil)
  private static let feed = UpdateFeed()

  /// No saved Spaces were found at launch (a new Mac, or a new user).
  private var firstRun = false
  /// Where Arc's files are read from: the user's Arc folder; SIDEBAR_IMPORT_DIR (tests only) for made-up ones.
  static var arcFolder: URL { ProcessInfo.processInfo.environment["SIDEBAR_IMPORT_DIR"].map { URL(filePath: $0) } ?? ArcImport.folder }

  /// Saved state if we have one; otherwise an empty Home Space (the welcome offers Arc's).
  lazy var firstState: SidebarState? = {
    let s: SidebarState
    let loaded: SavedState?
    do { loaded = try store.load() } catch {
      // Never save over data we couldn't read (e.g. the wrong key): keep a copy of it first.
      NSLog("%@", "Sidebar: couldn't read the saved Spaces: \(error)")
      let keep = Self.folder.appending(path: "Unreadable-\(Int(Date.now.timeIntervalSince1970))")
      try? FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true)
      for name in ["state.bin", "Backups"] {
        try? FileManager.default.copyItem(at: Self.folder.appending(path: name), to: keep.appending(path: name))
      }
      loaded = nil
    }
    if let saved = loaded {
      s = SidebarState(saved: saved)
      // Older saves kept Arc's routes without their Space; read them again from Arc (read-only).
      if s.rules.contains(where: { $0.toSpace && $0.spaceID == nil }), let arc = try? ArcImport.load(from: Self.arcFolder), arc.rules.contains(where: { $0.spaceID != nil }) {
        s.rules = arc.rules
      }
    }
    // First run: one empty Home Space. Nothing is imported until the welcome asks (it offers Arc's Spaces).
    else { s = .empty(); save(s); firstRun = true }
    s.data.onChange = { [weak self] in self?.scheduleSave() } // the shared Spaces, pins and archive
    return s
  }()
  private var pendingSave: Task<Void, Never>?

  // MARK: sidebar windows (each sidebar glued to its browser window, like Arc's windows)

  /// The sidebar the menus act on, for SwiftUI's menus (built once).
  let current = CurrentSidebar()
  static weak var shared: AppDelegate?
  private var windows: [SidebarWindow] = []
  private var model = SidebarWindows()
  private var activeWindow: SidebarWindow? { windows.first { $0.id == model.active } ?? windows.last }
  /// The active sidebar's state: ⌘S, ⌘T, swipes, the Library, Settings and the command bar act on it.
  var state: SidebarState? { activeWindow?.state ?? firstState }
  private var panel: NSPanel? { activeWindow?.panel }
  private var commandBar: CommandBar? { activeWindow?.commandBar }
  private var visibility: SidebarCore.Visibility {
    get { activeWindow?.visibility ?? SidebarCore.Visibility() }
    set { activeWindow?.visibility = newValue }
  }
  private var edge: EdgeTrigger {
    get { activeWindow?.edge ?? EdgeTrigger(width: Self.width) }
    set { activeWindow?.edge = newValue }
  }
  /// Pause is global: every sidebar pauses and resumes together.
  private var paused = UserDefaults.standard.bool(forKey: "paused")

  private func window(_ id: Int?) -> SidebarWindow? { windows.first { $0.id == id } }
  private func window(owning key: String) -> SidebarWindow? { window(model.owner[key]) ?? activeWindow }
  /// The page area of a sidebar window (AppKit coordinates): where its pages sit, the sidebar glued to its left.
  private func pageRect(_ w: SidebarWindow) -> CGRect? { model.window(w.id)?.frame }
  private func setActive(_ w: SidebarWindow?) {
    guard let w, model.active != w.id || current.state !== w.state else { return }
    model.activate(w.id)
    current.state = w.state; current.count = windows.count
    TestRecorder.log("active", ["window": w.id, "profile": TestRecorder.hash(w.profile)])
    saveLayout()
  }
  /// The user used this sidebar window (a row, its sidebar, a search, ⌘S): it's active, and for a moment browser
  /// focus reports about other windows don't take that away (SidebarWindows.focusMayActivate).
  private func use(_ w: SidebarWindow?) {
    guard let w else { return }
    model.used(w.id, now: .now)
    setActive(w)
  }
  /// The page that has keyboard focus in the browser, if one of ours got it after any sidebar was clicked.
  private var focusedPage: String?
  /// The sidebar window the keyboard is in: the window of the focused page, or the sidebar clicked last. ⌘S acts on it.
  private var keyboardWindow: SidebarWindow? {
    focusedPage.flatMap { k in window(model.owner[k]) } ?? windows.first { $0.panel.isKeyWindow } ?? activeWindow
  }
  static var screenFrames: [CGRect] { Display.all.map(\.visibleFrame) }

  private var bridge: BridgeServer?

  /// Starts the private socket the browser extensions connect to, and wires the sidebar to it.
  private func startBridge() {
    let server = BridgeServer(path: Self.folder.appending(path: "bridge.sock").path) { [weak self] event, profile in
      Task { @MainActor in self?.receive(event, from: "Chrome", profile: profile) }
    }
    server.onDrop = { profile in
      Task { @MainActor [weak self] in
        ConnectionLog.add("closed", profile: profile, folder: nil); TestRecorder.log("browser-left", ["profile": TestRecorder.hash(profile)])
        self?.profileLeft(profile)
      }
    }
    do {
      try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: Self.folder.path)
      try server.start()
    } catch { NSLog("%@", "Sidebar: browser bridge failed to start: \(error)"); return }
    bridge = server
    // "Still here" to every connected browser, so an extension holding a stale connection can tell and reconnect.
    pinger = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak server] _ in server?.broadcast(.ping) }
  }
  private var pinger: Timer?

  /// Chrome (or this Chrome profile) isn't running, so its extension isn't connected: start it, and send the
  /// tab once that profile says hello.
  private var pending: (command: BridgeCommand, profile: String?, at: Date)?
  private func launchBrowser(then command: BridgeCommand, profile: String?, folder: String?) {
    pending = (command, profile, .now)
    // A profile's own Chrome folder: --profile-directory opens a window in that profile.
    ChromeProfiles.launch(folder.map { ["--profile-directory=\($0)"] } ?? [])
  }

  /// Settings › Profiles › Chrome profile: open that Chrome profile; the first of its windows to come to the
  /// front (or its extension connecting for the first time) tells us which connection it is.
  private var pendingLink: (key: String, before: Set<String>, at: Date)?
  private func linkChrome(_ key: String, folder: String) {
    pendingLink = (key, bridge?.connectedProfiles ?? [], .now)
    trace("linking a sidebar profile to Chrome profile folder \(folder)")
    ChromeProfiles.launch(["--profile-directory=\(folder)"])
  }

  private func flushPending(from profile: String?) {
    guard let p = pending, p.profile == nil || p.profile == profile else { return }
    pending = nil
    if Date.now.timeIntervalSince(p.at) < 30 { send(p.command) } // a click from long ago is stale
  }

  // MARK: activity log

  /// Every message to the browser goes through here, so it shows up in the activity log.
  /// What a browser reports (Chrome's extension).
  private func receive(_ event: BridgeEvent, from browser: String, profile: String?) {
    trace("← \(browser): " + describe(event))
    guard let any = activeWindow?.state ?? firstState else { return }
    // Which sidebar profile this is: a Chrome profile (read from Chrome's folders at hello, see ChromeProfileMap).
    var key: String?
    if let profile {
      if let link = pendingLink, Date.now.timeIntervalSince(link.at) < 20 {
        let newlyConnected: Bool = { if case .hello = event { return !link.before.contains(profile) }; return false }()
        if case .active = event { pendingLink = nil; any.linkChrome(link.key, toExtension: profile) }
        else if newlyConnected { pendingLink = nil; any.linkChrome(link.key, toExtension: profile) }
      }
      // A profile not mapped yet (its storage may not have been written at its first hello): look again, at most every 5 s.
      if case .hello = event { rescanFolders(any) } else if profileFolders[profile] == nil, Date.now.timeIntervalSince(lastScan) > 5 { rescanFolders(any) }
      let folder = profileFolders[profile]
      key = any.chromeConnected(profile, folder: folder, name: folder.flatMap { f in ChromeProfiles.list().first { $0.folder == f }?.name })
      if case .hello = event { trace("Chrome profile \(folder ?? "unknown folder") is extension profile \(profile.prefix(8))… → sidebar profile \(key ?? "-")") }
    }

    // A browser window of a profile came to the front (even a plain New Tab window): that profile's sidebar window
    // becomes active; a profile without one gets one at once, glued to that window. Chrome's empty start window
    // becomes the profile's sidebar window at the same frame (its last tab opens there).
    if !paused, let key {
      var frame: CGRect?
      switch event {
      case let .active(bounds):
        frame = bounds.map(Self.appKitRect) ?? NSWorkspace.shared.frontmostApplication.flatMap {
          Self.browsers.contains($0.bundleIdentifier ?? "") ? Self.frontWindowFrame(of: $0.processIdentifier) : nil
        }
      case let .startup(bounds): frame = bounds.map(Self.appKitRect)
      default: break
      }
      switch event {
      case .active, .startup:
        if let c = model.profileInFront(key, frame: frame, screens: Self.screenFrames, live: state?.live) {
          apply([c], page: nil)
          // A plain New Tab window (or Chrome's start window) that just got its sidebar: beside it at once.
          switch c {
          case let .opened(id, _, _), let .fitted(id, _):
            if frame != nil, let profile, let f = browserFrame(window(id)) { bridge?.send(.fit(bounds: f), to: profile); trace("→ fit the plain window beside sidebar \(id)") }
          default: break
          }
        } else { setActive(window(model.active)) }
      default: break
      }
      // A Chrome profile is up: sidebar windows of profiles that aren't (restored at launch, or left) and have no open
      // page go, so no empty panel floats over this profile's window (the last sidebar window always stays). Checked
      // 3 s later, and not in the app's first 5 s: profiles connect one after another (Chrome starting, the app restarting).
      switch event {
      case .hello, .active, .startup:
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
          MainActor.assumeIsolated {
            guard let self, Date.now.timeIntervalSince(self.launchedAt) > 5 else { return }
            let connected = self.bridge?.connectedProfiles ?? []
            let up = Set(self.state?.profiles.filter { $0.extensionID.map(connected.contains) ?? false }.map(\.key) ?? [])
            self.apply(self.model.dropStale(keep: up, live: self.state?.live), page: nil)
          }
        }
      default: break
      }
    }
    // Which sidebar window this is about: the one showing the page; a new tab from one of our pages goes to its
    // opener's window; one from another app, to its profile's window.
    let w: SidebarWindow? = {
      switch event {
      case let .focused(k), let .live(k), let .closed(k), let .moved(k, _): return window(owning: k)
      case let .updated(k, _, _, _, _): return window(owning: k)
      case let .adopted(_, opener, _, _):
        if let opener, let o = model.owner[opener] { return window(o) }
        guard let key else { return activeWindow }
        if let mine = model.windows(of: key).last(where: { $0.id == model.active }) ?? model.windows(of: key).last { return window(mine.id) }
        if let c = model.profileInFront(key, frame: nil, screens: Self.screenFrames) { apply([c], page: nil) }
        return window(model.active)
      default: return activeWindow
      }
    }()
    guard let w else { return }
    let state = w.state
    switch event {
    case let .adopted(k, _, _, _): model.show(k, in: w.id)
    case let .live(k) where model.owner[k] == nil: model.show(k, in: w.id)
    case let .closed(k): if let c = model.closed(k, live: state.live) { apply([c], page: nil) } // its last page: the window goes too
    case let .minimized(keys):
      for v in windows {
        let m = v.state.selectedTab.map(keys.contains) ?? false
        if v.visibility.pageMinimized != m { v.visibility.pageMinimized = m; refresh() }
      }
    case let .focused(k):
      focusedPage = k
      // Not when it's a side effect of the user using another sidebar window a moment ago (Chrome bringing that
      // page forward briefly focuses one of its other windows): then nothing here comes forward.
      if model.focusMayActivate(w.id, now: .now) { setActive(w); restack([w]) }
      if hotKeyState !== w.state { refresh() } // the shortcuts follow the keyboard
    case .blurred:
      // Focus left THIS profile's pages (each Chrome profile says so for its own windows; another profile's page may
      // already have focus, so the others keep theirs).
      for v in windows where key == nil || v.profile == key { v.state.apply(.blurred) }
      if let k = focusedPage, key == nil || window(model.owner[k])?.profile == key { focusedPage = nil }
    case .startup where !paused:
      // The start window's place now holds this profile's sidebar window: its last tab opens there, then the
      // extension closes the empty window.
      if let id = state.startupTab() { state.activate(id) }
    default: break
    }
    if case .blurred = event {} else { state.apply(event) }
    // The user moving one of our pages: its sidebar follows live; when the drag ends it fits (settleMoves).
    if case let .moved(k, b) = event {
      let f = Self.appKitRect(b)
      TestRecorder.log("page-frame", ["key": TestRecorder.hash(k), "frame": TestRecorder.rect(f)])
      if let c = model.pageFrame(k, f, now: .now) { apply([c], page: k) }
      scheduleSettle()
    }
    if case let .hello(name) = event {
      ConnectionLog.add("hello", profile: profile, folder: profile.flatMap { profileFolders[$0] }, detail: name)
      TestRecorder.log("browser-connected", ["profile": TestRecorder.hash(profile), "browser": browser])
      if let profile {
        bridge?.send(.ping, to: profile) // so the extension knows this app pings, and can spot a stale connection
        bridge?.send(pauseCommand(state), to: profile) // this profile follows Pause/Resume too
      }
      flushPending(from: profile)
      // Status for troubleshooting (and the future status panel): which browser connected, when.
      try? "\(name) connected \(Date.now.formatted(.iso8601))\n".write(to: Self.folder.appending(path: "status.txt"), atomically: true, encoding: .utf8)
    }
    // A tab taken over from the browser: move its window into its sidebar window's page area.
    if case let .adopted(k, _, _, _) = event { place(k) }
  }

  @discardableResult private func send(_ command: BridgeCommand) -> Bool {
    let ok = bridge?.send(command, to: state?.extensionID(of: command.key)) ?? false
    trace("→ " + describe(command) + (ok ? "" : "  (no browser connected)"))
    return ok
  }

  /// Activity log for testing together: clicks, shortcuts, what the browser reports, site names and page
  /// titles (never full web addresses). On this Mac only, in the app's private folder; development builds only.
  private func trace(_ line: @autoclosure () -> String) {
    #if DEBUG
    let url = Self.folder.appending(path: "activity.log")
    let text = Data("\(Date.now.formatted(date: .omitted, time: .standard))  \(line())\n".utf8)
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(text); try? h.close() }
    else { try? text.write(to: url); try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
    if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 1_000_000 {
      let old = Self.folder.appending(path: "activity.old.log") // keep it small: one previous file, then start over
      try? FileManager.default.removeItem(at: old); try? FileManager.default.moveItem(at: url, to: old)
    }
    #endif
  }

  private func label(_ key: String) -> String {
    let title = state?.liveInfo[key]?.title ?? state?.find(key)?.title ?? "?"
    return "\"\(title.prefix(40))\""
  }
  private func host(_ url: String?) -> String { url.flatMap { URL(string: $0)?.host() } ?? "-" }

  private func describe(_ e: BridgeEvent) -> String {
    switch e {
    case let .hello(b): "browser connected: \(b)"
    case let .live(k): "opened \(label(k))"
    case let .updated(k, url, title, loading, _): "page \(label(k)) → \(host(url)) \"\((title ?? "").prefix(40))\"\(loading ? " (loading)" : "")"
    case let .closed(k): "closed in Chrome \(label(k))"
    case let .focused(k): "focused \(label(k))"
    case .blurred: "focus left our windows"
    case let .minimized(keys): "\(keys.count) of our pages minimised"
    case .active: "a window of this profile came to the front"
    case .startup: "started with an empty window"
    case let .moved(k, b): "\(label(k)) moved to x=\(Int(b.minX)) y=\(Int(b.minY))"
    case let .adopted(k, opener, url, _): "took over a new tab → \(host(url))\(opener == nil ? "" : " (from one of our tabs)") key \(k.prefix(14))"
    case let .error(k, m): "error \(k.map(label) ?? ""): \(m)"
    }
  }
  private func describe(_ c: BridgeCommand) -> String {
    switch c {
    case let .open(k, url, _): "show \(label(k)) (\(host(url)))"
    case let .close(k): "close \(label(k))"
    case let .navigate(k, a): "\(a.rawValue) \(label(k))"
    case let .go(k, url): "load \(host(url)) in \(label(k))"
    case let .place(k, b): "place \(label(k)) at x=\(Int(b.minX)) w=\(Int(b.width))"
    case let .pause(keys): "pause: \(keys.count) tab(s) back to a normal window"
    case let .resume(bounds, _): "resume: \(bounds.count) tab(s) back to sidebar windows"
    case .ping: "ping"
    case let .fit(b): "fit the plain window at x=\(Int(b.minX)) w=\(Int(b.width))"
    }
  }

  // MARK: docking, visibility, shortcuts

  static let width: CGFloat = 257
  /// Chrome (and the test copy used by our own tests). More browsers come with their extensions.
  static let browsers: Set<String> = ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev",
                                      "com.google.Chrome.canary", "com.google.chrome.for.testing"]
  private let hotKeys = HotKeys()
  /// ⌃⌥⌘S, Pause / Resume: on all the time, in every app (⌃⌘S is the standard Show Sidebar key in Finder, Mail…).
  private let pauseKey = HotKeys(idBase: 1000)
  private var hotKeyMode = 0 // 0 off, 1 all (our window or the sidebar has focus)
  private let splitDrop = SplitDropOverlay()
  private let library = LibraryWindow()

  /// The browser area in AppKit screen coordinates (for centering the command bar over the page).
  /// The active sidebar window's page area (the command bar centres over it).
  private func pageArea() -> NSRect? { activeWindow.flatMap { pageRect($0) } }

  /// Chrome reports its windows in points from the top-left of the main screen; AppKit counts from the bottom-left.
  static func appKitRect(_ r: CGRect) -> CGRect {
    guard let main = Display.all.first else { return r }
    return CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height)
  }
  /// The other way round (the same flip).
  static func chromeRect(_ r: CGRect) -> CGRect { appKitRect(r) }

  /// The front window of an app, in AppKit screen coordinates (window frames only; no titles or contents are read).
  static func frontWindowFrame(of pid: pid_t) -> CGRect? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
          let main = Display.all.first else { return nil }
    for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
      guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.width > 100 else { continue }
      return CGRect(x: r.minX, y: main.frame.maxY - r.maxY, width: r.width, height: r.height) // CG is top-down
    }
    return nil
  }

  /// A sidebar's place: glued to the left of its page area, same top and height.
  private func dockFrame(_ w: SidebarWindow? = nil) -> NSRect? {
    guard let w = w ?? activeWindow, let page = pageRect(w) else { return nil }
    return SidebarWindows.sidebarFrame(for: page)
  }

  /// Where a sidebar window's pages go, in Chrome's coordinates: its page area, or (sidebar hidden with ⌘S) the page
  /// area widened over the sidebar's place.
  private func browserFrame(_ w: SidebarWindow?) -> CGRect? {
    guard let w, let page = pageRect(w) else { return nil }
    let area = w.visibility.pageFullWidth ? page.union(SidebarWindows.sidebarFrame(for: page)) : page
    return Self.chromeRect(area)
  }

  /// A tab's window frame, in the sidebar window showing it: its share of the page when it's in a split view (side
  /// by side), else the whole page.
  private func frame(for key: String) -> CGRect? {
    let w = window(owning: key)
    guard let peers = w?.state.splitPeers(of: key), let k = peers.firstIndex(where: { $0.id == key }) else { return browserFrame(w) }
    return slice(k, of: peers.count, in: w)
  }

  /// The k-th of `count` equal side-by-side slices of a sidebar's page area.
  private func slice(_ k: Int, of count: Int, in w: SidebarWindow? = nil) -> CGRect? {
    guard let full = browserFrame(w ?? activeWindow) else { return nil }
    let width = (full.width / CGFloat(count)).rounded(.down)
    return CGRect(x: full.minX + width * CGFloat(k), y: full.minY, width: width, height: full.height)
  }

  /// Arc's drag-a-tab-onto-the-page split. Only when a page is showing and the dragged row is another tab.
  private func startSplitDrag(_ id: String) {
    // Dragging inside the Library moves tabs between Spaces, not splits.
    guard let state, !state.libraryOpen, let cur = state.selectedTab, cur != id, state.live.contains(cur),
          state.find(id)?.kind == .tab, state.splitPeers(of: id) == nil, let page = pageArea() else { return }
    let panes = state.splitPeers(of: cur) ?? [state.find(cur)].compactMap { $0 }
    guard panes.count < 4, let node = state.find(id) else { return }
    splitDrop.onPreview = { [weak self] left in
      guard let self else { return }
      guard let left else { self.placeBrowserWindows(); return } // left the page: put everything back
      for (k, p) in panes.enumerated() where state.live.contains(p.id) {
        if let f = self.slice(left ? k + 1 : k, of: panes.count + 1) { self.send(.place(key: p.id, bounds: f)) }
      }
    }
    splitDrop.onDrop = { [weak self] dragged, left in
      self?.trace("split by dropping a tab on the page (\(left ? "left" : "right"))")
      state.makeSplit(cur, with: dragged, atStart: left)
      state.activate(dragged)
    }
    splitDrop.begin(page: page, panes: panes.count, title: state.title(of: node), icon: FaviconCache.image(for: id, url: state.liveInfo[id]?.url ?? node.url, chromeIcon: state.liveInfo[id]?.icon))
  }

  /// Re-evaluates each sidebar's visibility and the shortcuts. Sidebars don't hide because another app is in front:
  /// they're ordered above their pages, so other windows cover them exactly as they cover the browser.
  private func refresh() {
    guard let active = activeWindow else { return }
    let front = NSWorkspace.shared.frontmostApplication
    let frontID = front?.bundleIdentifier ?? ""
    for w in windows {
      let shows = "\(TestRecorder.hash(w.state.currentProfile))/\(TestRecorder.hash(w.state.space?.id))"
      if recorded[w.id] != shows {
        recorded[w.id] = shows
        TestRecorder.log("shows", ["window": w.id, "profile/space": shows])
      }
      w.visibility.paused = paused
      w.visibility.browserInFront = true
      if w.visibility.shown != w.panel.isVisible {
        trace("sidebar \(w.id) " + (w.visibility.shown ? "shown" : "hidden"))
        w.visibility.shown ? slideIn(w) : slideOut(w)
      }
      w.edgeTimer?.invalidate(); w.edgeTimer = nil
      if !w.visibility.docked, !w.visibility.closed, !paused { // hover at its page's left edge reveals it (⌘S hid it)
        w.edgeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self, weak w] _ in
          MainActor.assumeIsolated { if let w { self?.checkEdge(w) } }
        }
      }
    }
    // Our shortcuts while any of our page windows (of any sidebar window, on any screen) or a sidebar has focus, so
    // ⌘S never reaches the browser's "Save Page As…" there. ⌘S acts on the window the keyboard is in.
    let browserInFront = Self.browsers.contains(frontID) || Self.headless // headless tests: no real app in front
    let ours = !paused && (windows.contains { $0.panel.isKeyWindow } || (browserInFront && windows.contains { $0.state.ourWindowFocused }))
    let mode = ours ? 1 : 0
    keysWanted = mode
    // The shortcuts act on the sidebar window the keyboard is in (its page or its sidebar), never another screen's.
    let target = keyboardWindow ?? active
    if mode != hotKeyMode || hotKeyState !== target.state {
      hotKeyMode = mode; hotKeyState = target.state
      if !Self.headless { // headless tests: tracked (the dump's keysFor), never registered
        switch mode {
        case 1: hotKeys.enable(shortcuts(target.state))
        default: hotKeys.disable()
        }
      }
    }
  }
  private weak var hotKeyState: SidebarState?
  /// What the shortcuts should be (as hotKeyMode), also in headless test runs, where none are registered.
  private var keysWanted = 0
  private var recorded: [Int: String] = [:]
  private func recordScreens() {
    TestRecorder.log("screens", ["list": Display.all.map { "\($0.id)@\(TestRecorder.rect($0.frame))" }.joined(separator: ";")])
  }

  /// Stacking: a sidebar sits directly above its front page window (normal level), so other windows cover both
  /// alike. The page's window is the frontmost browser window inside its page area (a split shows a slice of it);
  /// frames and owners only, nothing else is read. Tests look only at the test browser's (headless: none).
  /// `onlyIfCovered` (the browser coming forward): only a panel whose page is now in front of it moves; a sidebar
  /// whose page didn't come forward is never raised. Returns how many panels were ordered.
  @discardableResult private func orderAbovePage(_ ws: [SidebarWindow], onlyIfCovered: Bool = false) -> Int {
    let wanted = ws.compactMap { w in w.panel.isVisible ? browserFrame(w).map { (w, $0.insetBy(dx: -4, dy: -4)) } : nil }
    guard !wanted.isEmpty else { return 0 }
    let ids = Self.testing ? ["com.google.chrome.for.testing"] : Self.browsers
    let pids = Set(NSWorkspace.shared.runningApplications.filter { ids.contains($0.bundleIdentifier ?? "") }.map(\.processIdentifier))
    // One window list for all panels (front to back): each goes above the frontmost browser window in its page area.
    guard !pids.isEmpty, let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return 0 }
    var z: [Int: Int] = [:] // window number → place in the list (0 = front), our panels included
    for (i, info) in list.enumerated() { if let n = info[kCGWindowNumber as String] as? Int, z[n] == nil { z[n] = i } }
    var left = wanted, ordered = 0
    for (i, info) in list.enumerated() where pids.contains(info[kCGWindowOwnerPID as String] as? pid_t ?? 0) && (info[kCGWindowLayer as String] as? Int) == 0 {
      guard let b = info[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
            let n = info[kCGWindowNumber as String] as? Int, let j = left.firstIndex(where: { $0.1.contains(r) }) else { continue }
      let w = left.remove(at: j).0
      if !onlyIfCovered || (z[w.panel.windowNumber] ?? .max) > i { w.panel.order(.above, relativeTo: n); ordered += 1 }
      if left.isEmpty { break }
    }
    return ordered
  }

  private func shortcuts(_ s: SidebarState) -> [HotKeys.Key] {
    let cmd = cmdKey, ctrl = controlKey, shift = shiftKey, opt = optionKey
    var keys: [HotKeys.Key] = [
      .init(code: kVK_ANSI_S, modifiers: cmd) { [weak self] in self?.toggleSidebar(self?.keyboardWindow, source: "key") },
      .init(code: kVK_ANSI_D, modifiers: cmd) { if let id = s.selectedTab { s.togglePin(id) } },
      .init(code: kVK_ANSI_T, modifiers: cmd) { [weak self] in self?.commandBar?.show(inCurrentTab: false) },
      .init(code: kVK_ANSI_N, modifiers: cmd) { [weak self] in self?.newSidebarWindow() }, // like Arc's new window
      .init(code: kVK_ANSI_L, modifiers: cmd) { [weak self] in self?.commandBar?.show(inCurrentTab: true) },
      .init(code: kVK_ANSI_T, modifiers: cmd | shift) { s.undoClose() },
      // Ctrl+Z from a sidebar tab's window: undo the last move or merge (pages keep Cmd+Z for their own undo).
      .init(code: kVK_ANSI_Z, modifiers: ctrl) { s.undo() },
      .init(code: kVK_ANSI_L, modifiers: cmd | shift) { s.libraryOpen.toggle() }, // Arc's Library
      // Cmd+W closes the current tab (like Arc), never the sidebar or the app.
      .init(code: kVK_ANSI_W, modifiers: cmd) { if let id = s.selectedTab { s.close(id) } },
      // Arc's split shortcuts: ⌃⇧= New Split, ⌃⇧- Close this Split Pane (separates it; nothing is closed).
      .init(code: kVK_ANSI_Equal, modifiers: ctrl | shift) { s.onNewSplit?() },
      .init(code: kVK_ANSI_Minus, modifiers: ctrl | shift) { if let id = s.selectedTab { s.separate(id) } },
      // Arc: next / previous Space and tab, Clear Today, Copy URL, Downloads.
      .init(code: kVK_RightArrow, modifiers: cmd | opt) { s.switchSpace(by: 1) },
      .init(code: kVK_LeftArrow, modifiers: cmd | opt) { s.switchSpace(by: -1) },
      .init(code: kVK_DownArrow, modifiers: cmd | opt) { s.selectTab(by: 1) },
      .init(code: kVK_UpArrow, modifiers: cmd | opt) { s.selectTab(by: -1) },
      .init(code: kVK_ANSI_K, modifiers: cmd | shift) { s.clearToday() },
      .init(code: kVK_ANSI_C, modifiers: cmd | shift) { Self.copyURL(s, markdown: false) },
      .init(code: kVK_ANSI_C, modifiers: cmd | shift | opt) { Self.copyURL(s, markdown: true) },
      .init(code: kVK_ANSI_J, modifiers: cmd | shift) { Self.openLibrary(s, "Downloads") },
    ]
    for (i, code) in HotKeys.digits.enumerated() {
      keys.append(.init(code: code, modifiers: cmd) { s.selectFavorite(number: i + 1) })
      keys.append(.init(code: code, modifiers: ctrl) { s.switchTo(number: i + 1) })
    }
    return keys
  }

  /// Edit › Copy URL (⇧⌘C) and Copy URL as Markdown (⌥⇧⌘C), like Arc.
  static func copyURL(_ s: SidebarState, markdown: Bool) {
    guard let url = s.selectedURL else { return }
    let title = s.selectedTab.flatMap { id in s.find(id).map(s.title(of:)) } ?? url
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(markdown ? "[\(title)](\(url))" : url, forType: .string)
  }

  /// Opens the Library on one of its sections ("Spaces", "Downloads", "Media", "Archived Tabs").
  static func openLibrary(_ s: SidebarState, _ section: String) {
    UserDefaults.standard.set(section, forKey: "librarySection")
    s.libraryOpen = true
  }

  private var lastScan = Date.distantPast
  private func rescanFolders(_ state: SidebarState) {
    lastScan = .now
    profileFolders.merge(ChromeProfiles.folders()) { _, new in new }
    state.recordChromeFolders(profileFolders)
  }

  // MARK: Welcome

  /// Extension profile id → Chrome profile folder, learned when each profile says hello.
  private var profileFolders: [String: String] = [:]
  private let welcome = OnboardingWindow()
  private var welcomeTimer: Timer?

  private func showWelcomeIfNeeded(_ state: SidebarState) {
    // Over the active sidebar window's screen.
    welcome.screen = { [weak self] in
      guard let page = self?.activeWindow.flatMap({ self?.pageRect($0) }) else { return nil }
      return Display.all.max { $0.frame.intersection(page).width < $1.frame.intersection(page).width }?.visibleFrame
    }
    state.onWelcome = { [weak self] in self?.openWelcome(at: .welcome) }
    let d = UserDefaults.standard
    let remind = ChromeHelper.storeLive && d.bool(forKey: "onboarding.remindExtension")
    switch FirstRun.decide(hasSavedState: !firstRun, finished: d.bool(forKey: "onboarding.done"),
                           savedPage: (d.object(forKey: "onboarding.page") as? Int).flatMap { OnboardingPage(rawValue: $0 == 4 ? 5 : $0) },
                           whatsNewSeen: d.bool(forKey: "whatsNew.seen"), remindExtension: remind) {
    case let .onboarding(page):
      if remind { d.set(false, forKey: "onboarding.remindExtension") }
      openWelcome(at: page)
    case .whatsNew:
      welcome.showWhatsNew(tour: { [weak self] in d.set(true, forKey: "whatsNew.seen"); self?.openWelcome(at: .tourSidebar) },
                           done: { d.set(true, forKey: "whatsNew.seen") })
    case .nothing: break
    }
  }

  /// The welcome, filled from this Mac: its Chrome profiles and Arc's Spaces.
  func openWelcome(at page: OnboardingPage) {
    guard let state else { return }
    let installed = ChromeProfiles.installed
    var chrome = installed ? ChromeProfiles.profiles() : []
    if installed, chrome.isEmpty { chrome = [ChromeProfiles.Info(folder: "Default", name: "Chrome", color: nil)] } // never opened yet
    let arc = (try? ArcImport.load(from: Self.arcFolder)).flatMap { $0.spaces.isEmpty ? nil : $0 }
    let model = OnboardingModel(flow: Onboarding(mac: .init(hasChrome: installed, hasArc: arc != nil), page: page),
                                hasChrome: installed, chromeProfiles: chrome, plan: nil)
    // Profiles already in the sidebar stay ticked; on a first run every Chrome profile starts ticked.
    let known = Set(state.profiles.compactMap(\.chromeFolder))
    if !known.isEmpty { model.picked = known.intersection(chrome.map(\.folder)) }
    let d = UserDefaults.standard
    model.keyForFolder = { state.profileKey(forChromeFolder: $0) }
    func targets() -> [String] { model.pickedProfiles.isEmpty ? [state.currentProfile] : model.pickedProfiles.map { state.profileKey(forChromeFolder: $0.folder) } }
    func refreshPlan() { if let arc, model.imported == nil { model.plan = ArcImportPlan(arc: arc, existing: state.layout, targets: targets()) } }
    refreshPlan()
    model.pageChanged = { [weak model] p in
      d.set(p.rawValue, forKey: "onboarding.page")
      if p == .arc { refreshPlan() }
      if p == .preferences { model?.sawPreferences = true }
    }
    model.addExtension = { folder in ChromeProfiles.open(ChromeHelper.storeURL, in: folder) }
    model.applyChrome = { [weak self] picked in
      state.setUpChromeProfiles(picked.map { ($0.folder, $0.name) })
      for (id, folder) in self?.profileFolders ?? [:] where picked.contains(where: { $0.folder == folder }) {
        state.chromeConnected(id, folder: folder)
      }
    }
    model.importArc = { [weak self] plan in
      state.setUpChromeProfiles(model.pickedProfiles.filter { f in plan.selected.contains { $0.target == state.profileKey(forChromeFolder: f.folder) } }.map { ($0.folder, $0.name) })
      guard let self else { return 0 }
      // Other sidebar windows stay on their Space (Spaces may shift: an untouched starter Home goes).
      var n = 0
      keepingSpaces(except: state) { n = state.importArc(plan) }
      trace("welcome: imported \(n) Space(s) from Arc")
      return n
    }
    model.finish = { [weak self, weak model] openSettings in
      guard let self, let model else { return }
      self.finishWelcome(model)
      if openSettings { SettingsWindow.show(state) }
    }
    welcome.onClose = { [weak self, weak model] in if let model { self?.finishWelcome(model, closing: true) } }
    model.installed = Set(profileFolders.values)
    welcome.show(model)
    d.set(model.page.rawValue, forKey: "onboarding.page")
    // Live "Connected" status: which profiles' extensions are connected right now.
    welcomeTimer?.invalidate()
    welcomeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak model] _ in
      MainActor.assumeIsolated {
        guard let self, let model, let bridge = self.bridge else { return }
        let ids = bridge.connectedProfiles
        let found = ChromeProfiles.folders() // which profiles have the extension at all (connected or not)
        self.profileFolders.merge(found) { _, new in new }
        model.installed = Set(found.values)
        model.chromeRunning = ChromeProfiles.running
        model.connected = Set(ids.compactMap { self.profileFolders[$0] })
        // Chrome profiles made (or first written to Chrome's list) while the welcome is open show up too.
        guard installed else { return }
        var now = ChromeProfiles.profiles()
        for f in model.connected where !now.contains(where: { $0.folder == f }) { now.append(.init(folder: f, name: f, color: nil)) }
        if now.isEmpty { return }
        let added = Set(now.map(\.folder)).subtracting(model.chromeProfiles.map(\.folder))
        if now != model.chromeProfiles { model.chromeProfiles = now }
        if known.isEmpty { model.picked.formUnion(added) }
      }
    }
  }

  /// Done, skipped or closed: the choices made so far apply, and the welcome doesn't come back by itself.
  private func finishWelcome(_ model: OnboardingModel, closing: Bool = false) {
    welcomeTimer?.invalidate(); welcomeTimer = nil
    let d = UserDefaults.standard
    d.set(true, forKey: "onboarding.done"); d.set(true, forKey: "whatsNew.seen"); d.removeObject(forKey: "onboarding.page")
    if model.sawPreferences {
      d.set(model.engine, forKey: "searchEngine"); d.set(model.archiveAfter, forKey: "archiveAfterHours")
      Self.updater?.updater.automaticallyChecksForUpdates = model.autoUpdate
      if !Self.testing { _ = try? model.openAtLogin ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() }
    }
    // The extension wasn't out yet: remind them once it is (a later version flips ChromeHelper.storeLive).
    if !model.storeLive, !model.pickedProfiles.isEmpty, model.connected.isEmpty, model.installed.isEmpty { d.set(true, forKey: "onboarding.remindExtension") }
    trace("welcome finished on \(model.page)")
    if !closing { welcome.close() }
  }

  /// A change that adds or removes Spaces through one sidebar: every other sidebar window stays on its Space (Spaces
  /// are counted by position, so they may shift), or goes to its profile's first one if its Space went.
  func keepingSpaces(except state: SidebarState, _ change: () -> Void) {
    let others = windows.filter { $0.state !== state }.map { ($0.state, $0.state.space?.id, $0.profile) }
    change()
    for (s, id, profile) in others {
      if let i = s.layout.spaces.firstIndex(where: { $0.id == id }) ?? s.layout.spaces.firstIndex(where: { $0.profile == profile }) { s.select(spaceAt: i) }
    }
  }

  // MARK: Reset Everything

  /// Settings › Advanced › Reset Everything: Chrome gets its open sidebar pages back in a normal window (like Pause,
  /// so no page is lost), the saved Spaces and backups go to the Trash, every setting is cleared, and the app starts
  /// again into Getting Started. Nothing is saved on the way out (the app saves on quit, and an old save or backup
  /// would bring everything back).
  private var resetting = false
  func resetEverything() {
    guard !resetting else { return }
    resetting = true
    pendingSave?.cancel()
    trace("reset everything")
    if let state, !state.live.isEmpty { bridge?.broadcast(.pause(keys: state.liveInOrder)) }
    do { try store.trashSaved() } catch { NSLog("%@", "Sidebar: reset couldn't move the saved Spaces to the Trash: \(error)") }
    DefaultsMigration.reset(.standard, domain: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName)
    // A new copy once this one has quit: an .app through Launch Services, a development build by its path.
    let app = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.bundleURL.path : nil
    let relaunch = Process()
    relaunch.executableURL = URL(filePath: "/bin/sh")
    relaunch.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; " +
                          (app == nil ? "\"$0\" &" : "/usr/bin/open -n \"$0\""), app ?? Bundle.main.executablePath ?? ""]
    try? relaunch.run()
    // Give the pause message a moment to reach Chrome before the connection closes.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
  }

  // MARK: Pause Sidekick Sidebar

  /// Pause gives Chrome its normal windows back (our tabs, alive, in one normal window per profile) and stops taking
  /// over new tabs; the sidebar stays hidden. Resume undoes it. Remembered across restarts.
  func setPaused(_ on: Bool) {
    guard let state, paused != on else { return }
    trace(on ? "paused: tabs back to normal Chrome windows" : "resumed")
    ConnectionLog.add(on ? "pause" : "resume", profile: nil, folder: nil)
    paused = on
    UserDefaults.standard.set(on, forKey: "paused")
    for w in windows { w.visibility.paused = on; w.edge.reset(); if on { w.state.libraryOpen = false; w.commandBar?.close() } }
    bridge?.broadcast(pauseCommand(state))
    refresh()
  }

  #if DEBUG
  /// Tests only (SIDEBAR_DATA_DIR set): end-to-end tests drive the app without synthetic input, through the
  /// distributed notification "dev.sidebarapp.test" whose object is "open <url>", "pause" or "resume".
  private func listenForTestCommands() {
    guard Self.testing else { return }
    DistributedNotificationCenter.default().addObserver(forName: .init("dev.sidebarapp.test"), object: nil, queue: .main) { [weak self] n in
      let cmd = n.object as? String ?? ""
      MainActor.assumeIsolated {
        guard let self, let state = self.state else { return }
        self.trace("test command: \(cmd)")
        if cmd.hasPrefix("open ") { state.newTab(url: String(cmd.dropFirst(5))) }
        else if cmd == "dock" { _ = self.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true) } // a Dock click
        else if cmd.hasPrefix("make-key "), let w = self.window(Int(cmd.dropFirst(9))) { w.panel.makeKey() } // AppKit's own key moves
        else if cmd.hasPrefix("open-in "), case let bits = cmd.split(separator: " ", maxSplits: 2), bits.count == 3,
                let w = self.window(Int(bits[1])) { self.use(w); w.state.newTab(url: String(bits[2])) } // in that sidebar window
        else if cmd == "pause" { self.setPaused(true) } else if cmd == "resume" { self.setPaused(false) }
        else if cmd == "welcome" { self.openWelcome(at: .welcome) }
        else if cmd == "welcome-primary" { self.welcome.model?.primary() }
        else if cmd.hasPrefix("welcome-go "), let p = OnboardingPage.allCases.first(where: { "\($0)" == cmd.dropFirst(11) }) {
          self.welcome.model?.move { self.welcome.model?.flow.go(to: p) }
        } else if cmd == "dump" { self.dumpForTests(state) }
        else if cmd == "new-window" { self.newSidebarWindow() }
        else if cmd == "displays-changed" { self.screensChangedAt = .now; self.displaysChanged() }
        else if cmd == "close-window" { self.closeSidebarWindow() }
        else if cmd.hasPrefix("close-window ") { self.closeSidebarWindow(self.window(Int(cmd.dropFirst(13)))) }
        // "other-app x,y,w,h" (AppKit) / "other-app": another app's window in front there / the browser back.
        // "app-activated <bundle id>": what the app does when another app comes to the front.
        else if cmd.hasPrefix("app-activated ") { self.appActivated(String(cmd.dropFirst(14)), at: .now) }
        // "row-click <id>": a click on sidebar window <id>'s selected tab (else its first open page).
        else if cmd.hasPrefix("row-click "), let w = self.window(Int(cmd.dropFirst(10))),
                let t = w.state.selectedTab ?? self.model.pages(of: w.id).first(where: w.state.live.contains) { w.state.activate(t) }
        // ⌘S as the shortcut ("key-s") or the menu ("menu-s"); "mouse x,y" (AppKit): where the mouse is.
        // "event <extension profile id> <json>": as if that Chrome profile's extension said it (focus reports' timing).
        else if cmd.hasPrefix("event "), case let bits = cmd.split(separator: " ", maxSplits: 2), bits.count == 3,
                let json = (try? JSONSerialization.jsonObject(with: Data(bits[2].utf8))) as? [String: Any], let e = BridgeEvent(json: json) {
          self.receive(e, from: "Chrome", profile: String(bits[1]))
        }
        else if cmd == "key-s" { self.toggleSidebar(self.keyboardWindow, source: "key") }
        else if cmd == "menu-s" { self.toggleSidebar(source: "menu") }
        else if cmd == "key-w", let s = self.keyboardWindow?.state, let id = s.selectedTab { s.close(id) } // ⌘W
        else if cmd.hasPrefix("mouse ") {
          let n = cmd.dropFirst(6).split(separator: ",").compactMap { Double($0) }
          self.testMouse = n.count == 2 ? CGPoint(x: n[0], y: n[1]) : nil
        }
      }
    }
  }
  #endif

  #if DEBUG
  /// Tests only: what the app knows, as JSON in the test data folder (made-up data only).
  private func dumpForTests(_ state: SidebarState) {
    let m = welcome.model
    let json: [String: Any] = [
      "profiles": state.profiles.map { ["key": $0.key, "name": $0.name, "folder": $0.chromeFolder ?? "", "extension": $0.extensionID ?? ""] },
      "spaces": state.layout.spaces.map { ["title": $0.title, "profile": $0.profile] },
      "profileFolders": profileFolders,
      "current": state.profiles.first { $0.key == state.currentProfile }?.chromeFolder ?? state.currentProfile,
      "connected": Array(bridge?.connectedProfiles ?? []).sorted(),
      "windows": windows.map { w in ["id": w.id, "space": w.state.space?.title ?? "", "selected": w.state.selectedTab ?? "",
                                     "profile": w.state.profiles.first { $0.key == w.profile }?.chromeFolder ?? w.profile,
                                     "pages": model.pages(of: w.id).filter { w.state.live.contains($0) }, "visible": w.panel.isVisible,
                                     "titles": model.pages(of: w.id).filter { w.state.live.contains($0) }.map { w.state.find($0)?.title ?? "" },
                                     "shown": w.visibility.shown, "minimized": w.visibility.pageMinimized,
                                     "hidden": w.visibility.manuallyHidden, "edge": w.visibility.edgeReveal, "key": w.panel.isKeyWindow,
                                     "sidebar": NSStringFromRect(w.panel.frame), "page": NSStringFromRect(pageRect(w) ?? .zero)] as [String: Any] },
      "favorites": state.layout.favoritesByProfile.mapValues(\.count),
      "active": model.active ?? 0, "keys": keysWanted, "keyboard": keyboardWindow?.id ?? 0,
      "keysFor": windows.first { $0.state === hotKeyState }?.id ?? 0, "focusedPage": focusedPage ?? "",
      "screens": Display.all.map { NSStringFromRect($0.frame) },
      "mouse": NSStringFromPoint(testMouse ?? NSEvent.mouseLocation), // where the edge check sees the mouse (AppKit)
      "welcome": m.map { ["page": "\($0.page)", "connected": Array($0.connected).sorted(), "picked": Array($0.picked).sorted(),
                          "chrome": $0.chromeProfiles.map(\.folder), "imported": $0.imported ?? -1] } ?? [:],
    ]
    try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: Self.folder.appending(path: "dump.json"))
  }
  #endif

  /// What every Chrome profile is told: Pause with the sidebar's order, or Resume with each tab's place.
  private func pauseCommand(_ state: SidebarState) -> BridgeCommand {
    if paused { return .pause(keys: state.liveInOrder) }
    var bounds: [String: CGRect] = [:]
    for key in state.live { bounds[key] = frame(for: key) }
    return .resume(bounds: bounds, focus: state.selectedTab.flatMap { state.live.contains($0) ? $0 : nil })
  }

  /// ⌃⌥⌘S, the menus and Settings. A key press that also reaches the menu counts once.
  private var lastPauseToggle = Date.distantPast
  func togglePause() {
    guard Date.now.timeIntervalSince(lastPauseToggle) > 0.4 else { return }
    lastPauseToggle = .now
    setPaused(!paused)
  }

  func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    let item = NSMenuItem(title: paused ? "Resume Sidekick Sidebar" : "Pause Sidekick Sidebar",
                          action: #selector(dockTogglePause), keyEquivalent: "")
    item.target = self
    menu.addItem(item)
    return menu
  }
  @objc private func dockTogglePause() { togglePause() }

  /// ⌘S / the sidebar button / the menu: ONE sidebar window's sidebar shows or hides in place (the one the keyboard is
  /// in, or whose button was clicked), never the others. One key press that reaches both the shortcut and the menu
  /// counts once; two presses count twice.
  private var lastToggle: (source: String, at: Date)?
  func toggleSidebar(_ target: SidebarWindow? = nil, source: String = "menu") {
    guard let w = target ?? keyboardWindow else { return }
    if let l = lastToggle, l.source != source, Date.now.timeIntervalSince(l.at) < 0.3 { return }
    lastToggle = (source, .now)
    use(w)
    TestRecorder.log("toggle", ["window": w.id, "source": source])
    w.visibility.toggle()
    w.edge.reset()
    refresh()
    placeBrowserWindows(w)
    refocusCurrentTab(w)
  }

  /// Give keyboard focus back to that window's current tab (hiding the sidebar can leave nothing focused,
  /// which would switch our shortcuts off and send the next Cmd+S to Chrome instead).
  private func refocusCurrentTab(_ w: SidebarWindow) {
    let state = w.state
    guard let id = state.selectedTab, state.live.contains(id), model.owner[id] == w.id, let node = state.find(id), let url = node.url else { return }
    send(.open(key: id, url: url, bounds: frame(for: id)))
  }

  /// Hover reveal (after ⌘S hid it): the left edge of the sidebar window's page area, for that window only.
  private func checkEdge(_ w: SidebarWindow) {
    guard let page = pageRect(w) else { return }
    let mouse = testMouse ?? NSEvent.mouseLocation
    // Only on the page's own display: a mouse at a shared edge, or anywhere on the other display, never reveals it.
    let screens = Display.all.map(\.frame), edgeX = page.minX - Self.width - 4
    let screen = SidebarWindows.screen(of: page, in: screens).map { screens[$0] }
    let revealed = w.edge.update(mouseX: EdgeTrigger.mouseX(mouse, edgeX: edgeX, page: page, screen: screen), edgeX: edgeX, now: .now)
    if revealed != w.visibility.edgeReveal {
      trace(revealed ? "edge reveal: sidebar \(w.id) slid in over the page" : "edge reveal ended")
      w.visibility.edgeReveal = revealed
      if w.visibility.shown != w.panel.isVisible { w.visibility.shown ? slideIn(w) : slideOut(w) }
    }
  }

  /// Tests only ("mouse x,y"): where the mouse is, instead of the real one.
  private var testMouse: CGPoint?

  /// Puts a page in its sidebar window's page area (or its slice of a split), remembering the frame so the browser's
  /// report of our own move isn't taken for the user's.
  private func place(_ key: String) {
    guard let f = frame(for: key) else { return }
    model.placed(key, at: Self.appKitRect(f))
    send(.place(key: key, bounds: f))
  }

  /// Moves every open page window into its sidebar window's page area (or the full width while its sidebar is
  /// hidden), without stealing focus.
  private func placeBrowserWindows(_ only: SidebarWindow? = nil) {
    guard let state else { return }
    for key in state.live where only == nil || model.owner[key] == only?.id { place(key) }
  }

  /// Drags end when a page's frame stops changing (SidebarWindows.settle): then it fits, or joins another window.
  private var settleTimer: Timer?
  private func scheduleSettle() {
    settleTimer?.invalidate()
    settleTimer = Timer.scheduledTimer(withTimeInterval: SidebarWindows.settle + 0.05, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        // macOS moved the pages because a display changed (not the user's drag): they only take their sidebars along;
        // displaysChanged fits them to the new screens. Splitting or joining here would churn sidebar windows.
        if Date.now.timeIntervalSince(self.screensChangedAt) < 5 { self.model.dropMoves() }
        else { self.apply(self.model.settle(now: .now, screens: Self.screenFrames, live: self.state?.live), page: nil) }
        // Grabbing a page to drag it raises it above its panel: the panel goes back on top when the drag ends.
        self.restack(self.windows, onlyIfCovered: true)
      }
    }
  }

  private func slideIn(_ w: SidebarWindow) {
    guard let to = dockFrame(w) else { return }
    let panel = w.panel
    panel.setFrame(to, display: false)
    panel.alphaValue = Self.headless ? 0 : 0
    panel.orderFront(nil)
    restack([w])
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.15
      panel.animator().alphaValue = Self.headless ? 0 : 1
    }
  }

  private func slideOut(_ w: SidebarWindow) {
    let panel = w.panel
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = 0.12
      panel.animator().alphaValue = 0
    }, completionHandler: { MainActor.assumeIsolated { if !w.visibility.shown { panel.orderOut(nil) } } })
  }

  /// Things that change what's in front: app switches, our tab windows gaining/losing focus, a sidebar
  /// taking/losing keyboard focus, screens being added or rearranged. App-wide; each sidebar is wired in `wire`.
  private func observeFront() {
    let ws = NSWorkspace.shared.notificationCenter, nc = NotificationCenter.default
    ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
    nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.screensChangedAt = .now; self?.displaysChanged() }
    }
    watchSwipes()
    SettingsWindow.connected = { [weak self] in self?.bridge?.connectedProfiles ?? [] }
    SettingsWindow.linkChromeFolder = { [weak self] key, folder in self?.linkChrome(key, folder: folder) }
    SettingsWindow.deleteProfileSpaces = { [weak self] state, key in
      self?.trace("deleted every Space of a profile")
      self?.keepingSpaces(except: state) { state.deleteAllSpaces(ofProfile: key) }
    }
    SettingsWindow.resetEverything = { [weak self] in self?.resetEverything() }
    // Arc's "Archive tabs after" (Settings › Profiles): checked every few minutes; off by default.
    Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        let hours = UserDefaults.standard.integer(forKey: "archiveAfterHours")
        if hours > 0 { self?.state?.archiveStale(olderThan: TimeInterval(hours) * 3600) }
      }
    }
    hotKeys.onPress = { [weak self] name in self?.trace("shortcut \(name)") }
  }

  /// Everything one sidebar needs: its panel's buttons and keys, its state's requests to the browser.
  private func wire(_ w: SidebarWindow) {
    let state = w.state, panel = w.panel
    state.onChange = { [weak self] in self?.scheduleSave(); self?.saveLayout() }
    state.onActivate = { [weak self, weak w] node in
      guard let self, let w, let url = node.url else { return }
      TestRecorder.log("row-click", ["sidebar": w.id, "kind": node.kind.rawValue])
      // A tab is shown in one place at a time: if another sidebar shows it, the page comes here.
      if let before = model.show(node.id, in: w.id), let other = window(before) {
        other.state.fallBack(from: node.id) { [weak self] in self?.model.owner[$0] == before }
      }
      use(w)
      let bounds = frame(for: node.id)
      if let bounds { model.placed(node.id, at: Self.appKitRect(bounds)) }
      let command = BridgeCommand.open(key: node.id, url: url, bounds: bounds)
      if !send(command) {
        let ext = state.extensionID(of: node.id)
        trace("Chrome profile not connected: starting it")
        launchBrowser(then: command, profile: ext, folder: state.profiles.first { $0.extensionID == ext && ext != nil }?.chromeFolder)
      }
    }
    state.onCloseLive = { [weak self] key in
      guard let self else { return }
      self.send(.close(key: key))
      // Closed from the sidebar (its ×, ⌘W): the browser won't report it, so its window's last page goes here.
      if let c = self.model.closed(key, live: state.live) { self.apply([c], page: nil) }
    }
    state.onGo = { [weak self] key, url in self?.send(.go(key: key, url: url)) }
    state.onNavigate = { [weak self] key, action in self?.send(.navigate(key: key, action: action)) }
    state.onToggleSidebar = { [weak self, weak w] in self?.toggleSidebar(w, source: "button") }
    state.onDragStart = { [weak self, weak w] id in self?.use(w); self?.startSplitDrag(id) }
    state.onRetile = { [weak self, weak w] in self?.placeBrowserWindows(w) } // undo took a split apart
    state.onLibrary = { [weak self, weak w] open in
      guard let self, let w else { return }
      self.trace(open ? "Library opened" : "Library closed")
      // One Library at a time: another sidebar window's closes first (its panel is reused for this one).
      if open { for v in self.windows where v !== w && v.state.libraryOpen { v.state.libraryOpen = false } }
      // Over its sidebar window: the sidebar's place and its page area.
      if open, let page = self.pageRect(w) { self.use(w); self.library.show(state: w.state, frame: page.union(SidebarWindows.sidebarFrame(for: page))) { w.state.libraryOpen = false } }
      else if open { w.state.libraryOpen = false } // no page area to cover: nothing opened, so nothing to close later
      else { self.library.hide(w.state) }
    }
    state.onNewSplit = { [weak w] in
      guard let w, let cur = w.state.selectedTab, w.state.find(cur)?.kind == .tab else { return }
      w.state.splitAnchor = cur
      w.commandBar?.show(inCurrentTab: false)
    }
    state.onCommandBar = { [weak self, weak w] current in
      self?.trace("command bar opened from the sidebar (\(current ? "current tab" : "new tab"))")
      self?.use(w)
      w?.commandBar?.show(inCurrentTab: current)
    }
    state.onPause = { [weak self] on in if self?.paused != on { self?.togglePause() } }
    state.onWelcome = { [weak self] in self?.openWelcome(at: .welcome) }
    w.commandBar = CommandBar(state: state) { [weak self, weak w] in w.flatMap { self?.pageRect($0) } }
    panel.onUndo = { state.undo() }
    panel.onSettings = { SettingsWindow.show(state) }
    panel.onMinimize = { [weak self, weak w] in self?.toggleSidebar(w, source: "button") }
    let nc = NotificationCenter.default
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      let becameKey = name == NSWindow.didBecomeKeyNotification
      nc.addObserver(forName: name, object: panel, queue: .main) { [weak self, weak w] _ in
        MainActor.assumeIsolated {
          // The sidebar clicked last is active, the keyboard in it. Only a click: when another sidebar hides (⌘S),
          // AppKit hands key to this one by itself, and that isn't the user using it.
          if becameKey, let e = NSApp.currentEvent, [.leftMouseDown, .rightMouseDown].contains(e.type), e.window === panel {
            self?.focusedPage = nil; self?.use(w)
          }
          self?.refresh()
        }
      }
    }
    // Red ×: Close Window (its pages go to the profile's other window, else they close; nothing is archived). The
    // last one only hides until the Dock icon or ⌘S.
    nc.addObserver(forName: NSWindow.willCloseNotification, object: panel, queue: .main) { [weak self, weak w] _ in
      MainActor.assumeIsolated {
        guard let self, let w, !self.quitting, !self.removing.contains(w.id) else { return }
        self.closeSidebarWindow(w)
      }
    }
    watchFocus(state)
  }

  /// Arc's two-finger swipe between Spaces: the list follows the fingers sideways, and letting go past a
  /// third of the way (or with a quick flick) moves to the next / previous Space of this profile.
  private var swipe: (x: CGFloat, y: CGFloat, horizontal: Bool?) = (0, 0, nil)
  /// A swipe's page is still sliding into place: new swipes wait for it.
  private var swiping = false
  private func watchSwipes() {
    NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      let consumed = MainActor.assumeIsolated { () -> Bool in
        guard let self else { return false }
        // The Library: swiping back (fingers to the left) returns to the Spaces, like its back button.
        if let s = self.library.state, self.library.owns(event.window) { return self.handleLibrarySwipe(event, s) }
        // Each sidebar swipes its own Spaces.
        guard let w = self.windows.first(where: { $0.panel === event.window }) else { return false }
        return self.handleSwipe(event, w)
      }
      return consumed ? nil : event
    }
  }

  /// true = the event was a sideways swipe we handled (so the list doesn't also scroll).
  private func handleSwipe(_ event: NSEvent, _ w: SidebarWindow) -> Bool {
    let state = w.state, panel = w.panel
    guard event.window === panel, event.hasPreciseScrollingDeltas, !state.drafting, !state.libraryOpen else { return false }
    // Momentum after a swipe we handled: swallow it; otherwise leave scrolling alone.
    if event.phase.isEmpty { return !event.momentumPhase.isEmpty && swipe.horizontal == true }
    if swiping { return swipe.horizontal == true } // let the slide finish
    if event.phase == .began || event.phase == .mayBegin {
      // The crowded Space strip at the bottom scrolls sideways on its own.
      swipe = (0, 0, event.locationInWindow.y < 50 ? false : nil)
    }
    swipe.x += event.scrollingDeltaX; swipe.y += event.scrollingDeltaY
    if swipe.horizontal == nil, max(abs(swipe.x), abs(swipe.y)) > 6 {
      swipe.horizontal = abs(swipe.x) > abs(swipe.y) * 1.5
    }
    guard swipe.horizontal == true else { return false }
    let next = swipe.x < 0 ? 1 : -1 // fingers to the left: the next Space, like Arc
    // Like Arc, past the last Space waits a "New Space" page and before the first one the Library (swipeLanded).
    let hasPage = !state.visibleSpaces.isEmpty
    if event.phase == .ended || event.phase == .cancelled {
      // Like Arc (measured from a screen recording at 40 fps): past a third of the width, or a quick flick,
      // the old Space fades out in a few frames while the new one settles into place in ~0.2 s. Otherwise
      // everything springs back.
      let commit = event.phase == .ended && hasPage && (abs(swipe.x) > Self.width / 3 || abs(event.scrollingDeltaX) > 6)
      swiping = true
      if commit {
        trace("swiped to the \(next > 0 ? "next" : "previous") Space")
        withAnimation(.linear(duration: 0.07)) { state.swipeLeaving = true }
        withAnimation(.easeOut(duration: 0.2)) { state.swipeOffset = CGFloat(-next) * Self.width } completion: { [weak self] in
          var t = Transaction(); t.disablesAnimations = true
          withTransaction(t) {
            state.swipeLanded(next)
            state.swipeOffset = 0; state.swipeLeaving = false
          }
          self?.swiping = false
        }
      } else {
        withAnimation(.spring(duration: 0.25)) { state.swipeOffset = 0 } completion: { [weak self] in self?.swiping = false }
      }
      swipe.y = 0; swipe.x = 0 // keep `horizontal` so the momentum that follows is swallowed too
    } else {
      // Follows the fingers 1:1 (only stretches a little if the profile has no Spaces at all).
      state.swipeOffset = hasPage ? max(-Self.width, min(Self.width, swipe.x)) : swipe.x * 0.15
      // Draw this frame now. Trackpad events arrive every ~8 ms, so the run loop never goes idle mid-swipe and
      // SwiftUI would otherwise only redraw when the fingers stop: that was the lag.
      if let v = panel.contentView { v.needsLayout = true; v.layoutSubtreeIfNeeded(); v.displayIfNeeded() }
      CATransaction.flush()
    }
    return true
  }

  /// A sideways swipe in the Library: fingers to the left past a third of the sidebar's width (or a flick) closes it.
  /// Only where nothing there scrolls sideways itself (LibraryWindow.takesSwipe); momentum is left alone.
  private func handleLibrarySwipe(_ event: NSEvent, _ state: SidebarState) -> Bool {
    guard event.hasPreciseScrollingDeltas, !event.phase.isEmpty else { return false }
    if event.phase == .began || event.phase == .mayBegin { swipe = (0, 0, library.takesSwipe(at: event.locationInWindow) ? nil : false) }
    swipe.x += event.scrollingDeltaX; swipe.y += event.scrollingDeltaY
    if swipe.horizontal == nil, max(abs(swipe.x), abs(swipe.y)) > 6 { swipe.horizontal = abs(swipe.x) > abs(swipe.y) * 1.5 }
    guard swipe.horizontal == true else { return false }
    if event.phase == .ended, swipe.x < -Self.width / 3 || event.scrollingDeltaX < -6 {
      trace("swiped back from the Library")
      state.swipeLanded(1)
    }
    if event.phase == .ended || event.phase == .cancelled { swipe.x = 0; swipe.y = 0 }
    return true
  }

  /// Re-checks shortcuts/visibility whenever focus moves between our tab windows and other windows.
  private func watchFocus(_ state: SidebarState) {
    withObservationTracking { _ = state.ourWindowFocused } onChange: { [weak self, weak state] in
      Task { @MainActor in
        guard let self, let state else { return }
        self.refresh(); self.watchFocus(state)
      }
    }
  }

  /// Saves half a second after the last change, so a burst of clicks is one write.
  private func scheduleSave() {
    pendingSave?.cancel()
    pendingSave = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(500))
      if !Task.isCancelled { self?.saveNow() }
    }
  }

  /// The shared data, with the active sidebar's Space and tab (older builds read those).
  private func saveNow() {
    guard let s = state, !resetting else { return }
    do { try store.save(s.saved) } catch { NSLog("%@", "Sidebar: save failed: \(error)") }
  }
  private func save(_ s: SidebarState) {
    guard !resetting else { return }
    do { try store.save(s.saved) } catch { NSLog("%@", "Sidebar: save failed: \(error)") }
  }

  /// The sidebar windows and what each shows (ids and frames only), for the next launch.
  private func saveLayout() {
    guard !windows.isEmpty, !resetting else { return }
    let saved = SavedSidebars(windows: windows.compactMap { w in
      pageRect(w).map { .init(profile: w.profile, space: w.state.space?.id, tab: w.state.selectedTab, frame: $0, pages: model.pages(of: w.id)) }
    })
    if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "sidebarWindows") }
  }

  private var quitting = false
  func applicationWillTerminate(_ note: Notification) {
    quitting = true
    bridge?.stop()
    pendingSave?.cancel()
    saveLayout()
    if let state { save(state) }
  }

  /// Chrome only starts helpers listed in its NativeMessagingHosts folder: list ours, pointing at this copy of the
  /// app (so moving or updating the app keeps working). Runs at every launch; nothing to do without Chrome.
  static func registerChromeHelper() {
    // `swift run` / tests register their own; a test run must not point the real Chrome at a test copy.
    guard Bundle.main.bundleURL.pathExtension == "app", !testing else { return }
    let chrome = URL.homeDirectory.appending(path: "Library/Application Support/Google/Chrome")
    guard FileManager.default.fileExists(atPath: chrome.path) else { return }
    let dir = chrome.appending(path: "NativeMessagingHosts")
    let manifest = ChromeHelper.manifest(path: Bundle.main.bundleURL.appending(path: "Contents/Helpers/sidebar-host").path)
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        .write(to: dir.appending(path: "\(ChromeHelper.name).json"), options: .atomic)
    } catch { NSLog("%@", "Sidebar: couldn't register the Chrome helper: \(error)") }
  }

  func applicationDidFinishLaunching(_ note: Notification) {
    #if DEBUG
    // Made-up data only: a test data folder and made-up Arc files, so the user's Arc folder is never read.
    let env = ProcessInfo.processInfo.environment
    if Self.testing, env["SIDEBAR_IMPORT_DIR"] != nil, let dir = env["SIDEBAR_STORE_SHOTS"] {
      do { try StoreScreenshots.render(to: dir); exit(0) } catch { NSLog("%@", "Store screenshots failed: \(error)"); exit(1) }
    }
    if Self.testing, env["SIDEBAR_IMPORT_DIR"] != nil, let dir = env["SIDEBAR_THEME_CHECK"] { exit(ThemeCheck.run(to: dir) ? 0 : 1) }
    if Self.testing, env["SIDEBAR_IMPORT_DIR"] != nil, let dir = env["SIDEBAR_ONBOARDING_SHOTS"] {
      do { try OnboardingShots.render(to: dir); exit(0) } catch { NSLog("%@", "Welcome renders failed: \(error)"); exit(1) }
    }
    #endif
    NSApp.setActivationPolicy(Self.headless ? .accessory : .regular) // SwiftPM executables start as background apps
    signal(SIGPIPE, SIG_IGN) // a browser hanging up mid-message must never kill the sidebar
    Self.registerChromeHelper()
    _ = Self.updater // starts the update schedule
    #if DEBUG
    listenForTestCommands()
    #endif
    if !Self.headless { pauseKey.enable([.init(code: kVK_ANSI_S, modifiers: controlKey | optionKey | cmdKey) { [weak self] in self?.togglePause() }]) }
    guard let first = firstState else { return }
    Self.shared = self
    // Which Chrome folder each existing profile is, read now (before any connects): see recordChromeFolders.
    ConnectionLog.add("app started", profile: nil, folder: nil, detail: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    profileFolders = ChromeProfiles.folders(); first.recordChromeFolders(profileFolders)
    recordScreens()
    restoreSidebars(first)
    if !Self.headless {
      NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
        let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        let id = app?.bundleIdentifier ?? "", t0 = Date.now
        MainActor.assumeIsolated { self?.appActivated(id, at: t0) }
      }
    }
    startBridge(); observeFront(); refresh()
    if !paused, !Self.headless { activeWindow?.panel.makeKeyAndOrderFront(nil); NSApp.activate() }
    showWelcomeIfNeeded(first)
  }

  // MARK: making, moving and closing sidebar windows

  /// Last session's sidebar windows (profile, Space, tab, page frame), fitted to today's screens; otherwise one for
  /// the profile showing, at the left edge of the main screen (today's look).
  private func restoreSidebars(_ first: SidebarState) {
    let saved = UserDefaults.standard.data(forKey: "sidebarWindows").flatMap { try? JSONDecoder().decode(SavedSidebars.self, from: $0) }
    for v in saved?.windows ?? [] where first.profiles.contains(where: { $0.key == v.profile }) { // not 1.0.0's Safari
      let f = SidebarWindows.fit(v.frame, screens: Self.screenFrames)
      guard case let .opened(id, profile, _) = model.open(profile: v.profile, frame: f) else { continue }
      let state = windows.isEmpty ? first : SidebarState(data: first.data)
      state.showProfile(profile)
      if let i = state.layout.spaces.firstIndex(where: { $0.id == v.space && $0.profile == profile }) { state.select(spaceAt: i) }
      if let t = v.tab, state.find(t) != nil { state.selectedTab = t }
      for k in v.pages ?? [] { model.show(k, in: id) } // its pages stay its own (Chrome keeps them open across our restart)
      addWindow(SidebarWindow(id: id, profile: profile, state: state))
    }
    if windows.isEmpty, let main = Self.screenFrames.first,
       case let .opened(id, profile, _) = model.open(profile: first.currentProfile, frame: SidebarWindows.fullPage(main)) {
      addWindow(SidebarWindow(id: id, profile: profile, state: first))
    }
    setActive(windows.last)
    for w in windows { if let f = dockFrame(w) { w.panel.setFrame(f, display: false) } }
  }

  private func addWindow(_ w: SidebarWindow) {
    w.visibility.paused = paused
    windows.append(w)
    wire(w)
    current.count = windows.count
  }

  /// Does what a SidebarWindows change says. `page`: the page that caused it.
  private func apply(_ changes: [SidebarWindows.Change], page: String?) {
    for change in changes {
      TestRecorder.log("windows", ["change": "\(change)".replacingOccurrences(of: " ", with: "")])
      switch change {
      case let .opened(id, profile, _):
        // Starts on that profile's last Space (or its first).
        let same = windows.last { $0.profile == profile }
        guard let data = (same ?? activeWindow)?.state.data ?? firstState?.data else { continue }
        let s = SidebarState(data: data, spaceIndex: same?.state.spaceIndex ?? 0)
        s.showProfile(profile)
        let w = SidebarWindow(id: id, profile: profile, state: s)
        addWindow(w)
        if let f = dockFrame(w) { w.panel.setFrame(f, display: false) }
        if !paused { slideIn(w) }
        trace("new sidebar window \(id)")
      case let .followed(id, _):
        // Glued: the sidebar follows its page as the user drags it (no animation, every frame).
        guard let w = window(id), let f = dockFrame(w) else { continue }
        w.panel.setFrame(f, display: true)
      case let .fitted(id, _):
        guard let w = window(id) else { continue }
        if let f = dockFrame(w) { w.panel.setFrame(f, display: true) }
        placeBrowserWindows(w)
        restack([w])
      case let .joined(key, id):
        guard let w = window(id) else { continue }
        // Shown in one place: any other window that had it selected goes back to its previous page.
        for other in windows where other !== w { other.state.fallBack(from: key) { [weak self] in self?.model.owner[$0] == other.id } }
        if w.state.find(key) != nil { w.state.selectedTab = key }
        place(key)
      case let .closed(id, into):
        guard let w = window(id) else { continue }
        removing.insert(id)
        w.edgeTimer?.invalidate()
        w.panel.orderOut(nil); w.panel.close()
        windows.removeAll { $0.id == id }
        removing.remove(id)
        if let into, let target = window(into) { placeBrowserWindows(target) }
        else {
          // No other window of that profile: its pages close with it, like closing an Arc window (still in the
          // sidebar, nothing archived).
          for key in w.state.live where model.owner[key] == nil && !windows.contains(where: { model.owner[key] == $0.id }) {
            if w.state.find(key) != nil, w.state.layout.spaces.contains(where: { $0.profile == w.profile && SidebarState.contains($0.pinned + $0.today, key) }) {
              w.state.unload(key)
            }
          }
        }
        trace("sidebar window \(id) closed\(into.map { ", pages to \($0)" } ?? "")")
      }
    }
    if !changes.isEmpty {
      current.count = windows.count
      setActive(window(model.active))
      saveLayout()
      refresh() // the shortcuts follow the keyboard: a focused page that changed window (a split) takes them along
    }
  }
  /// Sidebar windows being taken away by the app (their × closing isn't a user's Close Window).
  private var removing: Set<Int> = []

  /// Display changes shorter than 1.5 s are ignored (a monitor waking or flapping). After that, sidebars follow their
  /// pages (macOS moves browser windows off a display that's gone): each is fitted to today's screens.
  private var displayTimer: Timer?
  private let launchedAt = Date()
  /// When macOS last said the displays changed (page moves soon after are its doing, not the user's).
  private var screensChangedAt = Date.distantPast
  private func displaysChanged() {
    displayTimer?.invalidate()
    displayTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.recordScreens()
        for w in self.windows {
          guard let page = self.pageRect(w) else { continue }
          let fitted = SidebarWindows.fit(page, screens: Self.screenFrames)
          if fitted != page, let c = self.model.refit(w.id, to: fitted) { self.apply([c], page: nil) }
          else if let f = self.dockFrame(w) { w.panel.setFrame(f, display: true) }
        }
      }
    }
  }

  /// Stacking, not hiding: another app coming forward covers a sidebar exactly as it covers its page, so there's
  /// nothing to do. The browser coming forward raises all its windows over our panels: put each panel straight back
  /// above its page.
  private func appActivated(_ bundleID: String, at t0: Date) {
    guard Self.browsers.contains(bundleID) else { return }
    restack(windows, onlyIfCovered: true, since: t0)
  }

  /// orderAbovePage now and again 50, 150 and 400 ms later. The window server raises a browser's windows (⌘Tab) or
  /// lists a new page window (a takeover) a moment after the app or the extension says so: one check can find the page
  /// not in front yet, skip the panel, and leave it behind the other app. Ordering a panel directly above its own page
  /// again is harmless (it never lifts it over another app that covers the page).
  private func restack(_ ws: [SidebarWindow], onlyIfCovered: Bool = false, since t0: Date? = nil) {
    for delay in [0, 0.05, 0.15, 0.4] {
      let run = { [weak self] in
        guard let self else { return }
        let n = self.orderAbovePage(ws.filter { w in self.windows.contains { $0 === w } }, onlyIfCovered: onlyIfCovered)
        if let t0, delay == 0 || n > 0 {
          TestRecorder.log("reordered", ["windows": self.windows.count, "ordered": n, "ms": String(format: "%.1f", Date.now.timeIntervalSince(t0) * 1000)])
        }
      }
      if delay == 0 { run() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { run() } } }
    }
  }

  /// A Chrome profile's connection closed. If it doesn't come back within a few seconds (Chrome unloaded the profile
  /// because its last window closed, or Chrome quit), that profile's sidebar windows close; a reconnect is no reason.
  private func profileLeft(_ id: String?) {
    guard let id, let key = state?.profiles.first(where: { $0.extensionID == id })?.key else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.bridge?.connectedProfiles.contains(id) != true else { return }
        // Its pages closed with it: Chrome quitting or unloading a profile doesn't report them one by one, and pages
        // still counted as open would keep its next start window from being glued to its sidebar.
        if let state = self.state {
          for k in state.live where self.window(self.model.owner[k])?.profile == key { state.apply(.closed(key: k)) }
        }
        self.apply(self.model.profileGone(key), page: nil)
      }
    }
  }

  /// File › New Window (⌘N): another sidebar window of the active one's profile, offset like a new browser window.
  func newSidebarWindow() {
    guard let w = activeWindow, let c = model.newWindow(like: w.id, screens: Self.screenFrames) else { NSSound.beep(); return }
    apply([c], page: nil)
  }

  /// Close Window (⇧⌘W, or a sidebar's ×): its pages go to another window of the same profile, else they close
  /// with it (they stay in the sidebar; nothing is archived).
  func closeSidebarWindow(_ w: SidebarWindow? = nil) {
    guard let w = w ?? activeWindow else { return }
    guard windows.count > 1 else { // the last one only hides (there is always a sidebar), until the Dock icon or ⌘S
      w.visibility.close(); w.edge.reset()
      refresh(); placeBrowserWindows()
      return
    }
    guard let c = model.close(w.id) else { return }
    apply([c], page: nil)
  }
  var sidebarCount: Int { windows.count }

  // Never quit because a window closed: macOS doesn't count our sidebar panel as a window, so a hidden
  // SwiftUI helper window closing made it think the app was empty and quit it. Quit only with Cmd+Q.
  func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }

  /// Clicking the Dock icon brings the sidebar back if it was closed.
  func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if paused { togglePause(); return false } // the Dock icon brings the sidebar back: that's Resume
    let wasFull = visibility.pageFullWidth
    visibility.reopen(); edge.reset()
    refresh()
    if wasFull { placeBrowserWindows() }
    return false
  }

  // Tests only: record what asked the app to quit and which windows closed, to chase an unexpected exit.
  private var testLog: Bool { Self.testing }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if testLog { NSLog("%@", "Sidebar test: QUIT requested\n" + Thread.callStackSymbols.prefix(25).joined(separator: "\n")) }
    return .terminateNow
  }
  func applicationWillFinishLaunching(_ note: Notification) {
    guard testLog else { return }
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { n in
      let w = n.object as? NSWindow
      NSLog("%@", "Sidebar test: window closing: \(type(of: w as Any)) '\(w?.title ?? "")' \(w?.frame ?? .zero)")
    }
  }
}

/// SwiftUI only tracks hover in the window that has keyboard focus, which is usually the browser.
/// This extra tracking area is always active, so hover highlights and the × work while Chrome
/// keeps keyboard focus.
final class HoverHostingView<Content: View>: NSHostingView<Content> {
  private var always: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let always { removeTrackingArea(always) }
    let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                              owner: self, userInfo: nil)
    addTrackingArea(area)
    always = area
  }
}

/// Works like Spotlight: clicking it doesn't pull focus away from the browser, and every click counts.
final class SidebarPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  /// Glued exactly where it's put, on any display (above or left of the main one too): AppKit would otherwise push a
  /// window's top below the menu bar of the screen it thinks it's on.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
  /// Yellow button: hide the sidebar (like Cmd+S). A real minimize would just be undone by auto-show.
  var onMinimize: (() -> Void)?

  override func performMiniaturize(_ sender: Any?) { onMinimize?() }
  override func miniaturize(_ sender: Any?) { onMinimize?() }

  // The browser is usually the active window. macOS normally swallows the first click on an inactive
  // window just to focus it, so clicking a tab or folder would seem to do nothing. Taking key first
  // (allowed without activating the app, because this is a non-activating panel) lets the click through.
  /// Cmd+Z / Ctrl+Z in the sidebar (not while typing a name): undo the last split or closed tab.
  var onUndo: (() -> Void)?
  /// Cmd+, in the sidebar: Settings (Air Traffic Control), like Arc.
  var onSettings: (() -> Void)?

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, event.charactersIgnoringModifiers == "z",
       event.modifierFlags.intersection([.command, .control, .shift, .option]) == .command
         || event.modifierFlags.intersection([.command, .control, .shift, .option]) == .control,
       !(firstResponder is NSText) {
      onUndo?(); return
    }
    if event.type == .keyDown, event.charactersIgnoringModifiers == ",",
       event.modifierFlags.intersection([.command, .control, .shift, .option]) == .command {
      onSettings?(); return
    }
    if event.type == .leftMouseDown, !isKeyWindow { makeKey() }
    super.sendEvent(event)
  }
}


/// Arc's menu bar (File, Edit, View, Spaces, Tabs, Archive, Window, Help), with the items that make sense
/// for a sidebar driving other browsers. Shown while the app is in front (Library, Settings); the same
/// shortcuts also work from the sidebar's tab windows through HotKeys.
struct SpaceCommands: Commands {
  let current: CurrentSidebar
  private var state: SidebarState? { current.state }
  @AppStorage("paused") private var paused = false
  @AppStorage("recordTestSession") private var recordTestSession = false
  var body: some Commands {
    CommandGroup(after: .appInfo) {
      if let updater = AppDelegate.updater { Button("Check for Updates…") { updater.checkForUpdates(nil) } }
      Divider()
      // ⌃⌥⌘S works everywhere (a global shortcut); shown here so it can be found.
      Button(paused ? "Resume Sidekick Sidebar" : "Pause Sidekick Sidebar") { state?.onPause?(!paused) }
        .keyboardShortcut("s", modifiers: [.control, .option, .command])
    }
    CommandGroup(replacing: .newItem) {
      Button("New Tab…") { state?.onCommandBar?(false) }.keyboardShortcut("t")
      Button("Restore Last Closed Tab") { state?.undoClose() }.keyboardShortcut("t", modifiers: [.command, .shift])
      Divider()
      Button("Open Command Bar") { state?.onCommandBar?(true) }.keyboardShortcut("l")
    }
    CommandGroup(replacing: .undoRedo) {
      Button("Undo") { state?.undo() }.keyboardShortcut("z")
    }
    CommandGroup(after: .pasteboard) {
      Divider()
      Button("Copy URL") { if let state { AppDelegate.copyURL(state, markdown: false) } }.keyboardShortcut("c", modifiers: [.command, .shift])
      Button("Copy URL as Markdown") { if let state { AppDelegate.copyURL(state, markdown: true) } }.keyboardShortcut("c", modifiers: [.command, .shift, .option])
    }
    CommandGroup(replacing: .appSettings) {
      Button("Settings…") { if let state { SettingsWindow.show(state) } }.keyboardShortcut(",")
    }
    CommandGroup(replacing: .sidebar) {
      Button("Hide Sidebar") { AppDelegate.shared?.toggleSidebar(source: "menu") }.keyboardShortcut("s")
      Divider()
      Button("Add Split View") { state?.onNewSplit?() }.keyboardShortcut("=", modifiers: [.control, .shift])
      Button("Close this Split Pane") { if let id = state?.selectedTab { state?.separate(id) } }.keyboardShortcut("-", modifiers: [.control, .shift])
      Divider()
      Button("Refresh the Page") { state?.navigate(.reload) }.keyboardShortcut("r")
    }
    CommandMenu("Spaces") {
      Button("New Space…") { state?.drafting = true }
      Button("Edit Theme…") { state?.editingTheme = true }
      Button("Rename Space") { state?.renaming = "space" }
      Divider()
      Button("Next Space") { state?.switchSpace(by: 1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
      Button("Previous Space") { state?.switchSpace(by: -1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
      Divider()
      ForEach(Array((state?.visibleSpaces ?? []).prefix(9).enumerated()), id: \.offset) { i, s in
        Button(state?.space(at: s)?.title ?? "") { state?.switchTo(number: i + 1) }
          .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .control)
      }
      Divider()
      Button("Manage Spaces…") { if let state { AppDelegate.openLibrary(state, "Spaces") } }
      if let state { SwitchProfileMenu(state: state) }
    }
    CommandMenu("Tabs") {
      Button("New Tab…") { state?.onCommandBar?(false) }
      Button("Pin/Unpin Tab") { if let id = state?.selectedTab { state?.togglePin(id) } }.keyboardShortcut("d")
      Button("New Folder…") { state?.renaming = state?.newFolder() }
      Divider()
      Button("Next Tab") { state?.selectTab(by: 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
      Button("Previous Tab") { state?.selectTab(by: -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
      Divider()
      Button("Clear Today") { state?.clearToday() }.keyboardShortcut("k", modifiers: [.command, .shift])
      Divider()
      ForEach(Array((state?.favorites ?? []).prefix(9).enumerated()), id: \.offset) { i, fav in
        Button(fav.title) { state?.selectFavorite(number: i + 1) }
          .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
      }
    }
    CommandMenu("Archive") {
      Button("Go Back") { state?.navigate(.back) }.keyboardShortcut("[")
      Button("Go Forward") { state?.navigate(.forward) }.keyboardShortcut("]")
      Divider()
      Button("View Archive…") { if let state { AppDelegate.openLibrary(state, "Archived Tabs") } }
      Button("Clear Archive…") {
        let a = NSAlert()
        a.messageText = "Clear the Archive?"
        a.informativeText = "Archived tabs are removed for good. Tabs in your Spaces aren't touched."
        a.addButton(withTitle: "Clear Archive"); a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn { state?.clearArchive() }
      }
    }
    CommandGroup(before: .windowList) {
      // Sidebar windows, like Arc's windows: one sidebar glued to its browser window.
      Button("New Window") { AppDelegate.shared?.newSidebarWindow() }.keyboardShortcut("n")
      Button("Close Window") { AppDelegate.shared?.closeSidebarWindow() }.keyboardShortcut("w", modifiers: [.command, .shift])
      Divider()
      Button("View Library") { state?.libraryOpen.toggle() }.keyboardShortcut("l", modifiers: [.command, .shift])
      Button("View Downloads…") { if let state { AppDelegate.openLibrary(state, "Downloads") } }.keyboardShortcut("j", modifiers: [.command, .shift])
      Button("View Media…") { if let state { AppDelegate.openLibrary(state, "Media") } }
      Divider()
    }
    CommandGroup(replacing: .help) {
      Button("Welcome & Tour") { state?.onWelcome?() }
      // A log of what the sidebars do (ids and hashes only), to diagnose a hands-on test. TestRecorder.
      Toggle("Record Test Session", isOn: $recordTestSession)
      Divider()
      Button("Essential Keyboard Shortcuts") { if let state { SettingsWindow.show(state, tab: .shortcuts) } }
    }
  }
}

/// Where Sparkle looks for updates: the Info.plist feed, unless the "updateFeedURL" default names another one
/// (used to test an update from a local feed). Updates must still carry our signature either way.
final class UpdateFeed: NSObject, SPUUpdaterDelegate {
  func feedURLString(for updater: SPUUpdater) -> String? { UserDefaults.standard.string(forKey: "updateFeedURL") }
}
