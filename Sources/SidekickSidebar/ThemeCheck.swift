#if DEBUG
import AppKit
import SidebarCore
import SwiftUI

/// Development builds only (scripts/theme-check.sh): draws the real sidebar offscreen (a window that is never put on
/// screen) with every theme preset, light and dark, the Default Space in the Mac's Light and Dark mode, and black in
/// Dark mode. For each it samples the sidebar's background and checks it is the preset's colour (ThemeColors): exact
/// for dark themes (solid, nothing washing them out to grey), close for light ones (frosted over the see-through
/// background). Writes one PNG per case and results.txt; returns false if any case is off.
@MainActor enum ThemeCheck {
  struct Case { let name: String, color: RGB?, dark: Bool, systemDark: Bool }

  static var cases: [Case] {
    var out = [Case(name: "default-in-light-mode", color: nil, dark: false, systemDark: false),
               Case(name: "default-in-dark-mode", color: nil, dark: false, systemDark: true),
               Case(name: "black-in-dark-mode", color: RGB(r: 0, g: 0, b: 0), dark: true, systemDark: true)]
    for (p, page) in ThemeColors.swatches.enumerated() {
      for hex in page.colors {
        for dark in [false, true] {
          out.append(Case(name: String(format: "%d-%@-%06X-%@", p + 1, page.name.lowercased(), hex, dark ? "dark" : "light"),
                          color: ThemeColors.rgb(hex), dark: dark, systemDark: false))
        }
      }
    }
    for p in SidebarState.palette where p.color != nil {
      out.append(Case(name: "palette-\(p.name.lowercased())", color: p.color, dark: p.dark, systemDark: false))
    }
    return out
  }

  static func run(to dir: String) -> Bool {
    let out = URL(filePath: dir)
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    func tab(_ id: String, _ title: String) -> Node { Node(id: id, kind: .tab, title: title, url: "https://\(id).example.com/", children: []) }
    let folder = Node(id: "check-folder", kind: .folder, title: "A folder", url: nil, children: [tab("check-child", "Inside the folder")])
    for id in ["check-pinned", "check-child", "check-today", "check-other"] { FaviconCache.images[id] = .some(nil) } // never reads Arc's folder
    var lines: [String] = [], failed = 0
    for c in cases {
      let space = Space(id: "check", title: "Theme check", icon: "star.fill", color: c.color, dark: c.dark, profile: "Default",
                        pinned: [tab("check-pinned", "Pinned tab"), folder], today: [tab("check-today", "Selected tab"), tab("check-other", "Another tab")])
      let state = SidebarState(layout: ArcLayout(favoritesByProfile: [:], spaces: [space], rules: []))
      state.selectedTab = "check-today"
      let size = NSSize(width: M.width, height: 800)
      let appearance = NSAppearance(named: c.systemDark ? .darkAqua : .aqua)
      NSApp.appearance = appearance
      let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size), styleMask: .borderless,
                            backing: .buffered, defer: false)
      window.appearance = appearance
      window.colorSpace = .sRGB // draw in sRGB, as the presets are, not converted to this Mac's display
      let host = NSHostingView(rootView: SidebarView(state: state).frame(width: size.width, height: size.height))
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: .now + 0.05)
      guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { failed += 1; lines.append("FAIL \(c.name): no bitmap"); continue }
      host.cacheDisplay(in: host.bounds, to: rep)
      try? rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "\(c.name).png"))
      // A bare spot of background: the right edge, beside the rows, halfway down.
      let scale = CGFloat(rep.pixelsWide) / size.width
      let want = ThemeColors.of(color: c.color, dark: c.dark, systemDark: c.systemDark)
      // The raw bytes, in sRGB (the window's colour space), compared with the preset as is.
      guard rep.bitsPerSample == 8, rep.samplesPerPixel >= 3 else { failed += 1; lines.append("FAIL \(c.name): unexpected bitmap"); continue }
      var px = [Int](repeating: 0, count: rep.samplesPerPixel)
      rep.getPixel(&px, atX: Int((size.width - 3) * scale), y: Int(400 * scale))
      let got = RGB(r: Double(px[0]) / 255, g: Double(px[1]) / 255, b: Double(px[2]) / 255)
      let diff = max(abs(got.r - want.background.r), abs(got.g - want.background.g), abs(got.b - want.background.b))
      let tolerance = want.dark ? 4.0 / 255 : 0.13
      let ok = diff <= tolerance
      if !ok { failed += 1 }
      lines.append(String(format: "%@ %@: want #%06X, got #%06X (off by %.0f/255, allowed %.0f)", ok ? "ok  " : "FAIL", c.name,
                          ThemeColors.hex(want.background), ThemeColors.hex(got),
                          diff * 255, tolerance * 255))
    }
    lines.append("\(cases.count - failed) of \(cases.count) cases ok")
    try? (lines.joined(separator: "\n") + "\n").write(to: out.appending(path: "results.txt"), atomically: true, encoding: .utf8)
    print(lines.last ?? "")
    return failed == 0
  }
}
#endif
