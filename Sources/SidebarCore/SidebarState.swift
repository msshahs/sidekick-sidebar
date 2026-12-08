import Foundation
import Observation

/// What every sidebar shares: the Spaces, pins, folders, Favorites and archive, and which tabs have a browser
/// window open. One per app; each sidebar window is a SidebarState looking at it.
@MainActor @Observable
public final class SidebarData {
  public var layout: ArcLayout { didSet { onChange?() } }
  /// Folders the user closed. Empty = every folder open, which is how Arc showed them.
  public var collapsed: Set<String> = [] { didSet { onChange?() } }
  /// Closed tabs, newest last. Safety rule: closing never destroys a tab; Cmd+Z brings it back.
  public var archive: [SidebarState.Closed] = [] { didSet { onChange?() } }
  /// Tabs that currently have a browser window open (not saved: windows don't survive a restart).
  public var live: Set<String> = []
  /// What the browser reports for a live tab (current page and title).
  public var liveInfo: [String: SidebarState.LiveInfo] = [:]
  /// When each tab was last shown, for "Archive tabs after". Saved; not observed (nothing on screen shows it).
  @ObservationIgnored var lastActive: [String: Date] = [:]
  /// Undo for drag and drop: the layout before and after each change, newest last.
  @ObservationIgnored var layoutUndo: [(before: ArcLayout, after: ArcLayout)] = []
  /// Called after any change to the shared data, so the app can save.
  @ObservationIgnored public var onChange: (() -> Void)?
  public init(layout: ArcLayout) { self.layout = layout }
}

/// What one sidebar is showing right now (its profile, Space, selected tab), over the shared SidebarData. Pure
/// state, no UI, so it can be unit-tested.
@MainActor @Observable
public final class SidebarState {
  public let data: SidebarData
  public private(set) var layout: ArcLayout { get { data.layout } _modify { yield &data.layout } set { data.layout = newValue } }
  public private(set) var spaceIndex = 0 { didSet { onChange?() } }
  public var selectedTab: String? { didSet { onChange?(); if let t = selectedTab, t != oldValue { recent.removeAll { $0 == t }; recent.append(t); if recent.count > 20 { recent.removeFirst() } } } }
  /// Tabs this sidebar showed, most recent last (to fall back to when another sidebar takes one).
  @ObservationIgnored var recent: [String] = []

  /// Another sidebar now shows `key` (a tab is shown in one place at a time): this one goes back to the tab it showed
  /// before, if it still shows it (`mine`), else to nothing.
  public func fallBack(from key: String, mine: (String) -> Bool) {
    recent.removeAll { $0 == key }
    guard selectedTab == key else { return }
    selectedTab = recent.last { mine($0) }
  }
  /// What's being renamed in the sidebar right now (a tab/folder id, or "space"). UI only, not saved.
  public var renaming: String?
  /// The current Space's theme editor is open (right-click › Edit Theme…). UI only.
  public var editingTheme = false
  /// Folders the user closed (shared by every sidebar).
  public private(set) var collapsed: Set<String> { get { data.collapsed } _modify { yield &data.collapsed } set { data.collapsed = newValue } }
  /// Closed tabs, newest last (shared). Safety rule: closing never destroys a tab; Cmd+Z brings it back.
  public private(set) var archive: [Closed] { get { data.archive } _modify { yield &data.archive } set { data.archive = newValue } }
  /// Called after a change to this sidebar's own state (Space, selected tab), so the app can save.
  @ObservationIgnored public var onChange: (() -> Void)?

  // MARK: live browser tabs (shared: not saved, windows don't survive a restart)
  public private(set) var live: Set<String> { get { data.live } _modify { yield &data.live } set { data.live = newValue } }
  public private(set) var liveInfo: [String: LiveInfo] { get { data.liveInfo } _modify { yield &data.liveInfo } set { data.liveInfo = newValue } }
  /// One of our tab windows has focus in the browser (so our shortcuts should be active).
  public private(set) var ourWindowFocused = false
  public struct LiveInfo: Equatable, Sendable {
    public var url: String?, title: String?
    /// The page's favicon address as Chrome reports it.
    public var icon: String? = nil
  }
  /// Ask the browser to show this tab (open or focus its window).
  @ObservationIgnored public var onActivate: ((Node) -> Void)?
  /// Ask the browser to close this tab's window.
  @ObservationIgnored public var onCloseLive: ((String) -> Void)?
  /// Ask the browser to load a URL in this tab (command bar, Cmd+L).
  @ObservationIgnored public var onGo: ((String, String) -> Void)?
  /// Open the command bar (true = for the current tab, like Cmd+L; false = new tab, like Cmd+T).
  @ObservationIgnored public var onCommandBar: ((Bool) -> Void)?
  /// "New Split" (⌃⇧=): pick a page in the command bar and show it beside the current tab.
  @ObservationIgnored public var onNewSplit: (() -> Void)?
  /// A sidebar row started being dragged (the app shows Arc's drop-on-the-page split preview).
  @ObservationIgnored public var onDragStart: ((String) -> Void)?
  /// The Space last used in each profile (profile key → Space id), to come back to it.
  @ObservationIgnored var lastSpace: [String: String] = [:]
  var lastActive: [String: Date] { get { data.lastActive } _modify { yield &data.lastActive } set { data.lastActive = newValue } }
  /// The row being dragged right now (set when a drag starts), so drop targets can preview what will happen.
  @ObservationIgnored public var dragging: String?
  var layoutUndo: [(before: ArcLayout, after: ArcLayout)] { get { data.layoutUndo } _modify { yield &data.layoutUndo } set { data.layoutUndo = newValue } }
  /// Undo put a split back: browser windows need laying out again.
  @ObservationIgnored public var onRetile: (() -> Void)?
  /// Arc's New Space draft page is showing in the sidebar ("+" › New Space, Spaces › New Space…). UI only.
  public var drafting = false
  /// How far a two-finger swipe has dragged the Space's list sideways (points). UI only.
  public var swipeOffset: CGFloat = 0
  /// A swipe was let go past the point of no return: the old Space fades out while the new one settles. UI only.
  public var swipeLeaving = false
  /// The Library screen is open (bottom-left button or ⇧⌘L). UI only.
  public var libraryOpen = false { didSet { if libraryOpen != oldValue { onLibrary?(libraryOpen) } } }
  @ObservationIgnored public var onLibrary: ((Bool) -> Void)?
  /// Set by "New Split": the next new tab joins this tab's split view.
  public var splitAnchor: String?
  /// The tab most recently put into a split (what Cmd/Ctrl+Z undoes first).
  public var lastSplit: String?
  /// The sidebar's own hide/show button (same as Cmd+S).
  @ObservationIgnored public var onToggleSidebar: (() -> Void)?
  /// Help › Welcome & Tour, the Library and Settings: show the welcome again.
  @ObservationIgnored public var onWelcome: (() -> Void)?
  /// Pause Sidekick Sidebar (true) or Resume (false), from a menu or Settings.
  @ObservationIgnored public var onPause: ((Bool) -> Void)?
  /// Ask the browser to go back / forward / reload this tab.
  @ObservationIgnored public var onNavigate: ((String, NavAction) -> Void)?

  /// The ← → ↻ buttons act on the selected tab. A tab that isn't open yet: ↻ opens it, ← → do nothing.
  public func navigate(_ action: NavAction) {
    guard let id = selectedTab else { return }
    if live.contains(id) { onNavigate?(id, action) }
    else if action == .reload { activate(id) }
  }

  public struct Closed: Sendable, Codable, Equatable {
    public let tab: Node
    var spaceIndex: Int
    /// nil = a saved tab (pinned or favorite): it stayed in place, Cmd+Shift+T just reopens its page.
    let todayBefore: [Node]?
    /// When it was closed (for the Library). Optional, so older saves still load.
    public var closedAt: Date? = .now
  }

