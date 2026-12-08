import Foundation
import Testing
@testable import SidebarCore

/// Synthetic layout: Work = pinned [Docs folder: Beta(b), Alpha(a), Sub folder: Gamma(c)], today [split: Left(d), Right(e)];
/// Personal = today [Recipes(f)]; favorites Default = [Mail(fav3), Calendar(fav1)].
/// The synthetic fixture puts "Personal" in Arc's "Profile 2". Tests that aren't about profiles keep both
/// Spaces in one profile, so they show together (each profile is its own set of Spaces).
func oneProfile(_ l: ArcLayout) -> ArcLayout {
  var l = l
  for i in l.spaces.indices { l.spaces[i].profile = "Default" }
  return l
}

@MainActor @Suite struct OrganizeTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: oneProfile(try ArcImport.parse(sidebar: data, routing: nil)))
  }
  func ids(_ nodes: [Node]?) -> [String] { (nodes ?? []).map(\.id) }

  // MARK: Spaces

  @Test func addSpaceCreatesAnEmptySelectedSpace() {
    let i = state.addSpace(title: "Fun")
    #expect(i == 2 && state.space?.title == "Fun" && state.space?.pinned.isEmpty == true && state.space?.today.isEmpty == true)
  }

  @Test func renameRecolorAndReiconASpace() {
    state.renameSpace(1, to: "  Home  ")
    state.setSpaceTheme(1, color: SidebarState.palette[2].color, dark: true)
    state.setSpaceIcon(1, "star.fill")
    let s = state.layout.spaces[1]
    #expect(s.title == "Home" && s.dark && s.color == SidebarState.palette[2].color && s.icon == "star.fill")
    state.renameSpace(1, to: "   ") // blank names are ignored
    #expect(state.layout.spaces[1].title == "Home")
  }

  @Test func deletingASpaceArchivesAllItsTabsAndTheyCanComeBack() {
    var closed: [String] = []
    state.onCloseLive = { closed.append($0) }
    state.apply(.live(key: "a"))
    state.deleteSpace(0) // Work: a, b, c pinned; d, e today
    #expect(state.layout.spaces.map(\.title) == ["Personal"])
    #expect(closed == ["a"]) // its open window is closed in the browser
    #expect(Set(state.archive.map(\.tab.id)) == ["a", "b", "c", "d", "e"])
    state.undoClose()
    #expect(state.space?.today.first.map { ["a", "b", "c", "d", "e"].contains($0.id) } == true) // restored into Personal
  }

  @Test func theLastSpaceCannotBeDeleted() {
    state.deleteSpace(0); state.deleteSpace(0)
    #expect(state.layout.spaces.count == 1)
  }

  @Test func deletingAnEarlierSpaceKeepsOlderArchiveEntriesPointingAtTheRightSpace() {
    state.select(spaceAt: 1)
    state.close("f") // archived from Personal (index 1)
    state.deleteSpace(0) // Personal becomes index 0
    #expect(state.archive.first { $0.tab.id == "f" }?.spaceIndex == 0)
    while !state.archive.isEmpty { state.undoClose() } // newest first: Work's tabs, then f
    #expect(state.space?.title == "Personal" && state.space?.today.contains { $0.id == "f" } == true)
    #expect(Set(CommandSearch.flat(state.space?.today ?? []).map(\.id)) == ["a", "b", "c", "d", "e", "f"])
  }

  // MARK: rename and folders

  @Test func renamesTabsFoldersAndFavorites() {
    state.rename("a", to: "Renamed tab"); state.rename("docs", to: "Papers"); state.rename("fav1", to: "Cal")
    #expect(state.find("a")?.title == "Renamed tab" && state.find("docs")?.title == "Papers" && state.find("fav1")?.title == "Cal")
  }

  @Test func newFolderGoesAtTheEndOfPinned() {
    let id = state.newFolder(title: "Work stuff")
    #expect(state.space?.pinned.last?.id == id && state.space?.pinned.last?.kind == .folder)
  }

  @Test func deletingAFolderKeepsItsTabsInPlace() {
    state.deleteFolder("docs")
    #expect(ids(state.space?.pinned) == ["b", "a", "sub"])
    state.deleteFolder("sub")
    #expect(ids(state.space?.pinned) == ["b", "a", "c"])
  }

  // MARK: drag and drop

  @Test func reorderByDroppingBeforeAnotherTab() {
    state.move("a", to: .before("b"))
    #expect(ids(state.space?.pinned.first?.children) == ["a", "b", "sub"])
  }

  @Test func dropIntoAFolderAndItOpens() {
    state.toggleFolder("sub")
    state.move("b", to: .into("sub"))
    #expect(ids(state.space?.pinned.first?.children[1].children) == ["c", "b"] && !state.collapsed.contains("sub"))
  }

  @Test func draggingFromTodayToPinnedPinsIt() {
    state.move("d", to: .before("docs"))
    #expect(ids(state.space?.pinned).first == "d" && state.space?.today.first?.id == "e") // the split of one became a plain tab
  }

  @Test func droppingOnAnotherSpaceIconMovesItThere() {
    state.move("a", to: .todayTop(space: 1))
    #expect(ids(state.layout.spaces[1].today) == ["a", "f"] && state.find("a") != nil)
  }

  @Test func foldersMoveWithTheirContents() {
    state.move("sub", to: .todayTop(space: 0))
    #expect(state.space?.today.first?.id == "sub" && ids(state.space?.today.first?.children) == ["c"])
  }

  @Test func aFolderCannotGoIntoItself() {
    state.move("docs", to: .into("sub"))
    #expect(state.space?.pinned.first?.id == "docs" && state.find("c") != nil)
  }

  @Test func splitViewsDontMoveButFavoritesDo() {
    state.move("split", to: .todayTop(space: 1))
    #expect(ids(state.layout.spaces[1].today) == ["f"])
    // Arc: drag a favorite into the list and it becomes a tab there...
    state.move("fav1", to: .todayTop(space: 0))
    #expect(!state.favorites.contains { $0.id == "fav1" } && state.space?.today.first?.id == "fav1")
    // ...and drag any tab up to make it a favorite, at the spot it's dropped.
    state.move("f", to: .favorite(before: "fav3"))
    #expect(ids(state.favorites) == ["f", "fav3"] && state.find("f") != nil && !ids(state.layout.spaces[1].today).contains("f"))
    state.move("fav3", to: .favorite(before: nil)) // reorder
    #expect(ids(state.favorites) == ["f", "fav3"])
    state.move("docs", to: .favorite(before: nil)) // folders can't be favorites
    #expect(state.space?.pinned.first?.id == "docs")
  }

  @Test func reopeningAClosedTabNeverWipesTabsOpenedSince() {
    state.close("d")
    state.newTab(url: "https://new.example/", id: "n1") // opened after the close
    state.undoClose()
    #expect(Set(CommandSearch.flat(state.space?.today ?? []).map(\.id)) == ["n1", "d", "e"])
  }

  @Test func aVanishedTargetNeverLosesTheTab() {
    state.move("a", to: .before("no-such-tab"))
    #expect(state.space?.today.first?.id == "a")
  }
}

