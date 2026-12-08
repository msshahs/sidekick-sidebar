import Foundation
import Testing
@testable import SidebarCore

@MainActor @Suite struct SplitAndMenuTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  @Test func openInSplitViewJoinsTwoTabsInOneRow() {
    state.makeSplit("a", with: "b")
    #expect(state.splitPeers(of: "a")?.map(\.id) == ["a", "b"] && state.splitPeers(of: "b") != nil)
    state.makeSplit("a", with: "c") // a third pane joins the same split
    #expect(state.splitPeers(of: "a")?.map(\.id) == ["a", "b", "c"])
  }

  @Test func atMostFourPanes() {
    state.makeSplit("d", with: "a"); state.makeSplit("d", with: "b"); state.makeSplit("d", with: "c")
    #expect(state.splitPeers(of: "d")?.count == 4)
    state.newTab(url: "https://x.example/", id: "n")
    state.makeSplit("d", with: "n")
    #expect(state.splitPeers(of: "d")?.count == 4 && state.find("n") != nil)
  }

  @Test func separatingUndoesTheSplit() {
    state.separate("d")
    #expect(state.space?.today.map(\.id) == ["e", "d"]) // a split of one turns back into a plain tab
    #expect(state.splitPeers(of: "e") == nil)
  }

  @Test func duplicateArchiveBelowAndNestedFolders() {
    state.duplicate("a")
    #expect(state.space?.pinned.first?.children.filter { $0.title == "Alpha" }.count == 2)
    let nf = state.newNestedFolder(in: "docs")
    #expect(state.space?.pinned.first?.children.last?.id == nf)
    state.newTab(url: "https://y.example/", id: "top")
    state.archiveBelow("top")
    #expect(state.space?.today.map(\.id) == ["top"] && state.archive.count == 2)
  }

  @Test func turnFolderIntoSpaceAndRemoveFavorite() {
    state.turnIntoSpace("docs")
    #expect(state.space?.title == "Docs" && state.space?.pinned.map(\.id) == ["b", "a", "sub"])
    state.removeFavorite("fav1")
    #expect(state.space?.today.first?.id == "fav1" && !state.favorites.contains { $0.id == "fav1" })
  }

  @Test func replacePinnedURLWithCurrent() {
    state.apply(.live(key: "a"))
    state.apply(.updated(key: "a", url: "https://alpha.example.com/new", title: "New", loading: false))
    state.replacePinnedURL("a")
    #expect(state.find("a")?.url == "https://alpha.example.com/new")
  }
}

@MainActor @Suite struct SplitUndoTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  @Test func newSplitJoinsTheNextNewTab() {
    state.activate("a"); state.splitAnchor = "a"
    let id = state.newTab(url: "https://z.example/")!
    #expect(state.splitPeers(of: "a")?.map(\.id) == ["a", id] && state.splitAnchor == nil)
  }

  @Test func undoSeparatesTheLastSplitThenReopensClosedTabs() {
    state.close("f")
    state.makeSplit("a", with: "b")
    state.undo()
    #expect(state.splitPeers(of: "a") == nil && state.find("b") != nil)
    state.undo() // next undo reopens the closed tab
    #expect(state.find("f") != nil && state.archive.isEmpty)
  }

  @Test func activatingASplitPaneOpensAllItsPanes() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    state.activate("e")
    #expect(opened == ["d", "e"]) // the clicked one last, so it ends up focused
  }
}

@MainActor @Suite struct SplitSideTests {
  @Test func droppingOnTheLeftPutsTheNewPaneFirst() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    let state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
    state.makeSplit("a", with: "b", atStart: true)
    #expect(state.splitPeers(of: "a")?.map(\.id) == ["b", "a"])
    state.makeSplit("a", with: "c", atStart: true)
    #expect(state.splitPeers(of: "a")?.map(\.id) == ["c", "b", "a"])
  }
}
