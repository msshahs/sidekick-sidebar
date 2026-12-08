import Foundation
import Testing
@testable import SidebarCore

/// Sidebar windows glued to their browser windows, on made-up screens: a MacBook (main) and a 1080p monitor above-left
/// of it (negative x), as in a real two-screen setup. AppKit coordinates (y up).
@Suite struct SidebarWindowsTests {
  let mac = CGRect(x: 0, y: 0, width: 1512, height: 957)        // visible frames
  let monitor = CGRect(x: -955, y: 982, width: 1920, height: 1055)
  var screens: [CGRect] { [mac, monitor] }
  let t0 = Date(timeIntervalSince1970: 1_000_000)

  @Test func eachProfileGetsItsOwnSidebarAtOnce_evenForAPlainNewTabWindow() {
    var s = SidebarWindows()
    let a = CGRect(x: 300, y: 50, width: 1100, height: 800)
    #expect(s.profileInFront("A", frame: a, screens: screens) == .opened(id: 1, profile: "A", frame: a))
    // Profile B's plain New Tab window on the monitor, at its left edge: its own sidebar window, fitted there.
    let b = CGRect(x: -955, y: 1000, width: 1200, height: 900)
    let opened = s.profileInFront("B", frame: b, screens: screens)
    #expect(opened == .opened(id: 2, profile: "B", frame: CGRect(x: -955 + 261, y: 1000, width: 1200, height: 900)))
    #expect(s.windows.map(\.profile) == ["A", "B"] && s.active == 2)
    // A's window again: A's sidebar window is active; nothing new, nothing flips.
    #expect(s.profileInFront("A", frame: a, screens: screens) == nil && s.active == 1)
    // A second plain window of A doesn't make another (⌘N does).
    s.show("p", in: 1)
    #expect(s.profileInFront("A", frame: CGRect(x: 200, y: 100, width: 600, height: 500), screens: screens) == nil && s.windows.count == 2)
    #expect(s.windows.first { $0.id == 1 }?.profile == "A" && s.windows.first { $0.id == 2 }?.profile == "B") // profiles fixed
  }

