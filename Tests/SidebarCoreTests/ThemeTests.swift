import Foundation
import Testing
@testable import SidebarCore

@MainActor @Suite struct ThemeTests {
  /// Every swatch and named colour, as auto would set it, forced light and forced dark, in Light and Dark mode.
  static var all: [ThemeColors] {
    let colors: [RGB?] = [nil] + ThemeColors.swatches.flatMap(\.colors).map(ThemeColors.rgb) + SidebarState.palette.map(\.color)
    return colors.flatMap { c in [false, true].flatMap { dark in [false, true].map { ThemeColors.of(color: c, dark: dark, systemDark: $0) } } }
  }

  @Test func textAndIconsPassWCAGAAOnEverySurface() {
    for t in Self.all {
      for surface in [t.background, t.fill, t.card, t.hover] {
        #expect(ThemeColors.contrast(t.text, surface) >= 4.5, "text on \(surface) in \(t)")
      }
      for surface in [t.background, t.fill, t.card, t.hover] { // secondary text, toolbar icons, a row's ×
        #expect(ThemeColors.contrast(t.muted, surface) >= 4.5, "muted on \(surface) in \(t)")
      }
    }
  }

  @Test func darkSpacesAreSolidAndDeep() {
    let black = ThemeColors.of(color: RGB(r: 0, g: 0, b: 0), dark: true, systemDark: false)
    #expect(black.background == RGB(r: 0, g: 0, b: 0) && black.dark) // black is black, not grey
    for hex in ThemeColors.swatches[0].colors {
      let t = ThemeColors.of(color: ThemeColors.rgb(hex), dark: true, systemDark: false)
      #expect(t.background == ThemeColors.rgb(hex) && ThemeColors.luminance(t.background) < 0.03) // used as is, deep
    }
    // A bright colour set to dark is deepened, keeping its hue.
    let blue = ThemeColors.of(color: RGB(r: 0.32, g: 0.42, b: 0.78), dark: true, systemDark: false)
    #expect(ThemeColors.contrast(ThemeColors.white, blue.card) >= 4.5 && blue.background.b > blue.background.r)
  }

  @Test func theDefaultSpaceFollowsTheMac() {
    let light = ThemeColors.of(color: nil, dark: false, systemDark: false), dark = ThemeColors.of(color: nil, dark: false, systemDark: true)
    #expect(!light.dark && ThemeColors.luminance(light.background) > 0.8)
    #expect(dark.dark && ThemeColors.luminance(dark.background) < 0.02)
  }

  @Test func lightSpacesKeepArcsFrostedLook() {
    let c = RGB(r: 0.32, g: 0.42, b: 0.78)
    #expect(ThemeColors.of(color: c, dark: false, systemDark: true).background == ThemeColors.frosted(c))
  }

  @Test func thePickerOpensOnWhatTheSpaceHasAndSetsTheSameAgain() {
    for hex in ThemeColors.swatches.flatMap(\.colors) + [nil] {
      for mode in 0...2 {
        let set = ThemeColors.choice(swatch: hex, mode: mode)
        let shown = ThemeColors.pickerState(color: set.color, dark: set.dark)
        let again = ThemeColors.choice(swatch: shown.swatch, mode: shown.mode)
        #expect(again.color == set.color && again.dark == set.dark, "swatch \(String(describing: hex)) mode \(mode)")
        if let hex { #expect(shown.swatch == hex) } // its swatch is ringed
      }
    }
  }

  @Test func lightAndDarkButtonsDoSomethingWithoutAColour() {
    #expect(ThemeColors.choice(swatch: nil, mode: 0).color == nil) // auto: follows the Mac
    let light = ThemeColors.choice(swatch: nil, mode: 1), dark = ThemeColors.choice(swatch: nil, mode: 2)
    #expect(!light.dark && dark.dark && light.color != nil && dark.color != nil)
    let pinnedLight = ThemeColors.of(color: light.color, dark: light.dark, systemDark: true)
    let pinnedDark = ThemeColors.of(color: dark.color, dark: dark.dark, systemDark: false)
    #expect(pinnedLight.dark == false && pinnedDark.dark) // pinned light in Dark mode, pinned dark in Light mode
  }

  @Test func eachSpaceKeepsItsOwnColourAcrossARestart() throws {
    let s = SidebarState(layout: ArcLayout(favoritesByProfile: [:], spaces: ["A", "B"].map {
      Space(id: $0, title: $0, icon: nil, color: nil, dark: false, profile: "Default", pinned: [], today: [])
    }, rules: []))
    let black = ThemeColors.choice(swatch: 0x000000, mode: 0), pastel = ThemeColors.choice(swatch: 0xF0DBEE, mode: 0)
    s.setSpaceTheme(0, color: black.color, dark: black.dark)
    s.setSpaceTheme(1, color: pastel.color, dark: pastel.dark)
    let back = SidebarState(saved: try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(s.saved)))
    #expect(back.layout.spaces[0].color == RGB(r: 0, g: 0, b: 0) && back.layout.spaces[0].dark)
    #expect(back.layout.spaces[1].color == ThemeColors.rgb(0xF0DBEE) && !back.layout.spaces[1].dark)
    back.select(spaceAt: 1)
    let shown = ThemeColors.of(color: back.space?.color, dark: back.space?.dark ?? false, systemDark: true)
    #expect(shown.dark == false) // B shows B's colour
  }

  @Test func theLibraryReadsOnEverySpaceColour() {
    let colors: [RGB?] = [nil] + ThemeColors.swatches.flatMap(\.colors).map(ThemeColors.rgb)
    for c in colors {
      let bg = ThemeColors.library(color: c)
      let secondary = ThemeColors.blend(ThemeColors.white, bg, 0.55) // the system's secondary label in Dark mode
      #expect(ThemeColors.contrast(ThemeColors.white, bg) >= 7 && ThemeColors.contrast(secondary, bg) >= 4.5, "\(String(describing: c))")
    }
  }
}

@Suite struct ColourCodeTests {
  @Test func parsesTypedCodes() {
    #expect(ThemeColors.parseHex("#444e6c") == 0x444E6C)
    #expect(ThemeColors.parseHex(" 444E6C ") == 0x444E6C)
    #expect(ThemeColors.parseHex("#46c") == 0x4466CC)
    for bad in ["", "#", "44e6c", "#444e6g", "#444e6c0", "blue"] { #expect(ThemeColors.parseHex(bad) == nil) }
  }

  @Test func typedDarkCodeShowsExactly() {
    let c = ThemeColors.rgb(0x444E6C), t = ThemeColors.choice(swatch: 0x444E6C, mode: 0)
    #expect(t.dark)
    #expect(ThemeColors.hex(ThemeColors.of(color: t.color, dark: t.dark, systemDark: false).background) == ThemeColors.hex(c))
  }

  @Test func arcVibrantDarkMatchesWhatArcShows() {
    let shown = ThemeColors.arcVibrant(ThemeColors.rgb(0x000C41)), want = ThemeColors.rgb(0x444E6C) // sampled from Arc
    for (a, b) in [(shown.r, want.r), (shown.g, want.g), (shown.b, want.b)] { #expect(abs(a - b) * 255 <= 10) }
  }
}