  public convenience init(layout: ArcLayout) { self.init(data: SidebarData(layout: layout)) }
  /// Another sidebar over the same data (a second screen): same profile and Space to start with.
  public init(data: SidebarData, spaceIndex: Int = 0, selectedTab: String? = nil) {
    self.data = data
    self.spaceIndex = data.layout.spaces.indices.contains(spaceIndex) ? spaceIndex : 0
    self.selectedTab = selectedTab
  }

  public convenience init(saved: SavedState) {
    self.init(layout: saved.layout)
    archive = saved.archive
    collapsed = saved.collapsed
    selectedTab = saved.selectedTab
    lastActive = saved.lastActive ?? [:]
    spaceIndex = layout.spaces.indices.contains(saved.spaceIndex) ? saved.spaceIndex : 0
    dropSafari()
  }

  public var saved: SavedState {
    SavedState(layout: layout, archive: archive, spaceIndex: spaceIndex, collapsed: collapsed, selectedTab: selectedTab, lastActive: lastActive)
  }

  /// Arc's "Archive tabs after": Today tabs not shown for `age` go to the Archive (nothing is lost; the
  /// Library brings them back). Pinned tabs, favorites, the current tab and open windows stay.
  public func archiveStale(olderThan age: TimeInterval, now: Date = .now) {
    for s in layout.spaces {
      for t in CommandSearch.flat(s.today) where t.id != selectedTab && !live.contains(t.id) {
        guard let seen = lastActive[t.id] else { lastActive[t.id] = now; continue } // first check: start the clock
        if now.timeIntervalSince(seen) > age { closeTab(t.id, fromBrowser: false, pickNext: false); lastActive[t.id] = nil }
      }
    }
  }

  public var space: Space? { layout.spaces.indices.contains(spaceIndex) ? layout.spaces[spaceIndex] : nil }

  /// Ctrl+1…Ctrl+9, 1-based like Arc. Numbers without a Space are ignored.
  public func switchTo(number: Int) {
    let v = visibleSpaces // within the profile that's showing
    if v.indices.contains(number - 1) { spaceIndex = v[number - 1] }
  }

  /// Arc keeps favorites per profile; a Space shows its own profile's favorites.
  public var favorites: [Node] { layout.favoritesByProfile[currentProfile] ?? [] }

  /// Cmd+1…Cmd+9 opens favorite N, like Arc. Numbers without a favorite are ignored.
  public func selectFavorite(number: Int) {
    if favorites.indices.contains(number - 1) { activate(favorites[number - 1].id) }
  }

  /// Clicking a tab: select it and ask the browser to show it.
  public func activate(_ id: String) {
    selectedTab = id
    lastActive[id] = .now
    for p in splitPeers(of: id) ?? [] where p.id != id { onActivate?(p) } // split panes open side by side
    if let node = find(id) { onActivate?(node) }
  }

  /// Title to show: the live page title while the tab is open, else the saved one.
  public func title(of node: Node) -> String {
    if let t = liveInfo[node.id]?.title, !t.isEmpty { return t }
    return node.title
  }

  /// The × on a row. A Today tab moves to the archive; a pinned tab stays pinned (Arc only unloads it).
  /// Closing the tab that's showing shows the next one the way Arc picks it (`successor`), never another Space.
  public func close(_ id: String) { closeTab(id, fromBrowser: false) }

  /// A tab just closed: Chrome then focuses its next window by itself (by z-order, often another Space's page).
  /// For a moment, focus reports for any tab but the one picked to follow are not the user choosing a tab.
  @ObservationIgnored var justClosed: (next: String?, at: Date)?
  @ObservationIgnored var clock: () -> Date = { .now }

  /// The tab Arc shows after the showing tab `id` closes (settled hands-on in Arc, docs/RESEARCH-tab-close.md):
  /// the tab shown just before it, one step back, if it's in the same Space and open; else the row above it in its
  /// list (Today, or pinned for a pinned tab), else the row below; else nothing. A closed folder there means nothing,
  /// an open one is looked into; the other pane of a split stays. Never a tab of another Space.
  func successor(afterClosing id: String) -> String? {
    if let other = splitPeers(of: id)?.first(where: { $0.id != id }) { return other.id }
    let si = spaceIndex(containing: id) ?? spaceIndex // a Favorite belongs to the Space showing
    if let k = recent.lastIndex(of: id), k > 0, case let prev = recent[k - 1], live.contains(prev), find(prev) != nil,
       (spaceIndex(containing: prev) ?? spaceIndex) == si { return prev }
    guard layout.spaces.indices.contains(si) else { return nil }
    func rows(_ nodes: [Node]) -> [String?] {
      nodes.flatMap { n -> [String?] in
        switch n.kind {
        case .tab: [n.id]
        case .split: [n.children.first?.id]
        case .folder: collapsed.contains(n.id) ? [nil] : rows(n.children)
        }
      }
    }
    for list in [layout.spaces[si].today, layout.spaces[si].pinned] where Self.contains(list, id) {
      let r = rows(list)
      guard let k = r.firstIndex(of: id) else { return nil }
      return k > 0 ? r[k - 1] : r.indices.contains(k + 1) ? r[k + 1] : nil
    }
    return nil
  }

  /// Its sidebar window closed (like closing an Arc window): the page's browser window closes, the tab stays where it
  /// is in the sidebar, nothing is archived.
  public func unload(_ id: String) {
    guard live.contains(id) else { return }
    live.remove(id); liveInfo[id] = nil
    onCloseLive?(id)
  }

  /// `pickNext`: false for bulk closes (Clear, Archive Tabs Below, auto-archive), which leave nothing selected rather
  /// than opening each next tab in turn.
  private func closeTab(_ id: String, fromBrowser: Bool, pickNext: Bool = true) {
    lastSplit = nil
    let next = selectedTab == id && pickNext ? successor(afterClosing: id) : nil
    if selectedTab == id || live.contains(id) { justClosed = (next, clock()) }
    if selectedTab == id { selectedTab = nil }
    recent.removeAll { $0 == id }
    defer { if let next, find(next) != nil { activate(next) } } // shows it in the browser, over Chrome's own pick
    let wasLive = live.contains(id)
    if wasLive {
      live.remove(id); liveInfo[id] = nil
      if !fromBrowser { onCloseLive?(id) }
    }
    guard let si = layout.spaces.indices.first(where: { Self.contains(layout.spaces[$0].today, id) }) else {
      // A saved tab only unloads; remember it so Cmd+Shift+T reopens it rather than an older Today tab.
      if wasLive, let node = find(id) { archive.append(Closed(tab: node, spaceIndex: spaceIndex(containing: id) ?? spaceIndex, todayBefore: nil)) }
      return
    }
    let space = layout.spaces[si]
    func removing(_ nodes: [Node]) -> (kept: [Node], removed: Node?) {
      var removed: Node?
      let kept = nodes.compactMap { n -> Node? in
        if n.id == id, n.kind == .tab { removed = n; return nil }
        guard n.kind == .split, removed == nil else { return n }
        let inner = removing(n.children)
        removed = inner.removed
        var copy = n; copy.children = inner.kept
        return copy.children.isEmpty ? nil : copy
      }
      return (kept, removed)
    }
    let result = removing(space.today)
    guard let tab = result.removed else { return }
    archive.append(Closed(tab: tab, spaceIndex: si, todayBefore: space.today))
    layout.spaces[si].today = result.kept
  }

