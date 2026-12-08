import Foundation
import Testing
@testable import SidebarCore

@MainActor @Suite struct RoutingTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: oneProfile(try ArcImport.parse(sidebar: data, routing: nil)))
    state.rules = [RoutingRule(hosts: ["Dropbox.com"], spaceID: state.layout.spaces[1].id),
                   RoutingRule(hosts: ["docs.google.com"], spaceID: nil)]
  }

  @Test func readsTheDestinationSpaceFromArc() throws {
    let routing = Data(#"{"rules":[{"destination":{"space":{"_0":{"space":{"_0":"S2"}}}},"sourceComponents":[{"componentType":{"urlMatch":{"_0":{"contains":{}},"_1":"dropbox.com"}}}]}]}"#.utf8)
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    #expect(try ArcImport.parse(sidebar: data, routing: routing).rules == [RoutingRule(hosts: ["dropbox.com"], spaceID: "S2")])
  }

  @Test func aLinkFromAnotherAppGoesToTheRulesSpace() {
    state.apply(.adopted(key: "x", openerKey: nil, url: "https://www.dropbox.com/s/abc", title: nil))
    #expect(state.space?.title == "Personal" && state.space?.today.first?.id == "x")
  }

  @Test func unmatchedOrCurrentSpaceRulesStayWhereYouAre() {
    state.apply(.adopted(key: "y", openerKey: nil, url: "https://docs.google.com/d/1", title: nil))
    state.apply(.adopted(key: "z", openerKey: nil, url: "https://example.com/", title: nil))
    #expect(state.space?.title == "Work" && state.space?.today.prefix(2).map(\.id) == ["z", "y"])
  }

  @Test func linksOpenedFromOurOwnTabsIgnoreTheRules() {
    state.apply(.live(key: "d"))
    state.apply(.adopted(key: "w", openerKey: "d", url: "https://dropbox.com/x", title: nil))
    #expect(state.layout.spaces[0].today.first?.id == "w")
  }
}

@MainActor @Suite struct ProfileTests {
  let state: SidebarState
  init() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    state = SidebarState(layout: oneProfile(try ArcImport.parse(sidebar: data, routing: nil)))
  }

  @Test func anotherProfileGetsItsOwnEmptySpaceAndTheFirstComesBackWhereYouLeftIt() {
    state.switchTo(number: 2) // Personal
    state.showProfile("Profile 9")
    #expect(state.space?.title == "Home" && state.space?.today.isEmpty == true)
    #expect(state.visibleSpaces.count == 1 && state.favorites.isEmpty)
    state.addSpace(title: "Reading")
    #expect(state.visibleSpaces.count == 2 && state.space?.profile == "Profile 9")
    state.showProfile("Default")
    #expect(state.space?.title == "Personal" && state.visibleSpaces.count == 2 && !state.favorites.isEmpty)
    state.showProfile("Profile 9")
    #expect(state.space?.title == "Reading") // back where you left it
  }

  @Test func shortcutsAndDeletingStayInsideTheProfile() {
    state.showProfile("Profile 9")
    state.switchTo(number: 2) // only one Space here: ignored
    #expect(state.space?.title == "Home")
    state.deleteSpace(state.spaceIndex) // a profile's last Space can't be deleted
    #expect(state.currentProfile == "Profile 9" && state.space?.title == "Home")
  }

  @Test func routesOnlyToSpacesOfTheProfileShowing() {
    state.rules = [RoutingRule(hosts: ["dropbox.com"], spaceID: state.layout.spaces[1].id)]
    state.showProfile("Profile 9")
    state.apply(.adopted(key: "x", openerKey: nil, url: "https://dropbox.com/", title: nil))
    #expect(state.currentProfile == "Profile 9" && state.space?.today.first?.id == "x")
  }
}
