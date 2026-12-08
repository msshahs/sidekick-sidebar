import Foundation
import Testing
@testable import SidebarCore

@Suite struct URLDetectionTests {
  @Test(arguments: [
    ("arc.net", "https://arc.net"),
    ("docs.google.com/document/d/1", "https://docs.google.com/document/d/1"),
    ("https://x.com/a?b=1", "https://x.com/a?b=1"),
    ("localhost:3000", "https://localhost:3000"),
    ("example.edu", "https://example.edu"),
  ])
  func addresses(text: String, expected: String) { #expect(CommandSearch.url(from: text) == expected) }

  @Test(arguments: ["how is the day", "test", "file.txt really", "1.5", "javascript:alert(1)", "e.g", "", "   "])
  func notAddresses(text: String) { #expect(CommandSearch.url(from: text) == nil) }

  // Owner, 2026-12-07: "chrome://extensions" ran a Google search. Chrome's own pages open as typed.
  @Test(arguments: [
    ("chrome://extensions", "chrome://extensions"),
    ("chrome://settings/passwords", "chrome://settings/passwords"),
    ("CHROME://flags", "CHROME://flags"),
    ("chrome:/extensions", "chrome:/extensions"), // Chrome itself turns it into chrome://extensions/
    ("chrome-extension://abc/options.html", "chrome-extension://abc/options.html"),
    ("about:blank", "about:blank"),
    ("view-source:https://x.com/", "view-source:https://x.com/"),
    ("file:///Users/me/a.html", "file:///Users/me/a.html"),
    ("edge://settings", "chrome://settings"),
    ("brave://extensions", "chrome://extensions"),
  ])
  func browserPages(text: String, expected: String) { #expect(CommandSearch.url(from: text) == expected) }

  @Test(arguments: ["data:text/html,<b>x</b>", "javascript:alert(1)", "about:", "chrome:", "mailto:a@example.com"])
  func otherSchemesAreNotAddresses(text: String) { #expect(CommandSearch.url(from: text) == nil) }

  @Test func searchURLIsEncoded() {
    #expect(CommandSearch.searchURL(for: " a&b c ") == "https://www.google.com/search?q=a%26b%20c")
  }
}

@MainActor @Suite struct CommandResultsTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }
  func results(_ q: String) -> [CommandResult] {
    CommandSearch.results(for: q, layout: state.layout, favorites: state.favorites, spaceIndex: state.spaceIndex)
  }

  @Test func emptyListsThisSpacesOpenTabs() {
    #expect(results("").map(\.title) == ["Left", "Right"])
  }

  @Test func plainWordsSearchGoogleFirst() {
    let r = results("weather today")
    #expect(r.first?.kind == .search && r.first?.url == "https://www.google.com/search?q=weather%20today")
  }

  @Test func aTabWhoseTitleStartsWithTheTextComesFirst() {
    let r = results("gam")
    #expect(r.first?.title == "Gamma" && r.dropFirst().first?.kind == .search)
  }

  @Test func tabsInOtherSpacesShowTheSpaceName() {
    let r = results("recipes")
    #expect(r.first?.kind == .tab(nodeID: "f", space: "Personal"))
  }

  @Test func matchesBySiteToo() {
    #expect(results("food.example").contains { $0.kind == .tab(nodeID: "f", space: "Personal") })
  }

  @Test func typedAddressComesFirst() {
    let r = results("arc.net")
    #expect(r.first?.kind == .url && r.first?.url == "https://arc.net")
  }

  @Test func aChromePageIsOpenedNotSearched() {
    let r = results("chrome://extensions")
    #expect(r.first?.kind == .url && r.first?.url == "chrome://extensions" && r.first?.title == "chrome://extensions")
  }
}

@MainActor @Suite struct CommandRunTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
  }

  @Test func cmdTSearchOpensANewTab() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.url ?? "") }
    state.run(CommandResult(kind: .search, title: "", url: "https://www.google.com/search?q=x"), inCurrentTab: false)
    #expect(state.space?.today.first?.url == "https://www.google.com/search?q=x" && opened.count == 1)
  }

  @Test func cmdLLoadsInTheCurrentLiveTab() {
    var went: [String] = []
    state.onGo = { went.append("\($0) \($1)") }
    state.apply(.live(key: "d")); state.selectedTab = "d"
    state.run(CommandResult(kind: .url, title: "", url: "https://arc.net"), inCurrentTab: true)
    #expect(went == ["d https://arc.net"])
  }

  @Test func cmdLOnAClosedPinnedTabOpensANewTabInstead() {
    state.selectedTab = "a" // pinned, not open
    state.run(CommandResult(kind: .url, title: "", url: "https://arc.net"), inCurrentTab: true)
    #expect(state.find("a")?.url == "https://alpha.example.com/x") // pinned page kept
    #expect(state.space?.today.first?.url == "https://arc.net")
  }

  @Test func choosingATabInAnotherSpaceSwitchesThere() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    state.run(CommandResult(kind: .tab(nodeID: "f", space: "Personal"), title: "", url: ""), inCurrentTab: false)
    #expect(state.space?.title == "Personal" && opened == ["f"])
  }
}
