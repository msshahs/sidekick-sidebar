import Foundation

/// Sidebar windows, like Arc's windows: each sidebar is glued to its browser window. A sidebar window is one sidebar
/// plus the page windows it owns, for one profile (a Chrome profile). Its pages share one page frame (the
/// selected page is the one in front) and the sidebar sits just left of it. Screens decide nothing; the windows do.
/// The mouse is never an input. This is the pure part; the app moves the actual windows.
public struct SidebarWindows: Equatable, Sendable, Codable {
  public static let sidebarWidth: CGFloat = 257, gap: CGFloat = 4
  /// How long a page's frame must stay still before a move counts as dropped (the drag ended).
  public static let settle: TimeInterval = 0.3

  public struct Window: Equatable, Sendable, Codable, Identifiable {
    public let id: Int
    /// The profile it shows, fixed for its life: never flips because another profile connected.
    public let profile: String
    /// The page frame, in AppKit screen coordinates. The sidebar is glued to its left edge.
    public var frame: CGRect
  }
  /// What the app has to do after a change.
  public enum Change: Equatable, Sendable {
    /// A new sidebar window for `profile`, its page area at `frame`.
    case opened(id: Int, profile: String, frame: CGRect)
    /// The user is moving the window's front page: the sidebar follows (no page is moved by us).
    case followed(id: Int, frame: CGRect)
    /// After a drop, the page area moved or shrank so the sidebar fits on that screen: place the pages there.
    case fitted(id: Int, frame: CGRect)
    /// A page now belongs to another sidebar window (dropped onto it, or opened there).
    case joined(key: String, id: Int)
    /// A sidebar window went away; its pages moved into `into` (same profile), or were let go if there's none.
    case closed(id: Int, into: Int?)
  }

  public private(set) var windows: [Window] = []
  /// Open page → the sidebar window showing it. A page belongs to exactly one.
  public private(set) var owner: [String: Int] = [:]
  public private(set) var active: Int?
  private var nextID = 1
  /// Frames we placed pages at: the reports that echo them back are ours, not the user's (no ping-pong).
  private var placedAt: [String: CGRect] = [:]
  /// Pages the user is moving: the last frame and when, to tell when the drag ends.
  private var moving: [String: Moving] = [:]
  private struct Moving: Equatable, Sendable, Codable { var frame: CGRect; var at: Date; var start: CGRect }
  /// The sidebar window the user just used (a row, its sidebar, a search, ⌘S) and when.
  private var used: Use?
  private struct Use: Equatable, Sendable, Codable { var id: Int; var at: Date }
  /// For this long after the user uses a sidebar window, browser focus reports about OTHER windows are side effects
  /// (Chrome briefly focuses another of its windows while bringing the asked-for page forward), not the user.
  public static let intent: TimeInterval = 0.8

  public init() {}

  public func window(_ id: Int?) -> Window? { windows.first { $0.id == id } }
  public func windows(of profile: String) -> [Window] { windows.filter { $0.profile == profile } }
  public func pages(of id: Int) -> [String] { owner.filter { $0.value == id }.map(\.key).sorted() }
  /// How many of its pages are open (`live`; nil = all it remembers).
  func count(_ id: Int, _ live: Set<String>?) -> Int { pages(of: id).filter { live?.contains($0) ?? true }.count }

  public mutating func activate(_ id: Int) { if window(id) != nil { active = id } }

  /// The user used this sidebar window (clicked a row or the sidebar, searched, pressed ⌘S).
  public mutating func used(_ id: Int, now: Date) { used = Use(id: id, at: now) }
  /// Whether a browser focus report may make window `id` active and bring its sidebar forward: not another window
  /// right after the user used one (a sidebar only comes forward when ITS page or ITS sidebar is used).
  public func focusMayActivate(_ id: Int, now: Date) -> Bool {
    guard let u = used, u.id != id else { return true }
    return now.timeIntervalSince(u.at) >= Self.intent
  }

  /// A new sidebar window for a profile. `frame` is the page area (already fitted by the caller).
  public mutating func open(profile: String, frame: CGRect) -> Change {
    let id = nextID; nextID += 1
    windows.append(Window(id: id, profile: profile, frame: frame))
    active = id
    return .opened(id: id, profile: profile, frame: frame)
  }

