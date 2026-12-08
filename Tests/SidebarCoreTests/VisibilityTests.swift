import Foundation
import Testing
@testable import SidebarCore

@Suite struct VisibilityTests {
  @Test func withBrowserModeShowsOnlyWhileTheBrowserIsInFront() {
    var v = Visibility()
    #expect(v.shown && v.docked)
    v.browserInFront = false
    #expect(!v.shown)
  }

  @Test func alwaysModeIgnoresWhichAppIsInFront() {
    var v = Visibility(); v.mode = .always; v.browserInFront = false
    #expect(v.shown && v.docked)
  }

  @Test func manualHideWinsOverAutoShow() {
    var v = Visibility(); v.mode = .always
    v.toggle()
    #expect(!v.shown)
    v.browserInFront = true
    #expect(!v.shown) // coming back to the browser doesn't undo the user's choice
    v.toggle()
    #expect(v.shown)
  }

  @Test func closingStaysClosedUntilReopened() {
    var v = Visibility()
    v.close()
    #expect(!v.shown && v.pageFullWidth)
    v.edgeReveal = true; v.browserInFront = true
    #expect(!v.shown) // no edge reveal, no auto-show while closed
    v.reopen()
    #expect(v.shown && v.docked && !v.pageFullWidth)
  }

  @Test func cmdSReopensAClosedSidebar() {
    var v = Visibility(); v.close(); v.toggle()
    #expect(v.shown && !v.closed && !v.manuallyHidden)
  }

  @Test func switchingAppsDoesNotWidenThePage() {
    var v = Visibility(); v.browserInFront = false
    #expect(!v.shown && !v.pageFullWidth)
  }

  @Test func edgeRevealFloatsWithoutDocking() {
    var v = Visibility(); v.toggle()
    v.edgeReveal = true
    #expect(v.shown && !v.docked) // page stays full width; the sidebar floats over it
    v.toggle()
    #expect(!v.edgeReveal && v.docked)
  }
}

@Suite struct EdgeTriggerTests {
  let t0 = Date(timeIntervalSince1970: 1_000)
  func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

  @Test func needsAShortDwellAtTheEdge() {
    var e = EdgeTrigger(width: 257)
    let r1 = e.update(mouseX: 0, edgeX: 0, now: at(0))
    let r2 = e.update(mouseX: 0, edgeX: 0, now: at(0.1))
    let r3 = e.update(mouseX: 0, edgeX: 0, now: at(0.16))
    #expect(!r1 && !r2 && r3)
  }

  @Test func passingTheEdgeQuicklyDoesNotReveal() {
    var e = EdgeTrigger(width: 257)
    _ = e.update(mouseX: 0, edgeX: 0, now: at(0))
    _ = e.update(mouseX: 300, edgeX: 0, now: at(0.05))
    let r = e.update(mouseX: 0, edgeX: 0, now: at(0.1))
    #expect(!r)
  }

  @Test func staysOpenUntilTheMouseIsWellPastTheSidebar() {
    var e = EdgeTrigger(width: 257)
    _ = e.update(mouseX: 0, edgeX: 0, now: at(0)); _ = e.update(mouseX: 0, edgeX: 0, now: at(0.2))
    let nearEdge = e.update(mouseX: 280, edgeX: 0, now: at(0.3)) // just past the sidebar: stays (no flicker)
    let away = e.update(mouseX: 320, edgeX: 0, now: at(0.4))     // clearly away: hides
    #expect(nearEdge && !away)
  }

  /// Retest 2026-12-06 #4: the monitor's left edge touching the MacBook's right edge. The edge band is easy to hold,
  /// and a mouse on the MacBook never reveals the monitor's sidebar (it used to appear "on its own").
  @Test func onlyThePagesOwnDisplayCountsAndTheEdgeIsABand() {
    let monitor = CGRect(x: 1512, y: -98, width: 1920, height: 1080), page = CGRect(x: 1773, y: -98, width: 1659, height: 1050)
    let edgeX = page.minX - 257 - 4 // 1512: the hidden sidebar's left edge = the monitor's left edge
    let x = { (p: CGPoint) in EdgeTrigger.mouseX(p, edgeX: edgeX, page: page, screen: monitor) }
    #expect(x(CGPoint(x: 1512, y: 400)) == edgeX && x(CGPoint(x: 1517, y: 400)) == edgeX) // anywhere in the band
    #expect(x(CGPoint(x: 1530, y: 400)) == 1530)                                           // on the page
    #expect(x(CGPoint(x: 1510, y: 400)) > 10_000 && x(CGPoint(x: 1300, y: 400)) > 10_000)  // on the MacBook
    var e = EdgeTrigger(width: 257)
    _ = e.update(mouseX: x(CGPoint(x: 1511.5, y: 400)), edgeX: edgeX, now: at(0))
    let resting = e.update(mouseX: x(CGPoint(x: 1511.5, y: 400)), edgeX: edgeX, now: at(0.3)) // on the MacBook side
    _ = e.update(mouseX: x(CGPoint(x: 1514, y: 400)), edgeX: edgeX, now: at(0.4))
    let held = e.update(mouseX: x(CGPoint(x: 1516, y: 400)), edgeX: edgeX, now: at(0.6))    // held in the band: revealed
    let over = e.update(mouseX: x(CGPoint(x: 1700, y: 400)), edgeX: edgeX, now: at(0.7))    // over the sidebar: stays
    #expect(!resting && held && over)
  }

