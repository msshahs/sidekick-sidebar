import Foundation
import Testing
@testable import SidebarCore

/// Pause Sidekick Sidebar: the sidebar stays away, browsers get normal windows back (in sidebar order), Resume undoes it.
@MainActor @Suite struct PauseTests {
  @Test func pausedHidesTheSidebarEverywhereAndGivesThePageTheFullWidth() {
    var v = Visibility(); v.mode = .always
    v.paused = true
    #expect(!v.docked && !v.shown && v.pageFullWidth)
    v.edgeReveal = true
    #expect(!v.shown) // touching the screen edge doesn't bring it back while paused
    v.toggle() // ⌘S (its shortcut is off while paused anyway) doesn't resume either
    #expect(!v.shown)
    v.paused = false; v.toggle(); v.edgeReveal = false
    #expect(v.docked && v.shown && !v.pageFullWidth)
  }

  @Test func pauseListsOpenTabsInSidebarOrder() throws {
    let data = try Data(contentsOf: #require(Bundle.module.url(forResource: "Fixtures/synthetic_StorableSidebar.json", withExtension: nil)))
    let state = SidebarState(layout: try ArcImport.parse(sidebar: data, routing: nil))
    for key in ["f", "e", "c", "fav2", "a", "d"] { state.apply(.live(key: key)) } // opened in any order
    // Favorites first, then the Spaces top to bottom: folders open (Docs › Alpha, Sub › Gamma), split panes left
    // to right, then the next Space. Tabs that aren't open are left out.
    #expect(state.liveInOrder == ["fav2", "a", "c", "d", "e", "f"])
  }

  @Test func pauseAndResumeCommandsCarryOrderPlacesAndFocus() {
    let pause = BridgeCommand.pause(keys: ["b", "a"]).json
    #expect(pause["type"] as? String == "pause" && pause["keys"] as? [String] == ["b", "a"])
    let resume = BridgeCommand.resume(bounds: ["a": CGRect(x: 261, y: 25, width: 900, height: 700)], focus: "a").json
    #expect(resume["type"] as? String == "resume" && resume["focus"] as? String == "a")
    #expect((resume["bounds"] as? [String: [String: Double]])?["a"]?["left"] == 261)
    #expect(BridgeCommand.resume(bounds: [:], focus: nil).json["focus"] == nil)
    #expect(BridgeCommand.ping.json as? [String: String] == ["type": "ping"]) // "still here", every 20 s
  }
}
