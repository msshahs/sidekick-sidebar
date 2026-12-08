import Foundation
import Testing
@testable import SidebarCore

private func fixture(_ name: String) throws -> Data {
  try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)))
}
func flat(_ nodes: [Node]) -> [Node] { nodes.flatMap { $0.kind == .tab ? [$0] : flat($0.children) } }

@Suite struct ArcImportTests {
  let layout: ArcLayout
  init() throws { layout = try ArcImport.parse(sidebar: fixture("synthetic_StorableSidebar.json"), routing: fixture("routing.json")) }

  @Test func readsSpacesInOrderWithProfilesAndIcons() {
    #expect(layout.spaces.map(\.title) == ["Work", "Personal"])
    #expect(layout.spaces.map(\.profile) == ["Default", "Profile 2"])
    #expect(layout.spaces.map(\.icon) == ["grid", "book"])
  }

  @Test func followsChildrenIdsOrderAndNestsFolders() throws {
    let docs = try #require(layout.spaces[0].pinned.first)
    #expect(docs.kind == .folder && docs.title == "Docs")
    #expect(docs.children.map(\.title) == ["Beta", "Alpha", "Sub"])
    #expect(docs.children[2].children.map(\.title) == ["Gamma"])
  }

  @Test func usesSavedTitleWhenTitleMissing() {
    #expect(layout.spaces[0].pinned[0].children[0].title == "Beta")
  }

  @Test func keepsSplitViewsAndSkipsUnknownItems() {
    let today = layout.spaces[0].today
    #expect(today.map(\.kind) == [.split])
    #expect(today[0].children.map(\.title) == ["Left", "Right"])
  }

  @Test func favoritesArePerProfile() {
    #expect(layout.favoritesByProfile["Default"]?.map(\.title) == ["Mail", "Calendar"]) // container childrenIds order, not file order
    #expect(layout.favoritesByProfile["Profile 2"]?.map(\.title) == ["Music"])
  }

  @Test func readsThemeAndClampsExtendedSRGB() throws {
    let c = try #require(layout.spaces[0].color)
    #expect(c.r == 0 && abs(c.b - 0.26) < 0.001)
    #expect(layout.spaces[0].dark && !layout.spaces[1].dark && layout.spaces[1].color == nil)
  }

  @Test func readsRoutingRules() {
    #expect(layout.rules == [RoutingRule(hosts: ["docs.google.com"], toSpace: true)])
  }

  @Test func faviconFileIsMD5OfItemID() {
    #expect(ArcImport.faviconFile(for: "abc", in: URL(filePath: "/x")).path == "/x/SidebarItemsFaviconCache/900150983cd24fb0d6963f7d28e17f72")
  }

  @Test func rejectsNonJSON() {
    #expect(throws: (any Error).self) { try ArcImport.parse(sidebar: Data("nope".utf8), routing: nil) }
  }
}

@MainActor @Suite struct SidebarStateTests {
  let state: SidebarState
  init() throws { state = SidebarState(layout: try ArcImport.parse(sidebar: fixture("synthetic_StorableSidebar.json"), routing: nil)) }

  @Test func ctrlNumberSwitchesSpacesAndIgnoresMissingOnes() {
    // Each profile is its own set of Spaces: Ctrl+number counts within the profile that's showing.
    state.switchTo(number: 2); #expect(state.space?.title == "Work") // "Personal" is in another profile
    state.select(spaceAt: 1); #expect(state.space?.title == "Personal")
    state.switchTo(number: 9); #expect(state.space?.title == "Personal")
    state.switchTo(number: 0); #expect(state.space?.title == "Personal")
    state.switchTo(number: 1); #expect(state.space?.title == "Personal")
  }

  @Test func favoritesFollowTheSpacesProfile() {
    #expect(state.favorites.map(\.title) == ["Mail", "Calendar"])
    state.select(spaceAt: 1)
    #expect(state.favorites.map(\.title) == ["Music"])
  }

  @Test func addressPillShowsHostOfSelectedTab() {
    #expect(state.selectedHost == nil)
    state.selectedTab = "c"
    #expect(state.selectedHost == "gamma.example.com")
  }

  @Test func cmdNumberSelectsFavoritesInOrder() {
    state.selectFavorite(number: 2); #expect(state.selectedTab == "fav1")
    state.selectFavorite(number: 5); #expect(state.selectedTab == "fav1")
    state.selectFavorite(number: 1); #expect(state.selectedTab == "fav3")
  }

  @Test func closingATodayTabArchivesItAndCmdZBringsItBack() {
    state.select(spaceAt: 1)
    state.selectedTab = "f"
    state.close("f")
    #expect(state.space?.today.isEmpty == true && state.selectedTab == nil)
    #expect(state.archive.map(\.tab.title) == ["Recipes"])
    state.select(spaceAt: 0)
    state.undoClose()
    #expect(state.space?.title == "Personal" && state.space?.today.map(\.title) == ["Recipes"])
    #expect(state.selectedTab == "f" && state.archive.isEmpty)
  }

  @Test func closingTabsInsideASplitKeepsTheRest() {
    state.close("d")
    #expect(state.space?.today.first?.children.map(\.title) == ["Right"])
    state.close("e") // last tab in the split: the split goes too
    #expect(state.space?.today.isEmpty == true)
    state.undoClose(); state.undoClose()
    #expect(state.space?.today.map(\.title) == ["Left", "Right"]) // both back (as separate tabs)
  }

  @Test func cmdShiftTReopensASavedTabThatWasJustClosed() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    state.apply(.live(key: "d")); state.close("d")   // an older Today tab closed first
    state.apply(.live(key: "a")); state.close("a")   // then a saved (pinned) tab
    state.undoClose()
    #expect(opened == ["a"])                          // the saved tab comes back first
    #expect(state.space?.pinned.first?.children.contains { $0.id == "a" } == true)
    state.undoClose()
    #expect(opened == ["a", "d"])
  }

  @Test func closingAPinnedTabNeverRemovesIt() {
    state.selectedTab = "a"
    state.close("a")
    #expect(state.selectedTab != "a" && state.archive.isEmpty) // the next pinned row shows (TabCloseTests)
    #expect(state.space?.pinned.first?.children.map(\.id).contains("a") == true)
  }

  @Test func undoWithNothingClosedDoesNothing() {
    state.undoClose()
    #expect(state.space?.title == "Work" && state.archive.isEmpty)
  }

  @Test func foldersToggle() {
    state.toggleFolder("docs"); #expect(state.collapsed == ["docs"])
    state.toggleFolder("docs"); #expect(state.collapsed.isEmpty)
  }
}