  /// Edge reveal on any layout (AppKit frames, main first): an ultrawide above, 4K right, small left, a
  /// MacBook below, portrait, three displays. On every other display, with the page at its left edge or in its middle:
  /// a mouse resting on another display, then jumping straight into the band (no moves in between), reveals the
  /// sidebar after the dwell; the mouse just across the boundary, on the neighbour display, never does.
  @Test(arguments: [
    [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: -955, y: 982, width: 3440, height: 1440)],
    [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: -458, width: 2560, height: 1440)],
    [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: -1280, y: 91, width: 1280, height: 800)],
    [CGRect(x: 0, y: 0, width: 2560, height: 1440), CGRect(x: 524, y: -982, width: 1512, height: 982)],
    [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: -469, width: 1080, height: 1920)],
    [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: -98, width: 1920, height: 1080), CGRect(x: -1280, y: 182, width: 1280, height: 800)],
  ])
  func aDirectJumpIntoTheEdgeRevealsOnAnyLayout(screens: [CGRect]) {
    for s in screens.dropFirst() {
      for page in [SidebarWindows.fullPage(s), SidebarWindows.fit(CGRect(x: s.midX - 300, y: s.minY + 50, width: 600, height: s.height - 100), screens: screens)] {
        let edgeX = page.minX - 257 - 4, mid = page.midY
        let screen = SidebarWindows.screen(of: page, in: screens).map { screens[$0] }
        #expect(screen == s)
        let x = { (p: CGPoint) in EdgeTrigger.mouseX(p, edgeX: edgeX, page: page, screen: screen) }
        var e = EdgeTrigger(width: 257), t = 0.0, revealedAt: Double?
        let tick = { (p: CGPoint) in t += 1.0 / 30; if e.update(mouseX: x(p), edgeX: edgeX, now: self.at(t)), revealedAt == nil { revealedAt = t } }
        for _ in 0..<10 { tick(CGPoint(x: screens[0].midX, y: screens[0].midY)) }   // resting on the main display
        let start = t
        for _ in 0..<12 { tick(CGPoint(x: edgeX + 2, y: mid)) }                     // straight into the band
        #expect(revealedAt.map { $0 - start <= 0.15 + 2.0 / 30 } == true, "screen \(s), page \(page): revealed after \(revealedAt.map { $0 - start } ?? -1) s")
        // Just across the boundary, on a neighbouring display (only where one continues past this edge): never.
        let outside = CGPoint(x: s.minX - 1, y: mid)
        if edgeX <= s.minX + 1, screens.contains(where: { $0 != s && $0.contains(outside) }) {
          var n = EdgeTrigger(width: 257)
          let fired = (1...12).map { n.update(mouseX: x(outside), edgeX: edgeX, now: at(Double($0) / 30)) }.contains(true)
          #expect(!fired, "screen \(s): the neighbour display revealed it")
        }
      }
    }
  }

  @Test func worksOnASecondScreen() {
    var e = EdgeTrigger(width: 257)
    _ = e.update(mouseX: 1512, edgeX: 1512, now: at(0))
    let r = e.update(mouseX: 1512, edgeX: 1512, now: at(0.2))
    #expect(r)
  }
}

@MainActor @Suite struct PinAndNewTabTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  @Test func cmdDPinsATodayTabAndUnpinsItAgain() {
    state.select(spaceAt: 1)
    state.togglePin("f")
    #expect(state.space?.pinned.last?.id == "f" && state.space?.today.isEmpty == true)
    state.togglePin("f")
    #expect(state.space?.today.first?.id == "f" && state.space?.pinned.contains { $0.id == "f" } == false)
  }

  @Test func unpinningFromInsideAFolderWorks() {
    state.togglePin("c") // Docs > Sub > Gamma
    #expect(state.space?.today.first?.id == "c")
    #expect(state.space?.pinned.first?.children[2].children.isEmpty == true)
  }

  @Test func pinningATabFromASplitViewDropsTheEmptiedSplit() {
    state.togglePin("d"); state.togglePin("e")
    #expect(state.space?.today.isEmpty == true)
    #expect(state.space?.pinned.suffix(2).map(\.id) == ["d", "e"])
  }

  @Test func cmdTAddsATabAtTheTopAndOpensIt() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.url ?? "") }
    let id = state.newTab(url: "https://www.google.com/", id: "n1")
    #expect(id == "n1" && state.space?.today.first?.id == "n1" && state.selectedTab == "n1")
    #expect(opened == ["https://www.google.com/"])
  }

  @Test func focusTracking() {
    state.apply(.focused(key: "a")); #expect(state.ourWindowFocused)
    state.apply(.blurred); #expect(!state.ourWindowFocused)
  }
}
