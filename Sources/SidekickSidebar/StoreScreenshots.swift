#if DEBUG
import AppKit
import SidebarCore
import SwiftUI

/// Development builds only: renders the Chrome Web Store screenshots (1280 × 800) offscreen from made-up Spaces
/// (built below, never the user's data), then quits:
///   SIDEBAR_DATA_DIR=<empty temp dir> SIDEBAR_IMPORT_DIR=Tests/SidebarCoreTests/Fixtures-style made-up Arc folder \
///   SIDEBAR_STORE_SHOTS=<out dir> SidekickSidebar
/// No window is ever shown: the views are drawn into an offscreen window that is never put on screen.
@MainActor enum StoreScreenshots {
  static func render(to dir: String) throws {
    UserDefaults.standard.set(LibrarySection.spaces.rawValue, forKey: "librarySection") // never the Downloads list
    let out = URL(filePath: dir)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let state = SidebarState(layout: try DemoData.layout())
    state.selectedTab = "demo-roadmap"
    save(Shot(state: state, title: "Your tabs in a vertical sidebar",
              text: "Spaces, pinned tabs, folders and Favorites beside Chrome. Each tab opens in its own clean window.") {
      // The app icon from Resources/, next to this source file's folder.
      let icns = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/AppIcon.icns")
      if let icon = NSImage(contentsOf: icns) { Image(nsImage: icon).resizable().frame(width: 220, height: 220) }
    }, out.appending(path: "1-sidebar.png"))
    save(Shot(state: state, title: "Every Space at a glance",
              text: "Rename, recolor and reorder Spaces, and drag tabs between them.") {
      SpacesColumns(state: state).frame(width: 860, height: 520)
        .background(Color(red: 0.14, green: 0.15, blue: 0.2), in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .dark).foregroundStyle(.white)
    }, out.appending(path: "2-spaces.png"))
    state.select(spaceAt: 1); state.selectedTab = "demo-pasta"
    save(Shot(state: state, title: "Bring your Arc Spaces with you",
              text: "Import your Spaces, pins, folders and link rules in one click. Everything stays on your Mac.") {
      AdvancedSettings(state: state).frame(width: 640).background(.white, in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .light)
    }, out.appending(path: "3-import.png"))
  }

  /// Draws `view` at 1280 × 800 points in a window that never goes on screen, and writes a PNG.
  static func save(_ view: some View, _ url: URL, size: NSSize = NSSize(width: 1280, height: 800)) {
    let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                          styleMask: .borderless, backing: .buffered, defer: false)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: .now + 0.3) // let SwiftUI finish its first pass
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: url)
  }
}

/// One store screenshot: the real sidebar on the left, a caption and an optional piece of real UI on the right.
private struct Shot<Extra: View>: View {
  let state: SidebarState
  let title: String, text: String
  @ViewBuilder let extra: Extra
  var body: some View {
    HStack(spacing: 0) {
      SidebarView(state: state).frame(height: 800)
      VStack(alignment: .leading, spacing: 14) {
        Text(title).font(.system(size: 40, weight: .bold))
        Text(text).font(.system(size: 20)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        extra.padding(.top, 24).shadow(color: .black.opacity(0.18), radius: 18, y: 8)
      }
      .foregroundStyle(Color(red: 0.12, green: 0.15, blue: 0.2))
      .padding(.horizontal, 56)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
    .background(LinearGradient(colors: [Color(red: 0.91, green: 0.94, blue: 0.98), Color(red: 0.98, green: 0.98, blue: 0.97)],
                               startPoint: .top, endPoint: .bottom))
    .environment(\.colorScheme, .light)
  }
}
#endif