  /// Apply what a browser extension reports.
  public func apply(_ event: BridgeEvent) {
    switch event {
    case .hello, .error, .active, .startup, .moved, .minimized: break
    case let .live(key): live.insert(key)
    case let .updated(key, url, title, _, icon):
      guard live.contains(key) else { return } // only tabs we opened
      // A window we manage whose tab isn't in the sidebar (e.g. lost in an app restart): add it back to Today.
      if find(key) == nil, layout.spaces.indices.contains(spaceIndex) {
        layout.spaces[spaceIndex].today.insert(Node(id: key, kind: .tab, title: title ?? url ?? "Tab", url: url, children: []), at: 0)
      }
      let old = liveInfo[key]
      liveInfo[key] = LiveInfo(url: url ?? old?.url, title: (title?.isEmpty == false) ? title : old?.title,
                               icon: (icon?.isEmpty == false) ? icon : url == nil || url == old?.url ? old?.icon : nil)
      // Today tabs follow the page so a restart reopens where you were; pinned tabs keep their saved page, like Arc.
      if let si = layout.spaces.indices.first(where: { Self.contains(layout.spaces[$0].today, key) }) {
        Self.update(key, in: &layout.spaces[si].today) { n in
          if let url { n.url = url }
          if let t = liveInfo[key]?.title { n.title = t }
        }
      }
    case let .closed(key): // closed in the browser (Cmd+W). Ignored if we already unloaded it ourselves.
      if live.contains(key) { closeTab(key, fromBrowser: true) }
    case let .focused(key):
      ourWindowFocused = true
      if let c = justClosed, clock().timeIntervalSince(c.at) < 0.5, key != c.next { return } // Chrome's pick, not the user's
      lastActive[key] = .now
      if let si = spaceIndex(containing: key) { spaceIndex = si }
      selectedTab = key
    case .blurred:
      ourWindowFocused = false
    case let .adopted(key, openerKey, url, title):
      // A link opened from one of our tabs: it becomes a new Today tab at the top, in the opener's Space.
      // A link from another app (no opener) follows the Air Traffic Control rules.
      let si = openerKey.flatMap(spaceIndex(containing:)) ?? (openerKey == nil ? route(url) : nil) ?? spaceIndex
      guard layout.spaces.indices.contains(si), find(key) == nil else { return }
      layout.spaces[si].today.insert(Node(id: key, kind: .tab, title: title ?? url ?? "New Tab", url: url, children: []), at: 0)
      live.insert(key)
      liveInfo[key] = LiveInfo(url: url, title: title)
      spaceIndex = si
      selectedTab = key
    }
  }

  /// Open tabs in sidebar order (each profile's Favorites, then every Space's pinned and Today tabs, top to
  /// bottom; split panes left to right): the order Pause lays them out in one normal browser window.
  public var liveInOrder: [String] {
    func tabs(_ nodes: [Node]) -> [String] { nodes.flatMap { $0.kind == .tab ? [$0.id] : tabs($0.children) } }
    let favorites = layout.favoritesByProfile.keys.sorted().flatMap { tabs(layout.favoritesByProfile[$0] ?? []) }
    return (favorites + layout.spaces.flatMap { tabs($0.pinned + $0.today) }).filter(live.contains)
  }

  public func find(_ id: String) -> Node? {
    func search(_ nodes: [Node]) -> Node? {
      for n in nodes { if n.id == id { return n }; if let f = search(n.children) { return f } }
      return nil
    }
    return search(layout.favoritesByProfile.values.flatMap { $0 } + layout.spaces.flatMap { $0.pinned + $0.today })
  }

  func spaceIndex(containing id: String) -> Int? {
    layout.spaces.indices.first { Self.contains(layout.spaces[$0].pinned + layout.spaces[$0].today, id) }
  }

  public static func contains(_ nodes: [Node], _ id: String) -> Bool {
    nodes.contains { $0.id == id || contains($0.children, id) }
  }

  static func update(_ id: String, in nodes: inout [Node], _ change: (inout Node) -> Void) {
    for i in nodes.indices {
      if nodes[i].id == id { change(&nodes[i]); return }
      update(id, in: &nodes[i].children, change)
    }
  }

  /// Cmd+Z: reopen the most recently closed tab where it was.
  public func undoClose() {
    if !archive.isEmpty { restore(at: archive.count - 1) }
  }

  /// Library › Archived Tabs: bring back any archived tab where it was, and open it.
  public func restore(at index: Int) {
    guard archive.indices.contains(index) else { return }
    let last = archive.remove(at: index)
    guard layout.spaces.indices.contains(spaceIndex) else { return }
    let si = layout.spaces.indices.contains(last.spaceIndex) ? last.spaceIndex : spaceIndex // its Space is gone: the current one
    // Put just this tab back where it was. (Restoring the whole old Today list would wipe tabs opened since.)
    if find(last.tab.id) == nil {
      let today = layout.spaces[si].today
      let at = last.todayBefore?.firstIndex { $0.id == last.tab.id || Self.contains($0.children, last.tab.id) } ?? 0
      layout.spaces[si].today.insert(last.tab, at: min(at, today.count))
    }
    spaceIndex = si
    activate(last.tab.id) // reopen it in the browser too, like Arc
  }

  /// Cmd+D, like Arc: a Today tab becomes pinned (at the end of the pinned list); a pinned tab goes back
  /// to the top of Today. The tab, its browser window and its selection stay as they are.
  public func togglePin(_ id: String) {
    guard let si = spaceIndex(containing: id) else { return }
    var space = layout.spaces[si]
    if let tab = Self.remove(id, from: &space.today) {
      space.pinned.append(tab)
    } else if let tab = Self.remove(id, from: &space.pinned) {
      space.today.insert(tab, at: 0)
    } else { return }
    layout.spaces[si] = space
  }

  /// Cmd+T: a new Today tab at the top of the current Space, opened in the browser.
  @discardableResult public func newTab(url: String, id: String = UUID().uuidString) -> String? {
    guard layout.spaces.indices.contains(spaceIndex) else { return nil }
    layout.spaces[spaceIndex].today.insert(Node(id: id, kind: .tab, title: "New Tab", url: url, children: []), at: 0)
    if let anchor = splitAnchor { splitAnchor = nil; makeSplit(anchor, with: id) } // "New Split" picked this page
    activate(id)
    return id
  }

  /// What the command bar does on Enter.
  public func run(_ result: CommandResult, inCurrentTab: Bool) {
    switch result.kind {
    case let .tab(nodeID, _):
      if let si = spaceIndex(containing: nodeID) { spaceIndex = si }
      if let anchor = splitAnchor { splitAnchor = nil; makeSplit(anchor, with: nodeID) } // "New Split" picked an open tab
      activate(nodeID)
    case .url:
      go(result.url, inCurrentTab: inCurrentTab, routed: true)
    case .search:
      go(result.url, inCurrentTab: inCurrentTab)
    }
  }

  /// Cmd+L loads in the current tab; Cmd+T / Cmd+N open a new tab. A typed address that matches an Air
  /// Traffic Control rule opens as a new tab in that rule's Space (`routed`).
  public func go(_ url: String, inCurrentTab: Bool, routed: Bool = false) {
    if routed, splitAnchor == nil, let si = route(url), si != spaceIndex { spaceIndex = si; newTab(url: url); return }
    guard inCurrentTab, let id = selectedTab, find(id) != nil else { newTab(url: url); return }
    if live.contains(id) { onGo?(id, url); return }
    // Not open yet: Today tabs take the new page; pinned tabs keep their saved page (like Arc) and open a new tab.
    if let si = layout.spaces.indices.first(where: { Self.contains(layout.spaces[$0].today, id) }) {
      Self.update(id, in: &layout.spaces[si].today) { $0.url = url; $0.title = url }
      activate(id)
    } else {
      newTab(url: url)
    }
  }

  /// Removes a tab from a tree (inside folders and split views too); an emptied split view goes with it.
  static func remove(_ id: String, from nodes: inout [Node]) -> Node? {
    for i in nodes.indices {
      if nodes[i].id == id, nodes[i].kind == .tab { return nodes.remove(at: i) }
      if let found = remove(id, from: &nodes[i].children) {
        if nodes[i].kind == .split, nodes[i].children.isEmpty { nodes.remove(at: i) }
        return found
      }
    }
    return nil
  }