  /// A browser window of `profile` came to the front (a plain Chrome window, Chrome's start window). Its
  /// sidebar window becomes active; a profile without one gets one at once, glued to that window (`frame`).
  /// `live`: the pages open in the browser now (pages remembered from before a restart don't count as its pages).
  public mutating func profileInFront(_ profile: String, frame: CGRect?, screens: [CGRect], live: Set<String>? = nil,
                                      now: Date = .now) -> Change? {
    let mine = windows(of: profile)
    if let any = mine.last {
      // Its window (the one under that browser window, or the one used last) becomes active; no second sidebar for
      // another plain window of a profile that already has one (⌘N makes a second on purpose).
      let w = frame.flatMap { f in mine.filter { Self.overlap($0.frame, f) > 0 }.max { Self.overlap($0.frame, f) < Self.overlap($1.frame, f) } }
        ?? mine.first { $0.id == active } ?? any
      guard focusMayActivate(w.id, now: now) else { return nil } // a side effect of the user using another window
      active = w.id
      // A sidebar window with no pages yet (at launch, or Chrome's start window) glues itself to the window in front.
      if let f = frame, count(w.id, live) == 0, let i = windows.firstIndex(where: { $0.id == w.id }) {
        let fitted = Self.fit(f, screens: screens)
        // Nothing to do only if both the sidebar window AND the browser window are already there: a restored sidebar
        // window often has exactly the frame Chrome's start window fits to, while that window still sits elsewhere.
        guard !(Self.same(windows[i].frame, fitted) && Self.same(f, fitted)) else { return nil }
        windows[i].frame = fitted
        return .fitted(id: w.id, frame: fitted)
      }
      return nil
    }
    let f = Self.fit(frame ?? screens.first.map { Self.fullPage($0) } ?? .zero, screens: screens)
    return open(profile: profile, frame: f)
  }

  /// File › New Window (⌘N): another sidebar window of the same profile, offset like a new browser window.
  public mutating func newWindow(like id: Int, screens: [CGRect]) -> Change? {
    guard let w = window(id) else { return nil }
    return open(profile: w.profile, frame: Self.fit(w.frame.offsetBy(dx: 30, dy: -30), screens: screens))
  }

  /// A page opened (or was clicked) in a sidebar window. Returns the window that showed it before, if another one
  /// did: a page is shown in one place at a time.
  @discardableResult public mutating func show(_ key: String, in id: Int) -> Int? {
    guard window(id) != nil else { return nil }
    let before = owner[key]
    owner[key] = id
    return before == id ? nil : before
  }

  /// The app placed a page at `frame` (Chrome's report of it will be ignored).
  public mutating func placed(_ key: String, at frame: CGRect) { placedAt[key] = frame }

  /// The page's window was closed: nobody owns it any more. If that was its sidebar window's last page and another
  /// sidebar window exists, that one closes too; the last sidebar window always stays.
  /// `live`: the pages open in the browser now (pages remembered from before a restart may be gone).
  @discardableResult public mutating func closed(_ key: String, live: Set<String>? = nil) -> Change? {
    let id = owner[key]
    owner[key] = nil; placedAt[key] = nil; moving[key] = nil
    guard let id, windows.count > 1, count(id, live) == 0 else { return nil }
    return close(id)
  }

  /// The browser reports where a page window is now. Our own placements are ignored; a user's move makes its sidebar
  /// follow live. Whether the move changes anything else is decided when it settles (`settle(now:screens:)`).
  public mutating func pageFrame(_ key: String, _ frame: CGRect, now: Date) -> Change? {
    if let mine = placedAt[key], Self.same(mine, frame) { return nil } // an echo of our own move
    placedAt[key] = nil
    guard let id = owner[key], let i = windows.firstIndex(where: { $0.id == id }) else { return nil }
    moving[key] = Moving(frame: frame, at: now, start: moving[key]?.start ?? windows[i].frame)
    guard !Self.same(windows[i].frame, frame) else { return nil }
    windows[i].frame = frame
    return .followed(id: id, frame: frame)
  }

  /// Drags that ended (no new frame for `settle` seconds):
  /// - dropped onto another sidebar window of the same profile: the page joins it;
  /// - dropped on another screen while its window has other pages: it splits off into a new sidebar window there
  ///   (same profile, that page selected), and the original goes back to where it was with the rest;
  /// - otherwise the whole sidebar window has moved with it: it's fitted so the sidebar has room on that screen.
  public mutating func settle(now: Date, screens: [CGRect], live: Set<String>? = nil) -> [Change] {
    var changes: [Change] = []
    for (key, m) in moving where now.timeIntervalSince(m.at) >= Self.settle {
      moving[key] = nil
      guard let id = owner[key], let w = window(id) else { continue }
      let center = CGPoint(x: m.frame.midX, y: m.frame.midY)
      if let target = windows.first(where: { $0.id != id && $0.profile == w.profile && $0.frame.contains(center) }) {
        owner[key] = target.id
        active = target.id
        changes.append(.joined(key: key, id: target.id))
        if count(id, live) == 0, let c = close(id) { changes.append(c) }
        continue
      }
      let from = Self.screen(of: m.start, in: screens), to = Self.screen(of: m.frame, in: screens)
      if from != to, count(id, live) > 1, let i = windows.firstIndex(where: { $0.id == id }) {
        windows[i].frame = m.start
        changes.append(.followed(id: id, frame: m.start))
        let opened = open(profile: w.profile, frame: Self.fit(m.frame, screens: screens))
        changes.append(opened)
        if case let .opened(new, _, _) = opened { owner[key] = new; changes.append(.joined(key: key, id: new)) }
        continue
      }
      let fitted = Self.fit(m.frame, screens: screens)
      if !Self.same(fitted, m.frame), let i = windows.firstIndex(where: { $0.id == id }) {
        windows[i].frame = fitted
        changes.append(.fitted(id: id, frame: fitted))
      }
    }
    return changes
  }