@MainActor @Suite struct LibraryTests {
  @Test func restoresAnyArchivedTabNotJustTheLastOne() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    let state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
    state.close("d"); state.close("e") // archive: [d, e]
    #expect(state.archive.first?.closedAt != nil)
    state.restore(at: 0) // the older one
    #expect(state.find("d") != nil && state.find("e") == nil && state.archive.map(\.tab.id) == ["e"])
    state.undoClose()
    #expect(state.find("e") != nil && state.archive.isEmpty)
  }
}

@MainActor @Suite struct MoveSpaceTests {
  @Test func reorderingSpacesKeepsTheCurrentSpaceAndArchiveRight() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    let state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
    state.select(spaceAt: 1); state.close("f") // archived from Personal (index 1)
    let closedAt = state.archive.first?.closedAt
    state.addSpace(title: "Third") // index 2, now current
    state.moveSpace(2, to: 0)
    #expect(state.layout.spaces.map(\.title) == ["Third", "Work", "Personal"] && state.space?.title == "Third")
    state.undoClose()
    #expect(state.space?.title == "Personal" && state.space?.today.first?.id == "f")
    state.close("f"); state.deleteSpace(0) // deleting keeps close times
    #expect(state.archive.first?.closedAt != nil && closedAt != nil)
  }
}

/// Arc-style drag and drop: line above, line below, merge in the middle, Cmd/Ctrl+Z.
@MainActor @Suite struct DropZoneTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }
  func ids(_ n: [Node]?) -> [String] { (n ?? []).map(\.id) }

  @Test func dropBelowPutsItRightUnderTheTarget() {
    state.undoable { state.move("b", to: .after("a")) }
    #expect(ids(state.space?.pinned.first?.children) == ["a", "b", "sub"])
    state.undo()
    #expect(ids(state.space?.pinned.first?.children) == ["b", "a", "sub"])
  }

  @Test func droppingNextToASplitPaneLandsNextToTheSplitNotAtTheTop() {
    state.move("f", to: .after("e")) // e is inside the split d|e
    #expect(state.layout.spaces[0].today.map(\.id).last == "f" && state.splitPeers(of: "e")?.count == 2)
  }

  @Test func mergeInTheMiddleMakesASplitOpensItAndUndoTakesItBack() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    #expect(state.canMerge("a", into: "b") && !state.canMerge("docs", into: "b") && !state.canMerge("d", into: "e"))
    state.merge("a", into: "b")
    #expect(state.splitPeers(of: "b")?.map(\.id) == ["b", "a"] && opened == ["b", "a"]) // both shown side by side
    var retiled = false
    state.onRetile = { retiled = true }
    state.undo()
    #expect(state.splitPeers(of: "b") == nil && ids(state.space?.pinned.first?.children) == ["b", "a", "sub"] && retiled)
  }

  @Test func draggingAPaneOutOfATwoWaySplitLeavesAPlainTab() {
    state.move("d", to: .before("docs"))
    #expect(state.space?.today.first?.kind == .tab && state.space?.today.first?.id == "e")
  }

  @Test func undoNeverWipesNewerChanges() {
    state.undoable { state.move("b", to: .after("a")) }
    state.rename("a", to: "Changed later")
    state.undo() // the layout changed since the move: the move isn't undone over it
    #expect(state.find("a")?.title == "Changed later")
  }
}
