import Foundation

/// A Space's sidebar colours, solid (surfaces are pre-blended over the background), picked so text and icons pass
/// WCAG AA (4.5:1) on every surface they sit on: the background, the fill (address bar, Favorite tiles), the hover
/// and the selected row's card.
///
/// - Light Spaces: the colour frosted toward pale lavender (Arc's look), dark text.
/// - Dark Spaces: the colour itself, solid and deep (darkened until white text reads on the selected row), white text.
///   Nothing light is laid over it, so a black Space is black.
/// - The Default Space (no colour) follows the Mac: pale lavender in Light mode, near-black in Dark mode.
public struct ThemeColors: Equatable, Sendable {
  public var background: RGB, text: RGB, muted: RGB, fill: RGB, card: RGB, hover: RGB
  public var dark: Bool

  static let white = RGB(r: 1, g: 1, b: 1)
  static let ink = RGB(r: 0x1D / 255, g: 0x1D / 255, b: 0x24 / 255)
  /// The Default Space in Light mode.
  public static let lavender = RGB(r: 0xED / 255, g: 0xED / 255, b: 0xFC / 255)
  /// The Default Space in Dark mode.
  public static let night = RGB(r: 0x15 / 255, g: 0x16 / 255, b: 0x1E / 255)

  /// The theme picker's swatch pages (Arc's five, after our Dark page).
  public static let swatches: [(name: String, colors: [UInt32])] = [
    // Deep solid colours for dark Spaces: near-black navy, plum, forest, charcoal, true black, teal, wine, indigo, espresso.
    ("Dark", [0x0B1026, 0x2A0F2E, 0x0E2A1C, 0x1F2024, 0x000000, 0x08262F, 0x3A0C17, 0x1A1446, 0x2B1B0E]),
    ("Brand", [0xF3EEEA, 0xECB1C6, 0xAE89AB, 0xE87E81, 0xF39E74, 0xF5DC7F, 0x81E7AC, 0x8FC4DD, 0x797B98]),
    ("Brand", [0xD7DAD2, 0xD3AC9F, 0x9E7B85, 0xCEAA73, 0xD8CF6D, 0xAFD675, 0x78CCD0, 0x8487C8, 0x80708A]),
    ("Pastel", [0xFEFBFB, 0xFCEEF5, 0xF0DBEE, 0xF9D7DA, 0xFBE6DC, 0xFEF9EB, 0xE8FBEF, 0xE5F4FB, 0xCFD1E7]),
    ("Drab", [0x5D4D6B, 0x764A69, 0x985755, 0xB68359, 0xDABF7C, 0xD6D4B6, 0x95B597, 0x41715D, 0x3A567B]),
    ("Greyscale", [0xFFFEFF, 0xEAEAEA, 0xD5D5D5, 0xC0C0C0, 0x929292, 0x797979, 0x424242, 0x212121, 0x000000]),
  ]

  public static func rgb(_ hex: UInt32) -> RGB { RGB(r: Double(hex >> 16 & 255) / 255, g: Double(hex >> 8 & 255) / 255, b: Double(hex & 255) / 255) }
  public static func hex(_ c: RGB) -> UInt32 {
    [c.r, c.g, c.b].reduce(UInt32(0)) { $0 << 8 | UInt32((min(1, max(0, $1)) * 255).rounded()) }
  }

  /// A colour code typed in the theme picker: "#444e6c", "444E6C" or the short "#46c". nil if it isn't one.
  public static func parseHex(_ text: String) -> UInt32? {
    var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.hasPrefix("#") { t.removeFirst() }
    if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
    guard t.count == 6, t.allSatisfy(\.isHexDigit) else { return nil }
    return UInt32(t, radix: 16)
  }

  /// Arc draws a "vibrant" dark Space see-through over a light frost, so it shows lighter than its stored colour
  /// (stored #000c41 shows as about #444e6c). shortcut: one fixed lift measured on one Space; refine with more samples.
  public static func arcVibrant(_ c: RGB) -> RGB { blend(white, c, 0.27) }

  /// The theme picker's "auto": a dark colour gets a dark Space (white text), a light one a light Space.
  public static func autoDark(_ c: RGB) -> Bool { 0.299 * c.r + 0.587 * c.g + 0.114 * c.b < 0.55 }