  public func toggleFolder(_ id: String) {
    if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
  }

  /// Address of the selected tab (Copy URL).
  public var selectedURL: String? { selectedTab.flatMap { liveInfo[$0]?.url ?? find($0)?.url } }

  /// Host of the selected tab, shown in the address pill (Arc shows the host only).
  public var selectedHost: String? {
    guard let id = selectedTab else { return nil }
    let url = liveInfo[id]?.url ?? self.find(id)?.url
    return url.flatMap { URL(string: $0)?.host() }
  }
}

// MARK: organizing: Spaces, renaming, folders, drag and drop
extension SidebarState {
  /// Solid "Color" choices for dark Spaces, deep and saturated (ThemeColors keeps them solid). nil = the Default
  /// Space (pale lavender, or near-black in the Mac's Dark mode).
  public static let palette: [(name: String, color: RGB?, dark: Bool)] = [
    ("Default", nil, false),
    ("Navy", RGB(r: 0.043, g: 0.063, b: 0.149), true),
    ("Plum", RGB(r: 0.165, g: 0.059, b: 0.180), true),
    ("Forest", RGB(r: 0.055, g: 0.165, b: 0.110), true),
    ("Wine", RGB(r: 0.227, g: 0.047, b: 0.090), true),
    ("Espresso", RGB(r: 0.169, g: 0.106, b: 0.055), true),
    ("Charcoal", RGB(r: 0.122, g: 0.125, b: 0.141), true),
    ("Black", RGB(r: 0, g: 0, b: 0), true),
  ]
  /// "Icon" choices (Arc's own names first, then SF Symbols); nil = Arc's small dot.
  public static let icons: [String?] = ["planet", "triangle", "grid", "book", "star.fill", "heart.fill", "bolt.fill", "briefcase.fill", "house.fill", nil]

  /// The "+" at the bottom: a new empty Space, selected.
  /// A fresh start for someone without Arc: one empty "Home" Space.
  public static func empty() -> SidebarState {
    SidebarState(layout: ArcLayout(favoritesByProfile: [:], spaces: [Space(id: UUID().uuidString, title: "Home", icon: nil, color: nil,
                                                                          dark: false, profile: "Default", pinned: [], today: [])], rules: []))
  }

  /// Settings › Advanced › Import from Arc: adds Arc's Spaces that aren't here yet, its favorites where a profile
  /// has none, and its routes. Nothing already here is replaced. Returns how many Spaces were added.
  @discardableResult public func importArc(_ arc: ArcLayout) -> Int {
    let have = Set(layout.spaces.map(\.id))
    let new = arc.spaces.filter { !have.contains($0.id) }
    layout.spaces += new
    for (k, f) in arc.favoritesByProfile where (layout.favoritesByProfile[k] ?? []).isEmpty { layout.favoritesByProfile[k] = f }
    for r in arc.rules where !layout.rules.contains(r) { layout.rules.append(r) }
    // A profile that had only its untouched starter "Home" and just got Spaces: the starter goes (nothing to lose).
    for p in Set(new.map(\.profile)) {
      let old = layout.spaces.indices.filter { layout.spaces[$0].profile == p && !new.contains(layout.spaces[$0]) }
      if old.count == 1, let i = old.first, case let s = layout.spaces[i],
         s.title == "Home", s.icon == nil, s.color == nil, s.pinned.isEmpty, s.today.isEmpty { deleteSpace(i) }
    }
    return new.count
  }

  @discardableResult public func addSpace(title: String = "New Space") -> Int {
    layout.spaces.append(Space(id: UUID().uuidString, title: title, icon: nil, color: nil, dark: false,
                               profile: space?.profile ?? "Default", pinned: [], today: []))
    spaceIndex = layout.spaces.count - 1
    return spaceIndex
  }

  public func renameSpace(_ i: Int, to title: String) {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if layout.spaces.indices.contains(i), !t.isEmpty { layout.spaces[i].title = t }
  }

  public func setSpaceTheme(_ i: Int, color: RGB?, dark: Bool) {
    guard layout.spaces.indices.contains(i) else { return }
    layout.spaces[i].color = color; layout.spaces[i].dark = dark
  }

  public func setSpaceIcon(_ i: Int, _ icon: String?) {
    if layout.spaces.indices.contains(i) { layout.spaces[i].icon = icon }
  }

  /// Deleting a Space never deletes tabs: every tab in it goes to the Archive (Cmd+Shift+T brings them
  /// back into the current Space). The last Space can't be deleted.
  public func deleteSpace(_ i: Int) {
    guard layout.spaces.indices.contains(i),
          layout.spaces.filter({ $0.profile == layout.spaces[i].profile }).count > 1 else { return }
    let profile = layout.spaces[i].profile, currentID = space?.id
    removeSpaces([i])
    // Stay on the same Space; if it was the one deleted, go to its neighbour in the same profile.
    if let id = currentID, let k = layout.spaces.firstIndex(where: { $0.id == id }) { spaceIndex = k }
    else {
      let same = layout.spaces.indices.filter { layout.spaces[$0].profile == profile }
      spaceIndex = same.last(where: { $0 < i }) ?? same.first ?? 0
    }
    if let sel = selectedTab, find(sel) == nil { selectedTab = nil }
  }

  /// Settings › Profiles › Delete All Spaces…: every Space of a profile goes (tabs to the Archive, like deleteSpace),
  /// and the profile is left with one empty Home where its first Space was. Any profile, showing or not.
  public func deleteAllSpaces(ofProfile key: String) {
    let doomed = Set(layout.spaces.indices.filter { layout.spaces[$0].profile == key })
    guard let first = doomed.min() else { return }
    let showing = currentProfile == key, currentID = space?.id
    // The new Home goes first, so the archived tabs can point at it.
    layout.spaces.insert(Space(id: UUID().uuidString, title: "Home", icon: nil, color: nil, dark: false, profile: key, pinned: [], today: []), at: first)
    archive = archive.map { var c = $0; if c.spaceIndex >= first { c.spaceIndex += 1 }; return c }
    removeSpaces(Set(doomed.map { $0 + 1 }), restoreInto: first)
    if showing { spaceIndex = first } else if let id = currentID, let k = layout.spaces.firstIndex(where: { $0.id == id }) { spaceIndex = k }
    if let sel = selectedTab, find(sel) == nil { selectedTab = nil }
  }

  /// Removes these Spaces (indices into layout.spaces). Their tabs go to the Archive, to be restored into Space
  /// `restoreInto` (counted after the removal, so below every removed one); archive entries follow the shifted Space
  /// numbers. Callers pick the Space to show afterwards.
  func removeSpaces(_ doomed: Set<Int>, restoreInto home: Int = 0) {
    let gone = doomed.sorted().flatMap { CommandSearch.flat(layout.spaces[$0].pinned + layout.spaces[$0].today) }
    for t in gone where live.contains(t.id) { live.remove(t.id); liveInfo[t.id] = nil; onCloseLive?(t.id) }
    var kept = archive.map { c -> Closed in
      var c = c // keeps its close time
      if doomed.contains(c.spaceIndex) { return Closed(tab: c.tab, spaceIndex: home, todayBefore: nil, closedAt: c.closedAt) }
      c.spaceIndex -= doomed.filter { $0 < c.spaceIndex }.count
      return c
    }
    kept += gone.map { Closed(tab: $0, spaceIndex: home, todayBefore: nil) }
    layout.spaces = layout.spaces.indices.filter { !doomed.contains($0) }.map { layout.spaces[$0] }
    archive = kept
  }

