import CoreGraphics
import Testing
@testable import SidebarCore

/// The sidebar stays with its pages: the mouse is not even an input to these rules.
@Suite struct ScreenAnchorTests {
  // A laptop (main) and a wide display above-left of it, as macOS lays them out (y grows upward).
  let laptop = ScreenAnchor.Screen(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
  let wide = ScreenAnchor.Screen(id: 7, frame: CGRect(x: -955, y: 982, width: 3440, height: 1440))

  @Test func staysOnItsRememberedScreenWhateverElseHappens() {
    #expect(ScreenAnchor.resolve(saved: 7, screens: [laptop, wide]) == wide)
    #expect(ScreenAnchor.resolve(saved: 1, screens: [laptop, wide]) == laptop)
    #expect(ScreenAnchor.resolve(saved: nil, screens: [laptop, wide]) == laptop) // first launch: the main display
  }

  @Test func unpluggingFallsBackAndReplugReturns() {
    #expect(ScreenAnchor.resolve(saved: 7, screens: [laptop]) == laptop)
    #expect(ScreenAnchor.resolve(saved: 7, screens: [laptop, wide]) == wide) // the choice was kept
  }

  @Test func aPageWindowBelongsToTheScreenShowingMostOfIt() {
    #expect(ScreenAnchor.screen(for: CGRect(x: 100, y: 1200, width: 1600, height: 900), in: [laptop, wide]) == wide)
    #expect(ScreenAnchor.screen(for: CGRect(x: 300, y: 100, width: 900, height: 700), in: [laptop, wide]) == laptop)
    // Straddling the edge: the larger part wins.
    #expect(ScreenAnchor.screen(for: CGRect(x: 200, y: 800, width: 800, height: 600), in: [laptop, wide]) == wide)
    #expect(ScreenAnchor.screen(for: CGRect(x: 200, y: 500, width: 800, height: 600), in: [laptop, wide]) == laptop)
    #expect(ScreenAnchor.screen(for: CGRect(x: 9000, y: 9000, width: 10, height: 10), in: [laptop, wide]) == nil)
  }
}
