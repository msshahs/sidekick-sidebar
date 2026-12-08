import Foundation
import Testing
@testable import SidebarCore

/// Which tab shows after the showing tab closes, as Arc does it (docs/RESEARCH-tab-close.md, "Confirmed hands-on").
@MainActor @Suite struct TabCloseTests {
  let state: SidebarState

  static func tab(_ id: String) -> Node { Node(id: id, kind: .tab, title: id, url: "https://\(id.lowercased()).example.com/", children: []) }
  static func space(_ id: String, pinned: [Node] = [], today: [Node]) -> Space {
    Space(id: id, title: id, icon: nil, color: nil, dark: false, profile: "Default", pinned: pinned, today: today)
  }

  /// Space "test": Today T4, T3, T2, T1 (top to bottom), pinned P1, P2 and a folder F (F1, F2); Space "Home": Today A1.
  init() {
    let folder = Node(id: "F", kind: .folder, title: "F", url: nil, children: [Self.tab("F1"), Self.tab("F2")])
    state = SidebarState(layout: ArcLayout(favoritesByProfile: [:], spaces: [
      Self.space("test", pinned: [Self.tab("P1"), Self.tab("P2"), folder], today: ["T4", "T3", "T2", "T1"].map(Self.tab)),
      Self.space("Home", today: [Self.tab("A1")]),
    ], rules: []))
    for id in ["T4", "T3", "T2", "T1", "A1", "P1", "P2", "F1", "F2"] { state.apply(.live(key: id)) }
  }

  func use(_ id: String) {
    if let si = state.spaceIndex(containing: id) { state.select(spaceAt: si) }
    state.activate(id)
  }

  @Test func theTabShownJustBeforeInTheSameSpace() { // hands-on 2
    use("T1"); use("T3")
    state.close("T3")
    #expect(state.selectedTab == "T1" && state.space?.title == "test")
  }

  @Test func previousTabInAnotherSpaceMeansTheNeighbourAbove() { // hands-on 3: not T1, so no per-Space history
    use("T1"); use("A1"); use("T3")
    state.close("T3")
    #expect(state.selectedTab == "T4" && state.space?.title == "test")
  }

  @Test func atTheTopTheNeighbourBelow() { // hands-on 4
    use("A1"); use("T4")
    state.close("T4")
    #expect(state.selectedTab == "T3" && state.space?.title == "test")
  }

  @Test func theLastTabOfASpaceLeavesItEmptyAndStays() { // hands-on 1
    use("T1"); use("A1")
    state.close("A1")
    #expect(state.selectedTab == nil && state.space?.title == "Home" && state.space?.today.isEmpty == true)
  }

  @Test func aSleepingPreviousTabIsSkipped() {
    use("T1"); use("T3")
    state.unload("T1")
    state.close("T3")
    #expect(state.selectedTab == "T4")
  }

  @Test func theChosenTabIsShownInTheBrowser() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    use("T1"); use("T3"); opened = []
    state.close("T3")
    #expect(opened == ["T1"])
  }

  @Test func closingFromChromeAlsoPicksLikeArc() {
    use("T1"); use("A1"); use("T3")
    state.apply(.closed(key: "T3")) // ⌘W inside the page
    #expect(state.selectedTab == "T4" && state.space?.title == "test")
  }

  @Test func chromesOwnFocusJustAfterACloseDoesNotSwitchSpace() { // regression: Chrome focused A1's window next
    var now = Date(timeIntervalSince1970: 1_000)
    state.clock = { now }
    use("A1"); use("T4")
    state.close("T4")
    state.apply(.focused(key: "A1"))
    #expect(state.space?.title == "test" && state.selectedTab == "T3")
    state.apply(.focused(key: "T3")) // the tab we asked Chrome to show
    #expect(state.selectedTab == "T3")
    now += 1 // later, focusing A1 is the user's choice again
    state.apply(.focused(key: "A1"))
    #expect(state.space?.title == "Home" && state.selectedTab == "A1")
  }

  @Test func pinnedAndFolderTabsUseTheirOwnList() { // unverified in Arc: same rule within the pinned list
    use("A1"); use("P2")
    state.close("P2") // unloads only; the row above in pinned
    #expect(state.selectedTab == "P1" && state.find("P2") != nil)
    use("A1"); use("F1")
    state.close("F1") // first in an open folder: the pinned row above it
    #expect(state.selectedTab == "P2")
  }

  @Test func aClosedFolderAboveMeansNothingAnOpenOneIsLookedInto() { // measured by Cra #121; unverified hands-on
    let folder = Node(id: "G", kind: .folder, title: "G", url: nil, children: [Self.tab("G1")])
    let s = SidebarState(layout: ArcLayout(favoritesByProfile: [:], spaces: [Self.space("S", today: [Self.tab("X"), folder, Self.tab("D")])], rules: []))
    for id in ["X", "G1", "D"] { s.apply(.live(key: id)) }
    s.toggleFolder("G") // closed
    s.activate("D"); s.close("D")
    #expect(s.selectedTab == nil)
    // Open folder above: its last tab.
    let o = SidebarState(layout: ArcLayout(favoritesByProfile: [:], spaces: [Self.space("S", today: [folder, Self.tab("E")])], rules: []))
    for id in ["G1", "E"] { o.apply(.live(key: id)) }
    o.activate("E"); o.close("E")
    #expect(o.selectedTab == "G1")
  }

  @Test func splitPaneClosedKeepsTheOtherPane() {
    use("T2")
    state.makeSplit("T2", with: "T1")
    use("A1"); use("T1")
    state.close("T1")
    #expect(state.selectedTab == "T2")
  }

  @Test func bulkClosesLeaveNothingSelectedInsteadOfOpeningEachNext() {
    var opened: [String] = []
    use("T3")
    state.onActivate = { opened.append($0.id) }
    state.clearToday()
    #expect(state.selectedTab == nil && opened.isEmpty && state.space?.title == "test")
  }
}