  /// 1.0.1 dropped Safari. Saved Safari Spaces and Favorites go (their tabs to the Archive, so nothing is lost); a
  /// sidebar left with no Space at all gets an empty Home for the first Chrome profile.
  func dropSafari() {
    let key = "Safari"
    let doomed = Set(layout.spaces.indices.filter { layout.spaces[$0].profile == key })
    let favorites = CommandSearch.flat(layout.favoritesByProfile[key] ?? [])
    guard !doomed.isEmpty || !favorites.isEmpty || layout.profiles?.contains(where: { $0.browser == "safari" }) == true else { return }
    let currentID = space?.id
    removeSpaces(doomed)
    archive += favorites.map { Closed(tab: $0, spaceIndex: 0, todayBefore: nil) }
    layout.favoritesByProfile[key] = nil
    layout.profiles = layout.profiles?.filter { $0.browser != "safari" && $0.key != key }
    if layout.spaces.isEmpty {
      layout.spaces = [Space(id: UUID().uuidString, title: "Home", icon: nil, color: nil, dark: false,
                             profile: profiles.first?.key ?? "Default", pinned: [], today: [])]
    }
    spaceIndex = currentID.flatMap { id in layout.spaces.firstIndex { $0.id == id } } ?? 0
    if let sel = selectedTab, find(sel) == nil { selectedTab = nil }
  }

  /// Rename a tab or folder (anywhere, favorites included).
  public func rename(_ id: String, to title: String) {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    for k in layout.favoritesByProfile.keys { Self.update(id, in: &layout.favoritesByProfile[k]!) { $0.title = t } }
    for i in layout.spaces.indices {
      Self.update(id, in: &layout.spaces[i].pinned) { $0.title = t }
      Self.update(id, in: &layout.spaces[i].today) { $0.title = t }
    }
    if liveInfo[id] != nil { liveInfo[id]?.title = t }
  }

  /// A new folder at the end of the current Space's pinned section.
  @discardableResult public func newFolder(title: String = "New Folder") -> String? {
    guard layout.spaces.indices.contains(spaceIndex) else { return nil }
    let id = UUID().uuidString
    layout.spaces[spaceIndex].pinned.append(Node(id: id, kind: .folder, title: title, url: nil, children: []))
    return id
  }

  /// Deleting a folder keeps its tabs: they take the folder's place.
  public func deleteFolder(_ id: String) {
    func dissolve(_ nodes: inout [Node]) -> Bool {
      if let i = nodes.firstIndex(where: { $0.id == id && $0.kind == .folder }) {
        nodes.replaceSubrange(i...i, with: nodes[i].children); return true
      }
      for j in nodes.indices where dissolve(&nodes[j].children) { return true }
      return false
    }
    for i in layout.spaces.indices where dissolve(&layout.spaces[i].pinned) || dissolve(&layout.spaces[i].today) { break }
  }

  public enum Drop: Equatable, Sendable {
    /// Above another tab or folder (same list).
    case before(String)
    /// Below another tab or folder (same list).
    case after(String)
    /// Inside a folder (at the end).
    case into(String)
    /// Top of a Space's Today list (e.g. dropped on a Space icon or below the divider).
    case todayTop(space: Int)
    /// End of a Space's pinned list.
    case pinnedEnd(space: Int)
    /// Into the favorites (the icons at the top) of the profile that's showing, before this favorite (nil = at the end).
    case favorite(before: String?)
  }

  /// Drag and drop. Never loses a tab: if the target vanished, the tab lands at the top of Today.
  public func move(_ id: String, to drop: Drop) {
    guard let node = find(id), node.kind != .split else { return }
    switch drop {
    case let .before(t), let .after(t), let .into(t): // can't drop a folder into itself or its own contents
      if t == id || Self.contains(node.children, t) || Self.isFavorite(t, layout) { return }
    case let .todayTop(s), let .pinnedEnd(s):
      guard layout.spaces.indices.contains(s) else { return }
    case let .favorite(before):
      guard node.kind == .tab, before != id else { return } // only tabs can be favorites, like Arc
    }
    var spaces = layout.spaces
    var favorites = layout.favoritesByProfile
    var moved: Node?
    for k in favorites.keys where moved == nil { moved = Self.removeAny(id, from: &favorites[k]!) }
    for i in spaces.indices where moved == nil {
      moved = Self.removeAny(id, from: &spaces[i].pinned) ?? Self.removeAny(id, from: &spaces[i].today)
    }
    guard let moved else { return }
    var placed = false
    switch drop {
    case let .favorite(before):
      var list = favorites[currentProfile] ?? []
      list.insert(moved, at: before.flatMap { b in list.firstIndex { $0.id == b } } ?? list.count)
      favorites[currentProfile] = list; placed = true
    case let .before(t), let .after(t):
      let offset = drop == .after(t) ? 1 : 0
      for i in spaces.indices where !placed {
        placed = Self.insert(moved, near: t, offset: offset, in: &spaces[i].pinned) || Self.insert(moved, near: t, offset: offset, in: &spaces[i].today)
      }
    case let .into(f):
      for i in spaces.indices where !placed {
        placed = Self.append(moved, into: f, in: &spaces[i].pinned) || Self.append(moved, into: f, in: &spaces[i].today)
      }
      if placed { collapsed.remove(f) }
    case let .todayTop(s): spaces[s].today.insert(moved, at: 0); placed = true
    case let .pinnedEnd(s): spaces[s].pinned.append(moved); placed = true
    }
    if !placed { spaces[min(spaceIndex, spaces.count - 1)].today.insert(moved, at: 0) }
    layout.favoritesByProfile = favorites
    layout.spaces = spaces
  }

  static func isFavorite(_ id: String, _ l: ArcLayout) -> Bool { l.favoritesByProfile.values.contains { contains($0, id) } }

  /// Like `remove`, but for folders too.
  static func removeAny(_ id: String, from nodes: inout [Node]) -> Node? {
    for i in nodes.indices {
      if nodes[i].id == id { return nodes.remove(at: i) }
      if let found = removeAny(id, from: &nodes[i].children) {
        if nodes[i].kind == .split, nodes[i].children.isEmpty { nodes.remove(at: i) }
        else if nodes[i].kind == .split, nodes[i].children.count == 1 { nodes[i] = nodes[i].children[0] } // a split of one is just a tab
        return found
      }
    }
    return nil
  }

  static func insert(_ node: Node, before target: String, in nodes: inout [Node]) -> Bool {
    insert(node, near: target, offset: 0, in: &nodes)
  }

  /// Puts `node` just above (offset 0) or below (offset 1) `target`. A target inside a split view counts as
  /// the split's row (a split only ever holds the tabs side by side).
  static func insert(_ node: Node, near target: String, offset: Int, in nodes: inout [Node]) -> Bool {
    if let i = nodes.firstIndex(where: { $0.id == target || ($0.kind == .split && $0.children.contains { $0.id == target }) }) {
      nodes.insert(node, at: i + offset); return true
    }
    for i in nodes.indices where nodes[i].kind == .folder && insert(node, near: target, offset: offset, in: &nodes[i].children) { return true }
    return false
  }

  static func append(_ node: Node, into folder: String, in nodes: inout [Node]) -> Bool {
    for i in nodes.indices {
      if nodes[i].id == folder, nodes[i].kind == .folder { nodes[i].children.append(node); return true }
      if append(node, into: folder, in: &nodes[i].children) { return true }
    }
    return false
  }
}

// MARK: Arc's menu actions and split view
extension SidebarState {
  /// The tabs sharing a split view with `id` (in order), or nil if it isn't in one.
  public func splitPeers(of id: String) -> [Node]? {
    func search(_ nodes: [Node]) -> [Node]? {
      for n in nodes {
        if n.kind == .split, n.children.contains(where: { $0.id == id }) { return n.children }
        if let f = search(n.children) { return f }
      }
      return nil
    }
    for s in layout.spaces { if let p = search(s.pinned + s.today) { return p } }
    return nil
  }