  @Test func anEmptySidebarWindowGluesToItsProfilesWindowInFront() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: SidebarWindows.fullPage(mac)) // at launch, no pages yet
    let there = CGRect(x: -600, y: 1100, width: 1000, height: 700)
    #expect(s.profileInFront("A", frame: there, screens: screens) == .fitted(id: 1, frame: there))
    s.show("p", in: 1)
    #expect(s.profileInFront("A", frame: CGRect(x: 400, y: 100, width: 800, height: 600), screens: screens) == nil) // has pages: stays
    #expect(s.window(1)?.frame == there)
  }

  /// Owner 2026-12-07: the app restarted with its sidebar window remembered at exactly the frame Chrome's start window
  /// fits to (same size as last time), but the start window itself opened at the screen's left edge, under the sidebar.
  /// It must still be fitted (the "fit" moves the browser window), not skipped because the model already matches.
  @Test func aRestoredSidebarWindowStillFitsTheStartWindowThatOpenedElsewhere() {
    var s = SidebarWindows()
    let start = CGRect(x: 0, y: 0, width: 1512, height: 957) // full screen, under where the sidebar goes
    let fitted = SidebarWindows.fit(start, screens: screens)
    _ = s.open(profile: "A", frame: fitted) // restored from last session at that frame
    #expect(s.profileInFront("A", frame: start, screens: screens) == .fitted(id: 1, frame: fitted))
    #expect(s.profileInFront("A", frame: fitted, screens: screens) == nil) // once Chrome's window is there: nothing more
  }

  /// The same, when the restored sidebar window remembers pages from last session that aren't open now (Chrome quit):
  /// it has no open page, so the start window is still its page window.
  @Test func rememberedButClosedPagesDontStopTheStartWindowFitting() {
    var s = SidebarWindows()
    let start = CGRect(x: 0, y: 0, width: 1512, height: 957), fitted = SidebarWindows.fit(start, screens: screens)
    _ = s.open(profile: "A", frame: fitted)
    s.show("old", in: 1) // remembered, not open
    #expect(s.profileInFront("A", frame: start, screens: screens, live: []) == .fitted(id: 1, frame: fitted))
    s.show("p", in: 1)
    #expect(s.profileInFront("A", frame: CGRect(x: 400, y: 100, width: 800, height: 600), screens: screens, live: ["p"]) == nil) // an open page: stays
  }

  /// Owner 2026-12-07: after a restart only profile B came back in Chrome; A's restored sidebar window (no open page)
  /// floated over B's window (Dock click showed it). It goes once B is up; one with an open page, or the last, stays.
  @Test func restoredWindowsOfProfilesNotInChromeGoWhenAnotherIsUp() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: SidebarWindows.fullPage(mac)); s.show("old", in: 1)  // remembered, closed with Chrome
    _ = s.open(profile: "B", frame: SidebarWindows.fullPage(mac))
    _ = s.open(profile: "C", frame: SidebarWindows.fullPage(monitor)); s.show("c", in: 3) // C's page is open
    #expect(s.dropStale(keep: ["B"], live: ["c"]) == [.closed(id: 1, into: nil)])
    #expect(s.windows.map(\.id) == [2, 3])
    #expect(s.dropStale(keep: ["B"], live: []) == [.closed(id: 3, into: nil)])
    #expect(s.dropStale(keep: [], live: []) == []) // the last one stays
  }

  /// Retest 2026-12-06 #1: every click in sidebar 2 made window 1 active for a moment (Chrome briefly focuses another
  /// of its windows while bringing the clicked page forward), and window 1's sidebar rose over another app.
  @Test func afterTheUserUsesOneWindowFocusReportsAboutAnotherDoNotActivateIt() {
    var s = SidebarWindows()
    _ = s.profileInFront("A", frame: CGRect(x: 300, y: 50, width: 900, height: 800), screens: screens, now: t0)
    _ = s.profileInFront("B", frame: CGRect(x: -600, y: 1100, width: 1000, height: 700), screens: screens, now: t0)
    s.show("a", in: 1); s.show("b", in: 2)
    s.used(2, now: t0.addingTimeInterval(1)) // a row clicked in sidebar 2
    let soon = t0.addingTimeInterval(1.05)
    #expect(!s.focusMayActivate(1, now: soon) && s.focusMayActivate(2, now: soon))
    #expect(s.profileInFront("A", frame: CGRect(x: 300, y: 50, width: 900, height: 800), screens: screens, now: soon) == nil && s.active == 2)
    // A moment later it's the user again.
    let later = t0.addingTimeInterval(1.01 + SidebarWindows.intent)
    #expect(s.focusMayActivate(1, now: later))
    #expect(s.profileInFront("A", frame: CGRect(x: 300, y: 50, width: 900, height: 800), screens: screens, now: later) == nil && s.active == 1)
  }

  /// Pages remembered from before a restart that Chrome no longer has open don't count: dragging the one open page
  /// moves its window (no split), and closing it closes the window.
  @Test func pagesNoLongerOpenDontCount() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: CGRect(x: 261, y: 8, width: 1251, height: 949))
    _ = s.open(profile: "B", frame: CGRect(x: -600, y: 1100, width: 1000, height: 700))
    s.show("gone", in: 1); s.show("p", in: 1)
    _ = s.pageFrame("p", CGRect(x: -700, y: 1100, width: 1000, height: 700), now: t0)
    let end = s.settle(now: t0.addingTimeInterval(1), screens: screens, live: ["p"])
    #expect(!end.contains { if case .opened = $0 { return true }; return false } && s.windows.count == 2)
    #expect(s.closed("p", live: []) == .closed(id: 1, into: nil))
  }

  @Test func twoProfilesOnOneScreenAreTwoWindows() {
    var s = SidebarWindows()
    _ = s.profileInFront("A", frame: CGRect(x: 300, y: 50, width: 900, height: 800), screens: screens)
    _ = s.profileInFront("B", frame: CGRect(x: 400, y: 80, width: 900, height: 800), screens: screens)
    #expect(s.windows.count == 2 && s.active == 2)
    _ = s.profileInFront("A", frame: CGRect(x: 300, y: 50, width: 900, height: 800), screens: screens)
    #expect(s.active == 1) // A forward: A's sidebar goes above B's (the app orders it above A's page)
  }

  /// A drag from the MacBook to the monitor, frames every ~30 ms, with echoes of our own placements mixed in.
  @Test func dragAcrossScreensFollowsLiveFitsOnceAndNeverPingPongs() {
    var s = SidebarWindows()
    let start = CGRect(x: 261, y: 8, width: 1251, height: 949)
    _ = s.open(profile: "A", frame: start)
    s.show("p", in: 1) // its only page: the whole sidebar window goes with it
    s.placed("p", at: start)
    var follows = 0, ownerChanges = 0, screenChanges = 0, lastScreen = 0, changes: [SidebarWindows.Change] = []
    for i in 0...40 { // 1.2 s of dragging up and to the left, onto the monitor
      let f = CGRect(x: 261 - Double(i) * 30, y: 8 + Double(i) * 30, width: 1251, height: 949)
      let now = t0.addingTimeInterval(Double(i) * 0.03)
      if case .followed = s.pageFrame("p", f, now: now) { follows += 1 }
      #expect(s.pageFrame("p", start, now: now) != nil || i == 0) // a late echo of our old frame is the user's latest move here
      _ = s.pageFrame("p", f, now: now)
      let screen = f.midY > 982 ? 4 : 1
      if screen != lastScreen { screenChanges += 1; lastScreen = screen }
      for c in s.settle(now: now, screens: screens) { changes.append(c); if case .joined = c { ownerChanges += 1 } }
    }
    #expect(follows > 30) // the sidebar followed live
    #expect(changes.isEmpty) // nothing decided mid-drag
    let end = s.settle(now: t0.addingTimeInterval(2), screens: screens)
    #expect(end.count == 1 && s.owner["p"] == 1 && ownerChanges == 0)
    guard case let .fitted(id, f)? = end.first else { Issue.record("not fitted: \(end)"); return }
    #expect(id == 1 && f.minX >= monitor.minX + 261 && f.maxX <= monitor.maxX && f.maxY <= monitor.maxY) // fits on the monitor
    // Our fitting move's echo is ignored: no follow, no new decision (loop guard).
    s.placed("p", at: f)
    #expect(s.pageFrame("p", f, now: t0.addingTimeInterval(2.1)) == nil)
    #expect(s.settle(now: t0.addingTimeInterval(3), screens: screens).isEmpty)
    #expect(screenChanges <= 3)
  }

  @Test func draggingOnePageOfSeveralToAnotherScreenSplitsItOff() {
    var s = SidebarWindows()
    let start = CGRect(x: 261, y: 8, width: 1251, height: 949)
    _ = s.open(profile: "A", frame: start)
    s.show("p", in: 1); s.show("q", in: 1)
    for i in 0...20 { _ = s.pageFrame("p", CGRect(x: 261 - Double(i) * 50, y: 8 + Double(i) * 60, width: 1251, height: 949), now: t0.addingTimeInterval(Double(i) * 0.03)) }
    let end = s.settle(now: t0.addingTimeInterval(2), screens: screens)
    #expect(end.first == .followed(id: 1, frame: start)) // the original goes back with q
    guard end.count == 3, case let .opened(2, "A", f) = end[1] else { Issue.record("no split: \(end)"); return }
    #expect(end[2] == .joined(key: "p", id: 2) && s.owner["p"] == 2 && s.owner["q"] == 1)
    #expect(f.minX >= monitor.minX + 261 && f.maxY <= monitor.maxY) // fitted beside its own sidebar on the monitor
    #expect(s.active == 2)
  }

  @Test func movingOnTheSameScreenJustFits() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: CGRect(x: 261, y: 8, width: 1000, height: 900))
    s.show("p", in: 1); s.show("q", in: 1)
    _ = s.pageFrame("p", CGRect(x: 100, y: 20, width: 1000, height: 900), now: t0)
    #expect(s.settle(now: t0.addingTimeInterval(1), screens: screens) == [.fitted(id: 1, frame: CGRect(x: 261, y: 20, width: 1000, height: 900))])
  }

  @Test func aMaximisedPageShrinksToLeaveRoomForItsSidebar() {
    let f = SidebarWindows.fit(mac, screens: screens)
    #expect(f == CGRect(x: 261, y: 0, width: 1251, height: 957))
    let onMonitor = SidebarWindows.fit(monitor, screens: screens)
    #expect(onMonitor.minX == -955 + 261 && onMonitor.maxX == monitor.maxX && onMonitor.minY == 982)
    #expect(SidebarWindows.sidebarFrame(for: onMonitor) == CGRect(x: -955, y: 982, width: 257, height: 1055)) // negative origin
  }

  @Test func ourOwnPlacementsAreIgnored() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: CGRect(x: 261, y: 0, width: 1000, height: 900))
    s.show("p", in: 1)
    s.placed("p", at: CGRect(x: 261, y: 0, width: 1000, height: 900))
    #expect(s.pageFrame("p", CGRect(x: 262, y: 1, width: 1000, height: 900), now: t0) == nil)
  }

  @Test func droppedOnAnotherWindowOfTheSameProfileItJoins_andAnEmptyWindowCloses() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: CGRect(x: 261, y: 0, width: 1000, height: 900))
    _ = s.open(profile: "A", frame: CGRect(x: -700, y: 1000, width: 1200, height: 900))
    s.show("p", in: 1)
    _ = s.pageFrame("p", CGRect(x: -500, y: 1100, width: 900, height: 700), now: t0)
    #expect(s.settle(now: t0.addingTimeInterval(1), screens: screens) == [.joined(key: "p", id: 2), .closed(id: 1, into: 2)])
    #expect(s.windows.map(\.id) == [2] && s.owner["p"] == 2)
  }

  @Test func closingMovesPagesToTheProfilesOtherWindowElseLetsThemGo() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: .init(x: 261, y: 0, width: 900, height: 900))
    _ = s.open(profile: "A", frame: .init(x: 300, y: 0, width: 900, height: 900))
    _ = s.open(profile: "B", frame: .init(x: 400, y: 0, width: 900, height: 900))
    s.show("a", in: 2); s.show("b", in: 3)
    #expect(s.close(2) == .closed(id: 2, into: 1) && s.owner["a"] == 1)
    #expect(s.close(3) == .closed(id: 3, into: nil) && s.owner["b"] == nil)
  }

  @Test func closingTheLastPageClosesItsWindowUnlessItIsTheLastOne() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: SidebarWindows.fullPage(mac)); _ = s.open(profile: "A", frame: SidebarWindows.fullPage(monitor))
    s.show("a", in: 1); s.show("b", in: 2); s.show("c", in: 2)
    #expect(s.closed("b") == nil) // c is still there
    #expect(s.closed("c") == .closed(id: 2, into: 1) && s.windows.map(\.id) == [1]) // the monitor's sidebar goes
    #expect(s.closed("a") == nil && s.windows.map(\.id) == [1]) // the last sidebar window stays, with no page
  }

  @Test func whenChromeUnloadsAProfileItsWindowsClose_noLeftovers() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: .init(x: 261, y: 0, width: 900, height: 900))
    _ = s.open(profile: "B", frame: .init(x: -600, y: 1000, width: 900, height: 900))
    _ = s.open(profile: "B", frame: .init(x: -500, y: 1050, width: 900, height: 900))
    #expect(s.profileGone("B").count == 2 && s.windows.map(\.profile) == ["A"] && s.active == 1)
    #expect(s.profileGone("A").isEmpty && s.windows.count == 1) // the very last sidebar window stays
  }

  @Test func aTabIsShownInOnePlaceAtATime() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: .init(x: 261, y: 0, width: 900, height: 900))
    _ = s.open(profile: "A", frame: .init(x: 300, y: 0, width: 900, height: 900))
    s.show("a", in: 1)
    #expect(s.show("a", in: 2) == 1 && s.owner["a"] == 2 && s.show("a", in: 2) == nil)
  }

  @Test func newWindowOfTheSameProfileIsOffsetAndFits() {
    var s = SidebarWindows()
    _ = s.open(profile: "A", frame: .init(x: 261, y: 0, width: 1251, height: 957))
    guard case let .opened(id, profile, f)? = s.newWindow(like: 1, screens: screens) else { Issue.record("no window"); return }
    #expect(id == 2 && profile == "A" && f.minX == 291 && f.maxX <= 1512)
  }
}

