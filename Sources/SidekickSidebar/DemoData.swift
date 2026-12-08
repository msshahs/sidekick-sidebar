import AppKit
import SidebarCore

/// Made-up Spaces for the welcome's demos and the store screenshots: never anyone's real tabs. Ids start with
/// "demo-" and addresses are example.com, so nothing here can be mistaken for (or collide with) real data.
@MainActor enum DemoData {
  /// Made-up Spaces, tabs and Favorites (example.com addresses), with plain symbol icons standing in for favicons.
  static func layout() throws -> ArcLayout {
    var icons: [String: (String, NSColor)] = [:]
    func tab(_ id: String, _ title: String, _ symbol: String, _ color: NSColor) -> [String: Any] {
      icons["demo-" + id] = (symbol, color)
      return ["id": "demo-" + id, "kind": "tab", "title": title, "url": "https://\(id).example.com/", "children": []]
    }
    func folder(_ id: String, _ title: String, _ children: [[String: Any]]) -> [String: Any] {
      ["id": "demo-" + id, "kind": "folder", "title": title, "children": children]
    }
    func space(_ id: String, _ title: String, _ icon: String, _ c: (Double, Double, Double), pinned: [[String: Any]], today: [[String: Any]]) -> [String: Any] {
      ["id": "demo-" + id, "title": title, "icon": icon, "color": ["r": c.0, "g": c.1, "b": c.2], "dark": true, "profile": "Default",
       "pinned": pinned, "today": today]
    }
    let layout: [String: Any] = [
      "favoritesByProfile": ["Default": [tab("mail", "Mail", "envelope.fill", .systemBlue), tab("calendar", "Calendar", "calendar", .systemRed),
                                         tab("music", "Music", "music.note", .systemPink), tab("photos", "Photos", "photo.fill", .systemOrange)]],
      "spaces": [
        space("work", "Work", "briefcase.fill", (0.32, 0.42, 0.78), pinned: [
          folder("projects", "Projects", [tab("roadmap", "Product Roadmap", "map.fill", .systemIndigo),
                                          tab("design", "Design Review", "paintbrush.fill", .systemPurple),
                                          tab("sprint", "Sprint Board", "square.grid.3x3.fill", .systemTeal)]),
          tab("chat", "Team Chat", "bubble.left.and.bubble.right.fill", .systemGreen),
          tab("docs", "Shared Docs", "doc.text.fill", .systemBlue),
        ], today: [tab("planning", "Q1 Planning Notes", "list.bullet.rectangle.fill", .systemYellow),
                   tab("release", "Release Checklist", "checkmark.seal.fill", .systemMint)]),
        space("home", "Personal", "house.fill", (0.30, 0.62, 0.48), pinned: [
          folder("recipes", "Recipes", [tab("pasta", "Weeknight Pasta", "fork.knife", .systemOrange),
                                        tab("bread", "Banana Bread", "birthday.cake.fill", .systemBrown)]),
          tab("travel", "Trip Ideas", "airplane", .systemCyan),
          tab("budget", "Monthly Budget", "chart.pie.fill", .systemGreen),
        ], today: [tab("weather", "Weekend Weather", "cloud.sun.fill", .systemBlue),
                   tab("run", "Running Playlist", "figure.run", .systemPink)]),
        space("reading", "Reading", "book.fill", (0.78, 0.48, 0.32), pinned: [
          folder("later", "Read Later", [tab("essay", "Long Read: Cities", "building.2.fill", .systemGray),
                                         tab("science", "Space Telescope Notes", "sparkles", .systemIndigo)]),
          tab("news", "Morning News", "newspaper.fill", .systemRed),
        ], today: [tab("podcast", "Podcast Notes", "mic.fill", .systemPurple)]),
      ],
      "rules": [],
      "profiles": [["key": "Default", "name": "Chrome", "browser": "chrome"]],
    ]
    for (id, (symbol, color)) in icons { FaviconCache.images[id] = icon(symbol, color) }
    return try JSONDecoder().decode(ArcLayout.self, from: JSONSerialization.data(withJSONObject: layout))
  }

  /// A white symbol on a colored rounded square: a stand-in favicon.
  static func icon(_ symbol: String, _ color: NSColor) -> NSImage {
    NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
      color.setFill(); NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14).fill()
      let config = NSImage.SymbolConfiguration(pointSize: 34, weight: .semibold).applying(.init(paletteColors: [.white]))
      if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        s.draw(in: NSRect(x: (64 - s.size.width) / 2, y: (64 - s.size.height) / 2, width: s.size.width, height: s.size.height))
      }
      return true
    }
  }

}