  /// "Open in Split View": put `other` beside `id` (Arc allows up to 4 panes).
  public func makeSplit(_ id: String, with other: String, atStart: Bool = false) {
    defer { if splitPeers(of: other) != nil { lastSplit = other } }
    guard id != other, find(id)?.kind == .tab, find(other)?.kind == .tab,
          !Self.isFavorite(id, layout), !Self.isFavorite(other, layout) else { return }
    if let peers = splitPeers(of: id), peers.count >= 4 { return }
    var spaces = layout.spaces
    var moved: Node?
    for i in spaces.indices where moved == nil { moved = Self.removeAny(other, from: &spaces[i].pinned) ?? Self.removeAny(other, from: &spaces[i].today) }
    guard let moved else { return }
    func join(_ nodes: inout [Node]) -> Bool {
      for i in nodes.indices {
        if nodes[i].kind == .split, nodes[i].children.contains(where: { $0.id == id }) {
          nodes[i].children.insert(moved, at: atStart ? 0 : nodes[i].children.count); return true
        }
        if nodes[i].id == id {
          nodes[i] = Node(id: UUID().uuidString, kind: .split, title: "", url: nil, children: atStart ? [moved, nodes[i]] : [nodes[i], moved]); return true
        }
        if join(&nodes[i].children) { return true }
      }
      return false
    }
    var done = false
    for i in spaces.indices where !done { done = join(&spaces[i].pinned) || join(&spaces[i].today) }
    if !done { spaces[min(spaceIndex, spaces.count - 1)].today.insert(moved, at: 0) } // never lose it
    layout.spaces = spaces
  }

  /// Cmd/Ctrl+Z: undo the last split if that was the latest action, else reopen the last closed tab.
  public func undo() {
    // A drag-and-drop change comes back exactly, but only if nothing changed since (so nothing newer is lost).
    if let last = layoutUndo.popLast() {
      if last.after == layout { layout = last.before; onRetile?(); return }
      layoutUndo.removeAll()
    }
    if let id = lastSplit { lastSplit = nil; separate(id); return }
    undoClose()
  }

  /// "Separate Page from Split View": the tab goes right after its split; a split of one becomes a plain tab.
  /// Open panes are re-laid out (the remaining ones share the page, the separated one gets it all).
  public func separate(_ id: String) {
    let peers = splitPeers(of: id) ?? []
    defer { for p in peers where live.contains(p.id) && p.id != id { onActivate?(p) }; if live.contains(id), let n = find(id) { onActivate?(n) } }
    func split(_ nodes: inout [Node]) -> Bool {
      for i in nodes.indices {
        if nodes[i].kind == .split, let k = nodes[i].children.firstIndex(where: { $0.id == id }) {
          let tab = nodes[i].children.remove(at: k)
          nodes.insert(tab, at: i + 1)
          if nodes[i].children.count == 1 { nodes[i] = nodes[i].children[0] }
          return true
        }
        if split(&nodes[i].children) { return true }
      }
      return false
    }
    for i in layout.spaces.indices where split(&layout.spaces[i].pinned) || split(&layout.spaces[i].today) { break }
  }

  /// "Duplicate": a copy right below (new id, not open).
  public func duplicate(_ id: String) {
    guard let n = find(id), !Self.isFavorite(id, layout) else { return }
    func copy(_ n: Node) -> Node { Node(id: UUID().uuidString, kind: n.kind, title: n.title, url: liveInfo[n.id]?.url ?? n.url, children: n.children.map(copy)) }
    let dup = copy(n)
    func after(_ nodes: inout [Node]) -> Bool {
      if let i = nodes.firstIndex(where: { $0.id == id }) { nodes.insert(dup, at: i + 1); return true }
      for i in nodes.indices where after(&nodes[i].children) { return true }
      return false
    }
    for i in layout.spaces.indices where after(&layout.spaces[i].pinned) || after(&layout.spaces[i].today) { break }
  }

  /// "Archive Tabs Below": closes (archives) every Today tab below this one in its Space.
  public func archiveBelow(_ id: String) {
    guard let s = layout.spaces.first(where: { Self.contains($0.today, id) }),
          let i = s.today.firstIndex(where: { $0.id == id || Self.contains($0.children, id) }) else { return }
    for n in s.today.dropFirst(i + 1) { for t in CommandSearch.flat([n]) { closeTab(t.id, fromBrowser: false, pickNext: false) } }
  }

  /// "Edit Pinned Page › Replace Pinned URL with Current".
  public func replacePinnedURL(_ id: String) {
    guard let url = liveInfo[id]?.url else { return }
    for i in layout.spaces.indices { Self.update(id, in: &layout.spaces[i].pinned) { $0.url = url } }
    for k in layout.favoritesByProfile.keys { Self.update(id, in: &layout.favoritesByProfile[k]!) { $0.url = url } }
  }

  /// "New Nested Folder…".
  @discardableResult public func newNestedFolder(in folder: String) -> String {
    let id = UUID().uuidString
    for i in layout.spaces.indices {
      if Self.append(Node(id: id, kind: .folder, title: "New Folder", url: nil, children: []), into: folder, in: &layout.spaces[i].pinned) { break }
    }
    collapsed.remove(folder)
    return id
  }

  /// "Turn "Folder" into Space": a new Space whose pinned tabs are the folder's contents.
  public func turnIntoSpace(_ folder: String) {
    guard let f = find(folder), f.kind == .folder else { return }
    var spaces = layout.spaces
    for i in spaces.indices { _ = Self.removeAny(folder, from: &spaces[i].pinned); _ = Self.removeAny(folder, from: &spaces[i].today) }
    spaces.append(Space(id: UUID().uuidString, title: f.title, icon: nil, color: nil, dark: false,
                        profile: space?.profile ?? "Default", pinned: f.children, today: []))
    layout.spaces = spaces
    spaceIndex = spaces.count - 1
  }

  /// Arc's "Clear" (⇧⌘K): every Today tab of the current Space goes to the Archive (nothing is lost).
  public func clearToday() {
    for n in space?.today ?? [] { for t in CommandSearch.flat([n]) { closeTab(t.id, fromBrowser: false, pickNext: false) } }
  }

  /// Archive › Clear Archive.
  public func clearArchive() { archive.removeAll() }

  /// Next / previous tab in the sidebar (⌥⌘↓ / ⌥⌘↑): favorites, pinned, then Today, like Arc.
  public func selectTab(by delta: Int) {
    let ids = CommandSearch.flat(favorites + (space?.pinned ?? []) + (space?.today ?? [])).filter { $0.kind == .tab }.map(\.id)
    guard !ids.isEmpty else { return }
    let k = selectedTab.flatMap { ids.firstIndex(of: $0) }.map { $0 + delta } ?? (delta > 0 ? 0 : ids.count - 1)
    if ids.indices.contains(k) { activate(ids[k]) }
  }

  /// The tab to show when the browser starts, like Arc: the one last selected in this Space (else the
  /// most recently shown one). Nothing shown yet (a fresh setup): none, Chrome's start window stays a blank new tab.
  public func startupTab() -> String? {
    let ids = CommandSearch.flat(favorites + (space?.pinned ?? []) + (space?.today ?? [])).filter { $0.kind == .tab }.map(\.id)
    if let s = selectedTab, ids.contains(s) { return s }
    return ids.filter { lastActive[$0] != nil }.max { lastActive[$0]! < lastActive[$1]! }
  }

  /// "Remove Favorite": the tab moves to the top of the current Space's Today (nothing is lost).
  public func removeFavorite(_ id: String) {
    var tab: Node?
    for k in layout.favoritesByProfile.keys where tab == nil { tab = Self.removeAny(id, from: &layout.favoritesByProfile[k]!) }
    if let tab, layout.spaces.indices.contains(spaceIndex) { layout.spaces[spaceIndex].today.insert(tab, at: 0) }
  }
}

