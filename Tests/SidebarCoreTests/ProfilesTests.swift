import Foundation
import Testing
@testable import SidebarCore

/// Profiles (one set of Spaces per Chrome profile), the Space-delete crash, swipes, Air Traffic
/// Control from the command bar, Clear, auto-archive.
@MainActor @Suite struct ProfilesAndSpacesTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: oneProfile(try ArcImport.parse(sidebar: data, routing: nil)))
  }

  @Test func theFirstChromeProfileKeepsTheSpacesAndASecondGetsItsOwn() {
    #expect(state.chromeConnected("ext-1") == "Default")
    #expect(state.chromeConnected("ext-1") == "Default") // same profile again: nothing new
    let second = state.chromeConnected("ext-2")
    #expect(second != "Default" && state.profiles.filter { $0.browser == "chrome" }.count == 2)
    #expect(state.visibleSpaces.count == 2) // still showing the first profile's Work + Personal
    state.showProfile(second)
    #expect(state.space?.title == "Home" && state.visibleSpaces.count == 1 && state.favorites.isEmpty)
    let id = state.newTab(url: "https://example.com/")!
    #expect(state.extensionID(of: id) == "ext-2" && state.extensionID(of: "a") == "ext-1") // each tab goes to its own Chrome profile
    state.addSpace(title: "Side project")
    #expect(state.visibleSpaces.count == 2 && state.space?.profile == second)
    state.showProfile("Default")
    #expect(state.space?.title == "Work" && state.visibleSpaces.count == 2)
    state.showProfile(second)
    #expect(state.space?.title == "Side project") // back where you left it
    state.renameProfile(second, to: "Work Chrome")
    #expect(state.profiles.first { $0.key == second }?.name == "Work Chrome")
  }

  @Test func linkingAChromeProfileSwapsWhenTheyWereTheWrongWayRound() {
    state.chromeConnected("work-ext") // connected first, so it got the existing Spaces
    let second = state.chromeConnected("personal-ext")
    state.linkChrome("Default", toExtension: "personal-ext") // "these Spaces are my Personal Chrome"
    #expect(state.profileKey(forExtension: "personal-ext") == "Default")
    #expect(state.profileKey(forExtension: "work-ext") == second)
    #expect(state.extensionID(of: "a") == "personal-ext")
  }

  @Test func setProfileMovesASpaceAndClosesItsOpenWindows() {
    var closed: [String] = []
    state.onCloseLive = { closed.append($0) }
    state.chromeConnected("ext-1")
    let second = state.chromeConnected("ext-2")
    state.apply(.live(key: "f"))
    state.setSpaceProfile(1, second) // Personal → the second Chrome profile
    #expect(closed == ["f"] && state.space?.title == "Personal" && state.currentProfile == second)
    #expect(state.find("f") != nil) // the tab stays
  }

  @Test func deletingTheCurrentSpaceStaysInTheSameProfile() {
    state.showProfile("Profile 9") // creates its "Home" (index 2)
    state.addSpace(title: "Reading") // index 3, current
    state.showProfile("Default")
    state.select(spaceAt: 1) // Personal, current
    state.deleteSpace(1)
    #expect(state.space?.title == "Work" && state.currentProfile == "Default") // not thrown into the other profile's Spaces
    state.showProfile("Profile 9")
    state.deleteSpace(state.spaceIndex) // Reading
    #expect(state.space?.title == "Home" && state.currentProfile == "Profile 9")
    state.deleteSpace(state.spaceIndex) // a profile's last Space stays
    #expect(state.space?.title == "Home")
    #expect(state.space(at: 99) == nil) // views ask for Spaces that may be gone: no crash
  }

  @Test func deleteAllSpacesOfAnotherProfileLeavesItOneEmptyHome() {
    var closed: [String] = []
    state.onCloseLive = { closed.append($0) }
    state.showProfile("Profile 9") // its Home (index 2)
    state.addSpace(title: "Reading") // index 3
    let id = state.newTab(url: "https://example.com/")!
    state.close(id) // archived from Reading (Space 3)
    state.apply(.live(key: "a"))
    state.showProfile("Default")
    state.select(spaceAt: 1) // Personal
    let personal = state.space?.id, gone = CommandSearch.flat(state.layout.spaces[0...1].flatMap { $0.pinned + $0.today }).count
    state.deleteAllSpaces(ofProfile: "Default") // the profile showing
    #expect(state.layout.spaces.map(\.title) == ["Home", "Home", "Reading"])
    #expect(state.layout.spaces[0].profile == "Default" && state.layout.spaces[0].pinned.isEmpty && state.layout.spaces[0].today.isEmpty)
    #expect(state.space?.id == state.layout.spaces[0].id && personal != state.space?.id) // it was showing: its new Home shows
    #expect(closed == ["a"] && state.selectedTab == nil)
    #expect(gone > 1 && state.archive.count == 1 + gone) // its tabs went to the Archive, to come back into its Home
    #expect(state.archive.dropFirst().allSatisfy { $0.spaceIndex == 0 })
    #expect(state.archive.first?.tab.id == id && state.archive.first?.spaceIndex == 2) // still points at Reading
    // Another profile, while this one shows: this sidebar stays where it is.
    state.showProfile("Profile 9")
    let reading = state.space?.id
    state.showProfile("Default")
    state.deleteAllSpaces(ofProfile: "Profile 9")
    #expect(state.layout.spaces.map(\.title) == ["Home", "Home"] && state.currentProfile == "Default")
    state.showProfile("Profile 9")
    #expect(state.space?.title == "Home" && state.space?.id != reading && state.visibleSpaces.count == 1)
    state.deleteAllSpaces(ofProfile: "Nobody") // unknown profile: nothing happens
    #expect(state.layout.spaces.count == 2)
  }

  @Test func savedSafariSpacesAreDroppedOnLoad() {
    // 1.0.0 data: Work, Personal and a Safari Space with a tab, a Safari favorite and the Safari profile.
    var l = state.layout
    let tab = Node(id: "st", kind: .tab, title: "T", url: "https://example.com/", children: [])
    l.spaces.append(Space(id: "s", title: "Reading", icon: nil, color: nil, dark: false, profile: "Safari", pinned: [], today: [tab]))
    l.favoritesByProfile["Safari"] = [Node(id: "sf", kind: .tab, title: "F", url: "https://example.org/", children: [])]
    l.profiles = (l.profiles ?? []) + [Profile(key: "Safari", name: "Safari", browser: "safari")]
    let loaded = SidebarState(saved: SavedState(layout: l, archive: [], spaceIndex: 2, collapsed: [], selectedTab: "st"))
    #expect(loaded.layout.spaces.map(\.title) == ["Work", "Personal"] && loaded.layout.favoritesByProfile["Safari"] == nil)
    #expect(loaded.profiles.map(\.key) == ["Default"] && loaded.space?.title == "Work" && loaded.selectedTab == nil)
    #expect(Set(loaded.archive.map(\.tab.id)) == ["st", "sf"]) // nothing is lost
    // Only Safari was used: one empty Home for Chrome.
    let only = SidebarState(saved: SavedState(layout: ArcLayout(favoritesByProfile: [:], spaces: [l.spaces[2]], rules: []),
                                              archive: [], spaceIndex: 0, collapsed: [], selectedTab: nil))
    #expect(only.layout.spaces.count == 1 && only.space?.title == "Home" && only.currentProfile == "Default" && only.space?.today.isEmpty == true)
    // Chrome-only data loads unchanged.
    #expect(SidebarState(saved: state.saved).layout == state.layout)
  }

  @Test func swipeAndShortcutsMoveBetweenSpacesWithoutWrapping() {
    #expect(state.switchSpace(by: 1) && state.space?.title == "Personal")
    #expect(!state.switchSpace(by: 1) && state.space?.title == "Personal")
    #expect(state.switchSpace(by: -1) && state.space?.title == "Work")
    #expect(!state.switchSpace(by: -1))
  }

  @Test func swipingIntoTheLibraryAndBackLikeItsButtons() {
    var shown: [Bool] = []
    state.onLibrary = { shown.append($0) }
    state.swipeLanded(-1) // before the first Space: the Library, set exactly as its button sets it
    #expect(state.libraryOpen && shown == [true] && state.space?.title == "Work")
    state.swipeLanded(-1) // further back: nothing more
    #expect(state.libraryOpen && shown == [true])
    state.swipeLanded(1) // swiping back returns to the Spaces, where you were
    #expect(!state.libraryOpen && shown == [true, false] && state.space?.title == "Work")
    state.swipeLanded(-1); state.libraryOpen = false // the back button after a swipe in
    #expect(!state.libraryOpen && shown == [true, false, true, false])
    state.swipeLanded(1)
    #expect(state.space?.title == "Personal" && !state.drafting)
    state.swipeLanded(1) // past the last Space: the New Space page
    #expect(state.drafting && !state.libraryOpen)
  }

  @Test func typedAddressesFollowAirTrafficControl() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    state.rules = [RoutingRule(hosts: ["dropbox.com"], spaceID: state.layout.spaces[1].id),
                   RoutingRule(hosts: ["example.org/exact"], spaceID: state.layout.spaces[1].id, exact: true)]
    state.run(CommandResult(kind: .url, title: "", url: "https://www.dropbox.com/home"), inCurrentTab: false)
    #expect(state.space?.title == "Personal" && state.space?.today.first?.url == "https://www.dropbox.com/home")
    state.select(spaceAt: 0)
    // A search that merely mentions the site isn't a Dropbox link.
    state.run(CommandResult(kind: .search, title: "", url: CommandSearch.searchURL(for: "dropbox.com")), inCurrentTab: false)
    #expect(state.space?.title == "Work")
    state.go("https://google.com/search?q=dropbox.com", inCurrentTab: false, routed: true)
    #expect(state.space?.title == "Work")
    // "Is equal to" matches only that address.
    state.go("https://example.org/exact/more", inCurrentTab: false, routed: true)
    #expect(state.space?.title == "Work")
    state.go("https://www.example.org/exact/", inCurrentTab: false, routed: true)
    #expect(state.space?.title == "Personal")
  }

  @Test func clearTodayArchivesOnlyTodayTabs() {
    state.clearToday() // Work: Today has the split d, e
    #expect(state.space?.today.isEmpty == true && state.space?.pinned.isEmpty == false)
    #expect(Set(state.archive.map(\.tab.id)) == ["d", "e"])
  }

  @Test func nextAndPreviousTabWalkTheSidebar() {
    var opened: [String] = []
    state.onActivate = { opened.append($0.id) }
    state.selectTab(by: 1)
    #expect(state.selectedTab == state.favorites.first?.id)
    state.selectTab(by: -1) // already first
    #expect(state.selectedTab == state.favorites.first?.id)
  }

  @Test func oldUnseenTodayTabsGetArchived() {
    let t0 = Date(timeIntervalSince1970: 0)
    state.archiveStale(olderThan: 3600, now: t0) // first check only starts the clock
    #expect(state.archive.isEmpty)
    state.apply(.live(key: "e")) // an open window is never archived
    state.archiveStale(olderThan: 3600, now: t0.addingTimeInterval(7200))
    #expect(Set(state.archive.map(\.tab.id)) == ["d", "f"] && state.find("e") != nil && state.find("a") != nil) // pinned stay
  }

  @Test func chromeStartsOnTheTabLastShownInThisSpace() {
    let ids = CommandSearch.flat((state.space?.pinned ?? []) + (state.space?.today ?? [])).filter { $0.kind == .tab }.map(\.id)
    #expect(ids.count >= 2)
    state.selectedTab = nil
    #expect(state.startupTab() == nil) // never shown anything (a fresh setup): Chrome's start window stays a blank new tab
    state.activate(ids[1])
    #expect(state.startupTab() == ids[1])
    state.selectedTab = "not-in-this-space"
    #expect(state.startupTab() == ids[1]) // most recently shown here
    #expect(BridgeEvent(json: ["type": "startup"]) == .startup(bounds: nil))
  }

  @Test func withoutArcItStartsEmptyAndImportingArcLaterOnlyAdds() throws {
    let fresh = SidebarState.empty()
    #expect(fresh.layout.spaces.map(\.title) == ["Home"] && fresh.space != nil)
    fresh.addSpace(title: "Mine")
    let arc = state.layout
    #expect(fresh.importArc(arc) == arc.spaces.count)
    #expect(fresh.layout.spaces.prefix(2).map(\.title) == ["Home", "Mine"]) // nothing replaced
    #expect(fresh.importArc(arc) == 0) // twice: nothing duplicated
    #expect(fresh.layout.spaces.count == 2 + arc.spaces.count && fresh.layout.rules.count == arc.rules.count)
  }
}