  /// Moves in progress are forgotten (they were macOS moving pages for a display change, not drags to settle).
  public mutating func dropMoves() { moving.removeAll() }

  /// Displays changed and a window's page area no longer fits: it moves to `frame` (already fitted).
  public mutating func refit(_ id: Int, to frame: CGRect) -> Change? {
    guard let i = windows.firstIndex(where: { $0.id == id }), !Self.same(windows[i].frame, frame) else { return nil }
    windows[i].frame = frame
    return .fitted(id: id, frame: frame)
  }

  /// Close a sidebar window (⇧⌘W, its ×): its pages go to another window of the same profile, else they're let go.
  public mutating func close(_ id: Int) -> Change? {
    guard window(id) != nil else { return nil }
    let into = windows.last(where: { $0.id != id && $0.profile == window(id)?.profile })?.id
    for (k, v) in owner where v == id { if let into { owner[k] = into } else { owner[k] = nil } }
    windows.removeAll { $0.id == id }
    if active == id { active = into ?? windows.last?.id }
    return .closed(id: id, into: into)
  }

  /// Chrome unloaded a profile (the user closed all its windows): its sidebar windows close, except the very last
  /// sidebar window, which stays (there is always a sidebar).
  public mutating func profileGone(_ profile: String) -> [Change] {
    windows(of: profile).compactMap { windows.count > 1 ? close($0.id) : nil }
  }

  /// Rule 7 for windows restored at launch: a profile that isn't in the browser now (`keep` lists those that are) has no
  /// page to glue its sidebar window to. Such a window with no open page closes; the last sidebar window always stays.
  public mutating func dropStale(keep: Set<String>, live: Set<String>?) -> [Change] {
    windows.filter { !keep.contains($0.profile) && count($0.id, live) == 0 }.compactMap { windows.count > 1 ? close($0.id) : nil }
  }

  // MARK: geometry

  /// The page area of a new window on a screen: today's look, the sidebar at the screen's left edge, the page the rest.
  public static func fullPage(_ screen: CGRect) -> CGRect {
    CGRect(x: screen.minX + sidebarWidth + gap, y: screen.minY, width: screen.width - sidebarWidth - gap, height: screen.height)
  }
  /// Where the sidebar goes for a page area: glued to its left edge, same top and height.
  public static func sidebarFrame(for page: CGRect) -> CGRect {
    CGRect(x: page.minX - gap - sidebarWidth, y: page.minY, width: sidebarWidth, height: page.height)
  }
  /// A page area that leaves room for its sidebar on the screen showing most of it (its visible frame): slid right
  /// if the sidebar wouldn't fit on the left, shrunk if it then runs off the right (a maximised page), kept within
  /// the screen's height.
  public static func fit(_ page: CGRect, screens: [CGRect]) -> CGRect {
    guard let s = screens.max(by: { overlap($0, page) < overlap($1, page) }), overlap(s, page) > 0 || screens.count == 1 else {
      return screens.first.map(fullPage) ?? page
    }
    var f = page
    let left = s.minX + sidebarWidth + gap
    if f.minX < left { f.origin.x = left }
    if f.maxX > s.maxX { f.size.width = max(320, s.maxX - f.minX) }
    if f.height > s.height { f.size.height = s.height }
    if f.minY < s.minY { f.origin.y = s.minY }
    if f.maxY > s.maxY { f.origin.y = s.maxY - f.height }
    return f
  }

  /// The screen showing most of a frame (its index), if any.
  public static func screen(of f: CGRect, in screens: [CGRect]) -> Int? {
    let best = screens.indices.max { overlap(screens[$0], f) < overlap(screens[$1], f) }
    return best.flatMap { overlap(screens[$0], f) > 0 ? $0 : nil }
  }

  static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat { let i = a.intersection(b); return i.isNull ? 0 : i.width * i.height }
  /// Chrome rounds frames to whole points: within 2 points is the same frame.
  static func same(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
  }
}