// MARK: Air Traffic Control (Arc's link routing)
extension SidebarState {
  /// The routing rules, editable in Settings › Links › Air Traffic Control.
  public var rules: [RoutingRule] {
    get { layout.rules }
    set { layout.rules = newValue }
  }

  /// The Space a link should open in: the first rule that matches its address, within the profile that's
  /// showing. nil = no rule matched (it opens in the Space you're in). The query is ignored, so a search
  /// for "dropbox.com" doesn't count as a Dropbox link.
  public func route(_ url: String?) -> Int? {
    guard let url, let target = Self.matchable(url) else { return nil }
    for r in layout.rules {
      let hit = r.hosts.contains { h in
        let h = h.trimmingCharacters(in: .whitespaces).lowercased()
        guard !h.isEmpty else { return false }
        return r.exact == true ? (target == h || target == Self.matchable(h)) : target.contains(h)
      }
      guard hit else { continue }
      guard let id = r.spaceID else { return nil } // "the Space you're in"
      if let i = layout.spaces.firstIndex(where: { $0.id == id }), layout.spaces[i].profile == currentProfile { return i }
    }
    return nil
  }

  /// Host and path, lowercased, without scheme, "www.", query or trailing slash.
  static func matchable(_ url: String) -> String? {
    let full = url.contains("://") ? url : "https://" + url
    guard let c = URLComponents(string: full), var host = c.host?.lowercased() else { return nil }
    if host.hasPrefix("www.") { host.removeFirst(4) }
    var path = c.path.lowercased()
    while path.hasSuffix("/") { path.removeLast() }
    return host + path
  }
}

// MARK: profiles
/// The sidebar keeps a separate set of Spaces per profile, like separate Arc windows: one per Chrome
/// profile (each Chrome profile runs its own copy of the extension). It shows the profile of whichever
/// browser window is in front. A Space's `profile` is its profile's key.
extension SidebarState {
  /// The profile that's showing.
  public var currentProfile: String { space?.profile ?? "Default" }

  /// The Spaces of the profile that's showing (indices into layout.spaces), in order.
  public var visibleSpaces: [Int] { layout.spaces.indices.filter { layout.spaces[$0].profile == currentProfile } }

  /// Every profile, in the order their Spaces appear.
  public var profiles: [Profile] {
    var keys: [String] = []
    for s in layout.spaces where !keys.contains(s.profile) { keys.append(s.profile) }
    for p in layout.profiles ?? [] where !keys.contains(p.key) { keys.append(p.key) }
    return keys.enumerated().map { n, key in
      layout.profiles?.first { $0.key == key } ?? Profile(key: key, name: n == 0 ? "Chrome" : "Chrome \(n + 1)", browser: "chrome")
    }
  }

  func updateProfile(_ key: String, _ change: (inout Profile) -> Void) {
    var all = layout.profiles ?? []
    if !all.contains(where: { $0.key == key }), let p = profiles.first(where: { $0.key == key }) { all.append(p) }
    guard let k = all.firstIndex(where: { $0.key == key }) else { return }
    change(&all[k])
    layout.profiles = all
  }

  public func renameProfile(_ key: String, to name: String) {
    let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if !t.isEmpty { updateProfile(key) { $0.name = t } }
  }

  /// Which Chrome profile folder to start when this profile's Chrome isn't running ("Default", "Profile 1"…).
  public func setChromeFolder(_ key: String, _ folder: String?) { updateProfile(key) { $0.chromeFolder = folder } }

  /// Shows a profile, back on the Space you last used there. A profile without Spaces gets an empty "Home".
  public func showProfile(_ key: String) {
    guard currentProfile != key else { return }
    if let id = space?.id { lastSpace[currentProfile] = id }
    if let id = lastSpace[key], let i = layout.spaces.firstIndex(where: { $0.id == id && $0.profile == key }) {
      spaceIndex = i
    } else if let first = layout.spaces.firstIndex(where: { $0.profile == key }) {
      spaceIndex = first
    } else {
      layout.spaces.append(Space(id: UUID().uuidString, title: "Home", icon: nil, color: nil, dark: false,
                                 profile: key, pinned: [], today: []))
      spaceIndex = layout.spaces.count - 1
    }
    selectedTab = nil
  }

  /// A Chrome profile's extension connected, saying its id. Returns that profile's key. The first Chrome
  /// profile to connect takes the existing Chrome Spaces; any other gets its own (an empty "Home" for now).
  @discardableResult public func chromeConnected(_ extensionID: String) -> String {
    if let p = profiles.first(where: { $0.extensionID == extensionID }) { return p.key }
    if let free = profiles.first(where: { $0.browser == "chrome" && $0.extensionID == nil }) {
      updateProfile(free.key) { $0.extensionID = extensionID }
      return free.key
    }
    let key = "chrome-" + extensionID
    let n = profiles.filter { $0.browser == "chrome" }.count + 1
    var all = layout.profiles ?? []
    all.append(Profile(key: key, name: "Chrome \(n)", browser: "chrome", extensionID: extensionID))
    layout.profiles = all
    layout.spaces.append(Space(id: UUID().uuidString, title: "Home", icon: nil, color: nil, dark: false, profile: key, pinned: [], today: []))
    return key
  }

  /// "This sidebar profile is that Chrome profile": bind it to the extension id seen in that Chrome profile.
  /// If another sidebar profile had that Chrome profile, the two swap (so nothing ends up with two).
  public func linkChrome(_ key: String, toExtension id: String) {
    let old = profiles.first { $0.key == key }?.extensionID
    if let other = profiles.first(where: { $0.extensionID == id && $0.key != key }) {
      updateProfile(other.key) { $0.extensionID = old }
    }
    updateProfile(key) { $0.extensionID = id }
  }

  /// The Chrome profile (extension id) a tab belongs to; nil before any Chrome connected.
  public func extensionID(of id: String) -> String? {
    let key = spaceIndex(containing: id).map { layout.spaces[$0].profile } ?? currentProfile
    return profiles.first { $0.key == key }?.extensionID
  }

  /// The Chrome profile key bound to an extension id.
  public func profileKey(forExtension id: String) -> String? { profiles.first { $0.extensionID == id }?.key }

  /// "Set Profile": move a Space (with its tabs) to another profile of the same browser, and show it there.
  /// Its open windows belong to the old profile's browser, so they close; the tabs stay and reopen on click.
  public func setSpaceProfile(_ i: Int, _ key: String) {
    guard layout.spaces.indices.contains(i), layout.spaces[i].profile != key else { return }
    for t in CommandSearch.flat(layout.spaces[i].pinned + layout.spaces[i].today) where live.contains(t.id) {
      live.remove(t.id); liveInfo[t.id] = nil; onCloseLive?(t.id)
    }
    layout.spaces[i].profile = key
    spaceIndex = i
  }

  /// Bottom-bar clicks and Space menus use the real index.
  public func select(spaceAt i: Int) {
    if layout.spaces.indices.contains(i) { spaceIndex = i }
  }

  /// A Space by index, or nil if it's gone (views can outlive a deleted Space by a frame).
  public func space(at i: Int) -> Space? { layout.spaces.indices.contains(i) ? layout.spaces[i] : nil }

  /// The Space a swipe is pulling in: content moved left (negative) shows the next one, right the previous.
  public func swipeNeighbour(_ offset: CGFloat) -> Int? {
    let v = visibleSpaces
    guard offset != 0, let k = v.firstIndex(of: spaceIndex), v.indices.contains(k + (offset < 0 ? 1 : -1)) else { return nil }
    return v[k + (offset < 0 ? 1 : -1)]
  }

