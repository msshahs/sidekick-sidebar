import AppKit
import Observation
import SidebarCore
import SwiftUI

/// One sidebar on one screen: its panel, its own view of the shared data (profile, Space,
/// selected tab), whether it's shown, its edge trigger and its command bar.
@MainActor final class SidebarWindow {
  let id: Int
  /// The profile it shows, fixed for its life (a Chrome profile).
  let profile: String
  let state: SidebarState
  let panel: SidebarPanel
  var visibility = SidebarCore.Visibility()
  var edge = EdgeTrigger(width: AppDelegate.width)
  var edgeTimer: Timer?
  var commandBar: CommandBar?

  init(id: Int, profile: String, state: SidebarState) {
    (self.id, self.profile, self.state) = (id, profile, state)
    let panel = SidebarPanel(
      contentRect: NSRect(x: 0, y: 0, width: AppDelegate.width, height: 949),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.titleVisibility = .hidden
    panel.titlebarAppearsTransparent = true
    panel.isMovableByWindowBackground = false // docked to the screen edge, like Arc
    panel.isReleasedWhenClosed = false // the red × only closes it for now; we reopen the same panel
    panel.hidesOnDeactivate = false // panels hide when another app is active by default; the sidebar must stay
    panel.level = .normal // stacked directly above its page window, not above everything (orderAbovePage)
    panel.collectionBehavior = [.fullScreenAuxiliary]
    panel.contentView = HoverHostingView(rootView: SidebarView(state: state))
    panel.acceptsMouseMovedEvents = true
    panel.isOpaque = false // let the see-through background show the desktop
    panel.backgroundColor = .clear
    // No minimum height: the panel always takes its page's top and height, however small (its list scrolls).
    panel.contentMinSize = NSSize(width: AppDelegate.width, height: 0)
    panel.contentMaxSize = NSSize(width: AppDelegate.width, height: 10_000)
    if AppDelegate.headless { panel.alphaValue = 0; panel.ignoresMouseEvents = true } // tests: never on screen
    self.panel = panel
  }

}

/// A screen as the sidebars see it: the real ones, or (test runs only, SIDEBAR_SCREENS="id:x,y,w,h;…" in AppKit
/// coordinates, main first) made-up ones, so multi-screen behaviour can be tested without touching real displays.
@MainActor struct Display: Equatable {
  let id: UInt32, frame: NSRect, visibleFrame: NSRect
  static var all: [Display] {
    if AppDelegate.testing, let spec = ProcessInfo.processInfo.environment["SIDEBAR_SCREENS"] {
      return spec.split(separator: ";").compactMap { part in
        let bits = part.split(separator: ":"); guard bits.count == 2 else { return nil }
        let n = bits[1].split(separator: ",").compactMap { Double($0) }
        guard let id = UInt32(bits[0]), n.count == 4 else { return nil }
        let f = NSRect(x: n[0], y: n[1], width: n[2], height: n[3])
        return Display(id: id, frame: f, visibleFrame: NSRect(x: f.minX, y: f.minY, width: f.width, height: f.height - 25))
      }
    }
    return NSScreen.screens.map {
      Display(id: ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
              frame: $0.frame, visibleFrame: $0.visibleFrame)
    }
  }
  var anchor: ScreenAnchor.Screen { ScreenAnchor.Screen(id: id, frame: frame) }
}

/// The sidebar the menus act on (the active one). The menus are built once, so they read it from here.
@MainActor @Observable final class CurrentSidebar {
  var state: SidebarState?
  var count = 1
}

/// The sidebar windows of the last session (profile, Space, selected tab, page frame), kept across launches. Ids and
/// frames only.
struct SavedSidebars: Codable {
  struct Window: Codable { var profile: String, space: String?, tab: String?, frame: CGRect, pages: [String]? }
  var windows: [Window]
}