  /// What the theme picker sets for a swatch and a mode (0 auto, 1 light, 2 dark). No swatch is the Default colour:
  /// auto follows the Mac; light and dark pin it to Default's light or dark look, so those buttons always do something.
  public static func choice(swatch: UInt32?, mode: Int) -> (color: RGB?, dark: Bool) {
    guard let swatch else { return mode == 0 ? (nil, false) : (mode == 2 ? night : lavender, mode == 2) }
    let c = rgb(swatch)
    return (c, mode == 2 || (mode == 0 && autoDark(c)))
  }

  /// The theme picker's starting state for a Space, so it shows what the Space has (its swatch ringed, its mode lit).
  public static func pickerState(color: RGB?, dark: Bool) -> (swatch: UInt32?, mode: Int) {
    guard let color else { return (nil, 0) }
    return (hex(color), dark == autoDark(color) ? 0 : dark ? 2 : 1)
  }

  public static func of(color: RGB?, dark: Bool, systemDark: Bool) -> ThemeColors {
    color == nil ? (systemDark ? deep(night) : light(lavender, fill: blend(ink, lavender, 0.06)))
                 : dark ? deep(color!) : light(frosted(color!), fill: nil)
  }

  /// Arc's frost: the colour mixed with pale lavender (tuned against Arc side by side).
  static func frosted(_ c: RGB) -> RGB { RGB(r: c.r * 0.55 + 0.865 * 0.45, g: c.g * 0.55 + 0.875 * 0.45, b: c.b * 0.55 + 0.45) }

  static func light(_ start: RGB, fill: RGB?) -> ThemeColors {
    var bg = start
    // A dark colour forced to Light: lighten until the text reads easily (room left for a softer secondary tone).
    for _ in 0..<40 where contrast(ink, bg) < 5.5 { bg = blend(white, bg, 0.15) }
    let fill = fill ?? blend(white, bg, 0.3), hover = blend(white, bg, 0.55)
    return ThemeColors(background: bg, text: ink, muted: mutedTone(ink, over: [bg, fill, hover, white]), fill: fill, card: white,
                       hover: hover, dark: false)
  }

  static func deep(_ start: RGB) -> ThemeColors {
    var bg = start
    // Darken (keeping the hue) until white text reads on the lightest surface, the selected row.
    for _ in 0..<60 where contrast(white, blend(white, bg, 0.2)) < 4.5 { bg = RGB(r: bg.r * 0.9, g: bg.g * 0.9, b: bg.b * 0.9) }
    let fill = blend(white, bg, 0.1), card = blend(white, bg, 0.2), hover = blend(white, bg, 0.07)
    return ThemeColors(background: bg, text: white, muted: mutedTone(white, over: [bg, fill, hover, card]), fill: fill,
                       card: card, hover: hover, dark: true)
  }

  /// The Library's background: the Space's colour, deep (as a dark Space shows it) and darker still, so the system's
  /// secondary text (white at about 55%) passes AA on it too.
  public static func library(color: RGB?) -> RGB { blend(RGB(r: 0, g: 0, b: 0), deep(color ?? night).background, 0.45) }

  /// Secondary text and icons: the text colour toned toward the background, as soft as AA allows on these surfaces.
  static func mutedTone(_ text: RGB, over surfaces: [RGB]) -> RGB {
    for a in stride(from: 0.6, through: 1.0, by: 0.02) {
      let m = blend(text, surfaces[0], a)
      if surfaces.allSatisfy({ contrast(m, $0) >= 4.6 }) { return m }
    }
    return text
  }

  /// `a` over `b` at opacity `t` (sRGB, as the screen mixes them).
  static func blend(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
    RGB(r: a.r * t + b.r * (1 - t), g: a.g * t + b.g * (1 - t), b: a.b * t + b.b * (1 - t))
  }

  /// WCAG 2 relative luminance and contrast ratio.
  static func luminance(_ c: RGB) -> Double {
    func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
  }
  public static func contrast(_ a: RGB, _ b: RGB) -> Double {
    let (x, y) = (luminance(a), luminance(b))
    return (max(x, y) + 0.05) / (min(x, y) + 0.05)
  }
}