@MainActor @Suite struct SharedDataTests {
  func two() throws -> (SidebarState, SidebarState) {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    let one = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
    return (one, SidebarState(data: one.data, spaceIndex: 0))
  }

  @Test func twoSidebarsShareTheDataButNotTheirView() throws {
    let (a, b) = try two()
    a.togglePin("c") // a change in one sidebar…
    #expect(b.layout == a.layout) // …shows in the other at once
    a.select(spaceAt: 1); b.selectedTab = "f"
    #expect(a.spaceIndex == 1 && b.spaceIndex == 0) // each keeps its own Space
    #expect(a.selectedTab == nil && b.selectedTab == "f") // and its own selected tab
    a.apply(.live(key: "f"))
    #expect(b.live.contains("f")) // open windows are shared too
  }

  @Test func losingATabToAnotherSidebarFallsBackToThePreviousOne() throws {
    let (a, _) = try two()
    a.selectedTab = "a"; a.selectedTab = "b"; a.selectedTab = "c"
    a.fallBack(from: "c") { $0 != "b" } // b moved elsewhere too
    #expect(a.selectedTab == "a")
    a.fallBack(from: "a") { _ in false }
    #expect(a.selectedTab == nil)
  }

  @Test func movedEventsCarryTheWindowBounds() {
    let e = BridgeEvent(json: ["type": "moved", "key": "k", "bounds": ["left": -900, "top": -1400, "width": 1200, "height": 800]])
    #expect(e == .moved(key: "k", bounds: CGRect(x: -900, y: -1400, width: 1200, height: 800)))
    #expect(BridgeEvent(json: ["type": "moved", "key": "k"]) == nil)
  }
}