  /// A two-finger swipe let go past the point of no return: +1 = fingers to the left (the next Space), -1 = to the
  /// right. Like Arc, past the last Space waits the New Space page and before the first one the Library; in the
  /// Library, swiping on (+1) comes back to the Spaces, exactly like its back button.
  public func swipeLanded(_ next: Int) {
    if libraryOpen { if next > 0 { libraryOpen = false }; return }
    if switchSpace(by: next) { return }
    if next > 0 { drafting = true } else { libraryOpen = true }
  }

  /// The next (+1) or previous (-1) Space in this profile: two-finger swipe, ⌥⌘→ / ⌥⌘←. Doesn't wrap, like Arc.
  @discardableResult public func switchSpace(by delta: Int) -> Bool {
    let v = visibleSpaces
    guard let k = v.firstIndex(of: spaceIndex), v.indices.contains(k + delta) else { return false }
    spaceIndex = v[k + delta]
    return true
  }
}

// MARK: Library › Spaces
extension SidebarState {
  /// Library › Spaces: drag a column's ✥ handle to reorder Spaces. Everything that points at a Space by
  /// number (the current Space, archived tabs) follows it.
  public func moveSpace(_ from: Int, to: Int) {
    guard layout.spaces.indices.contains(from), layout.spaces.indices.contains(to), from != to else { return }
    var order = Array(layout.spaces.indices)
    order.insert(order.remove(at: from), at: to)
    var newIndex = [Int](repeating: 0, count: order.count)
    for (pos, old) in order.enumerated() { newIndex[old] = pos }
    let old = layout.spaces, current = spaceIndex
    archive = archive.map { var c = $0; if old.indices.contains(c.spaceIndex) { c.spaceIndex = newIndex[c.spaceIndex] }; return c }
    layout.spaces = order.map { old[$0] }
    spaceIndex = newIndex[current]
  }
}

// MARK: drag and drop
extension SidebarState {
  public func beginDrag(_ id: String) { dragging = id; onDragStart?(id) }

  /// Runs a layout change so Cmd/Ctrl+Z can take it back.
  public func undoable(_ change: () -> Void) {
    let before = layout
    change()
    if layout != before { layoutUndo.append((before, layout)); if layoutUndo.count > 30 { layoutUndo.removeFirst() } }
  }

  /// Can `dragged` be merged with `target` into a split view (side by side)? Tabs only, up to 4 panes.
  public func canMerge(_ dragged: String, into target: String) -> Bool {
    guard dragged != target, find(dragged)?.kind == .tab, !Self.isFavorite(dragged, layout),
          let t = find(target), t.kind == .tab || t.kind == .split else { return false }
    let anchor = t.kind == .split ? t.children.first?.id ?? target : target
    if splitPeers(of: anchor)?.contains(where: { $0.id == dragged }) == true { return false }
    return (splitPeers(of: anchor)?.count ?? 1) < 4
  }

  /// Arc's merge: drop a tab on the middle of another to put them side by side, and show it right away.
  public func merge(_ dragged: String, into target: String) {
    guard canMerge(dragged, into: target), let t = find(target) else { return }
    let anchor = t.kind == .split ? t.children.first?.id ?? target : target
    undoable { makeSplit(anchor, with: dragged) }
    activate(dragged)
  }
}

// MARK: - Setting up profiles

extension SidebarState {
  /// The Chrome profiles picked in the welcome become sidebar profiles named like Chrome's (key = Chrome's folder,
  /// so a later connection lands on the right one). An empty starter Space follows the first pick.
  public func setUpChromeProfiles(_ picked: [(folder: String, name: String)]) {
    for p in picked {
      let key = profileKey(forChromeFolder: p.folder) // a profile already bound to this folder keeps its key and name
      if !profiles.contains(where: { $0.key == key }) {
        layout.profiles = (layout.profiles ?? []) + [Profile(key: key, name: p.name, browser: "chrome", chromeFolder: p.folder)]
      } else {
        updateProfile(key) { $0.chromeFolder = p.folder }
        nameLikeChrome(key, p.name)
      }
    }
    // The empty "Home" every fresh start has belongs to "Default": hand it to the first pick if Default wasn't picked
    // (only while that "Default" isn't bound to a Chrome profile of its own).
    let starter = profiles.first { $0.key == "Default" }
    if let first = picked.first.map({ profileKey(forChromeFolder: $0.folder) }), !picked.contains(where: { $0.folder == "Default" }),
       starter?.extensionID == nil, starter?.chromeFolder == nil {
      for i in layout.spaces.indices where layout.spaces[i].profile == "Default" && layout.spaces[i].pinned.isEmpty && layout.spaces[i].today.isEmpty {
        layout.spaces[i].profile = first
      }
      if (layout.favoritesByProfile["Default"] ?? []).isEmpty { layout.favoritesByProfile["Default"] = nil }
      layout.profiles = layout.profiles?.filter { $0.key != "Default" || layout.spaces.contains { $0.profile == "Default" } }
    }
  }

  /// A profile still called by our placeholder ("Chrome", "Chrome 2": nobody named it) takes its Chrome profile's name.
  func nameLikeChrome(_ key: String, _ name: String?) {
    guard let name, !name.isEmpty, let p = profiles.first(where: { $0.key == key }), p.name != name,
          p.name.wholeMatch(of: /Chrome( \d+)?/) != nil else { return }
    updateProfile(key) { $0.name = name }
  }

  /// The sidebar profile for a Chrome profile folder: the one bound to it (whatever its key), else the folder itself.
  public func profileKey(forChromeFolder folder: String) -> String {
    profiles.first { $0.browser == "chrome" && $0.chromeFolder == folder }?.key ?? folder
  }

  /// Remembers which Chrome folder each bound profile is (ChromeProfileMap), before it even connects. Profiles from
  /// before folders were known are keyed by their extension's random id; once their folder is recorded, a later
  /// swap to another copy of the extension (development build → store, a new random id) lands on the same profile.
  public func recordChromeFolders(_ map: [String: String]) {
    for p in profiles where p.browser == "chrome" {
      if let id = p.extensionID, let f = map[id], p.chromeFolder != f { setChromeFolder(p.key, f) }
    }
  }

  /// A Chrome profile's extension connected. `folder` (from ChromeProfileMap) says which Chrome profile it is, so
  /// it joins the sidebar profile made for that folder, never just the first free one (that older guess, used when
  /// the folder is unknown, could hand one profile's Spaces to another).
  @discardableResult public func chromeConnected(_ extensionID: String, folder: String?, name: String? = nil) -> String {
    guard let folder else { return chromeConnected(extensionID) }
    if let p = profiles.first(where: { $0.extensionID == extensionID }) {
      if p.chromeFolder == nil { setChromeFolder(p.key, folder) }
      nameLikeChrome(p.key, name)
      return p.key
    }
    // Made for this folder: by the welcome (key = folder), or linked before.
    if let p = profiles.first(where: { $0.browser == "chrome" && ($0.chromeFolder == folder || ($0.key == folder && $0.chromeFolder == nil)) }) {
      linkChrome(p.key, toExtension: extensionID)
      setChromeFolder(p.key, folder)
      nameLikeChrome(p.key, name)
      return p.key
    }
    // A Chrome profile seen for the first time: its own sidebar profile (and an empty Home), named like Chrome's.
    let key = profiles.contains { $0.key == folder } ? "chrome-" + extensionID : folder
    layout.profiles = (layout.profiles ?? []) + [Profile(key: key, name: name ?? folder, browser: "chrome", extensionID: extensionID, chromeFolder: folder)]
    layout.spaces.append(Space(id: UUID().uuidString, title: "Home", icon: nil, color: nil, dark: false, profile: key, pinned: [], today: []))
    return key
  }

  /// The welcome's Import from Arc: adds what the plan picked. Returns how many Spaces were added.
  @discardableResult public func importArc(_ plan: ArcImportPlan) -> Int { importArc(plan.result) }
}
