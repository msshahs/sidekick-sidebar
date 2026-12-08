import CoreGraphics
import Foundation

public enum VisibilityMode: String, Codable, Sendable {
  /// Shows while the browser (or the sidebar) is in front; hides when you switch to another app. Arc-like.
  case withBrowser
  /// Stays on screen over every app.
  case always
}

/// When the sidebar is on screen. Pure rules, no UI.
public struct Visibility: Equatable, Sendable {
  public var mode: VisibilityMode = .withBrowser
  /// Hidden with Cmd+S or the sidebar button. Always wins over auto-show.
  public var manuallyHidden = false
  /// The browser or the sidebar itself is the app in front.
  public var browserInFront = true
  /// Temporarily shown because the mouse touched the screen edge while hidden.
  public var edgeReveal = false
  /// Closed with the red ×: stays away (no auto-show, no edge reveal) until the Dock icon or Cmd+S.
  public var closed = false
  /// Paused (Pause Sidekick Sidebar): the browsers get their normal windows back and the sidebar stays away
  /// until Resume. Remembered across restarts by the app.
  public var paused = false
  /// Its front page is minimised: the sidebar goes with it, and comes back when the page is restored.
  public var pageMinimized = false

  public init() {}

  /// The sidebar takes its column and browser windows leave room for it.
  public var docked: Bool { !paused && !closed && !manuallyHidden && !pageMinimized && (mode == .always || browserInFront) }
  /// On screen at all (docked, or floating over the page during an edge reveal).
  public var shown: Bool { docked || (edgeReveal && !closed && !paused) }
  /// The page gets the full width: the user hid or closed the sidebar (not just switched apps).
  public var pageFullWidth: Bool { manuallyHidden || closed || paused }

  /// Cmd+S / the sidebar button. Also reopens a closed sidebar.
  public mutating func toggle() {
    if closed { closed = false; manuallyHidden = false } else { manuallyHidden.toggle() }
    edgeReveal = false
  }

  /// Red ×.
  public mutating func close() { closed = true; edgeReveal = false }

  /// Dock icon: always brings it back.
  public mutating func reopen() { closed = false; manuallyHidden = false; edgeReveal = false }
}

/// Reveal-on-edge with a dwell delay (no accidental flashes when the mouse passes by) and an exit
/// distance (no flicker when the mouse wobbles at the sidebar's edge).
public struct EdgeTrigger: Sendable {
  public var dwell: TimeInterval = 0.15
  public var exitDistance: CGFloat = 40
  public var width: CGFloat
  public private(set) var revealed = false
  private var touchedAt: Date?

  public init(width: CGFloat) { self.width = width }

  /// Feed the mouse position; returns whether the sidebar should be revealed.
  public mutating func update(mouseX: CGFloat, edgeX: CGFloat, now: Date) -> Bool {
    if !revealed {
      if mouseX <= edgeX + 1 {
        let since = touchedAt ?? now
        touchedAt = since
        if now.timeIntervalSince(since) >= dwell { revealed = true }
      } else {
        touchedAt = nil
      }
    } else if mouseX > edgeX + width + exitDistance {
      revealed = false
      touchedAt = nil
    }
    return revealed
  }

  public mutating func reset() { revealed = false; touchedAt = nil }

  /// How wide the edge is: anywhere this close to the hidden sidebar's left edge counts as touching it, so it can be
  /// hit (and held for the dwell) even where another display continues past it.
  public static let band: CGFloat = 6
  /// The x `update` should see for a mouse position. The mouse counts only on the page's own display (`screen`, its
  /// full frame) and within the page's height: a mouse on another display never reveals this sidebar.
  public static func mouseX(_ m: CGPoint, edgeX: CGFloat, page: CGRect, screen: CGRect?) -> CGFloat {
    guard let s = screen, m.x >= s.minX, m.x < s.maxX, m.y >= s.minY, m.y <= s.maxY,
          m.y >= page.minY, m.y <= page.maxY, m.x >= edgeX - 8 else { return .greatestFiniteMagnitude }
    return m.x <= edgeX + band ? edgeX : m.x
  }
}

/// Which screen the sidebar lives on. It belongs with its pages, never with the mouse: working on another display
/// (clicking, other apps, ⌘S, touching that screen's edge) must not pull the sidebar or its pages there.
public enum ScreenAnchor {
  public struct Screen: Equatable, Sendable {
    public let id: UInt32, frame: CGRect
    public init(id: UInt32, frame: CGRect) { (self.id, self.frame) = (id, frame) }
  }

  /// The remembered display if it's connected; otherwise the main display (the first). Unplugging falls back without
  /// forgetting, so plugging it back in returns there.
  public static func resolve(saved: UInt32?, screens: [Screen]) -> Screen? {
    screens.first { $0.id == saved } ?? screens.first
  }

  /// The screen showing most of a page window (all frames in the same coordinates), or nil if it's off every screen.
  public static func screen(for window: CGRect, in screens: [Screen]) -> Screen? {
    let best = screens.map { s -> (Screen, CGFloat) in let i = s.frame.intersection(window); return (s, i.isNull ? 0 : i.width * i.height) }
      .max { $0.1 < $1.1 }
    return (best?.1 ?? 0) > 0 ? best?.0 : nil
  }
}
