import AppKit
import SidebarCore
import SwiftUI

// Measurements and colors from Arc's own UI.

/// Arc's "+" popover: near-black whatever the theme, 194x40 rows, highlight #2b334b, New Tab pre-highlighted.
/// Easel and Boost are left out on purpose (not part of our app).
struct PlusMenu: View {
  let newSpace: () -> Void, newFolder: () -> Void, newSplit: () -> Void, newTab: () -> Void
  @State private var hovered: String? = "New Tab"

  var body: some View {
    VStack(spacing: 0) {
      item("rectangle.stack.badge.plus", "New Space", "", newSpace)
      item("folder", "New Folder", "", newFolder)
      Rectangle().fill(Color(hex: 0x2B334B)).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 8)
      item("rectangle.split.2x1", "New Split", "⌃⇧=", newSplit)
      item("plus.square", "New Tab", "⌘T", newTab)
    }
    .padding(14)
    .frame(width: 222)
    .environment(\.colorScheme, .dark)
  }

  private func item(_ icon: String, _ title: String, _ shortcut: String, _ action: @escaping () -> Void) -> some View {
    HStack(spacing: 0) {
      Image(systemName: icon).font(.system(size: 17, weight: .regular)).frame(width: 30, alignment: .leading).padding(.leading, 12)
      Text(title).font(.system(size: 14, weight: .semibold))
      Spacer()
      Text(shortcut).font(.system(size: 13)).foregroundStyle(Color(hex: 0x888B92)).padding(.trailing, 12)
    }
    .foregroundStyle(Color(hex: 0xFFFEFF))
    .frame(width: 194, height: 40)
    .background(hovered == title ? Color(hex: 0x2B334B) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .contentShape(Rectangle())
    .onHover { if $0 { hovered = title } }
    .onTapGesture(perform: action)
  }
}

/// Arc's New Space draft page: replaces the sidebar list until "Create Space" or Cancel/Esc.
/// Nothing is created before "Create Space".
struct NewSpaceDraft: View {
  let state: SidebarState
  let onDone: () -> Void
  @State private var name = ""
  @State private var icon: String? = nil
  @State private var swatch: UInt32? = nil
  @State private var mode = 0 // 0 auto, 1 light, 2 dark
  @State private var showTheme = false
  @State private var showIcons = false
  @State private var profile: String?
  @FocusState private var nameFocused: Bool

  private let row = Color.white.opacity(0.09)

  var body: some View {
    VStack(spacing: 0) {
      illustration.padding(.top, 34)
      Text("Create a Space").font(.system(size: 17, weight: .bold)).padding(.top, 16)
      Text("Separate your tabs for life,\nwork, projects, and more.").font(.system(size: 13))
        .multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.85)).padding(.top, 10)
      VStack(spacing: 6) {
        HStack(spacing: 8) {
          Group {
            if let icon { SpaceIcon(name: icon).font(.system(size: 13, weight: .semibold)) }
            else {
              Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 18)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [2, 2])))
            }
          }
          .frame(width: 18, height: 18).contentShape(Rectangle()).onTapGesture { showIcons = true }.help("Add icon")
          .popover(isPresented: $showIcons, arrowEdge: .bottom) {
            IconPicker(current: icon, canRemove: false) { icon = $0; showIcons = false }
          }
          TextField("Space name...", text: $name).textFieldStyle(.plain).font(.system(size: 15)).focused($nameFocused)
            .onSubmit(create)
        }
        .padding(.horizontal, 13).frame(height: 36).background(row, in: RoundedRectangle(cornerRadius: 8))
        HStack(spacing: 8) {
          Image(systemName: "face.smiling").font(.system(size: 14)).frame(width: 18)
          Text("Profile").font(.system(size: 15, weight: .semibold))
          let chosen = profile ?? state.currentProfile
          let browser = state.profiles.first { $0.key == state.currentProfile }?.browser
          Menu {
            ForEach(state.profiles.filter { $0.browser == browser }) { p in
              Button((p.key == chosen ? "✓ " : "") + p.name) { profile = p.key }
            }
            Divider()
            Button("Profile Settings…") { SettingsWindow.show(state, tab: .profiles) }
          } label: {
            HStack(spacing: 4) { Text(state.profiles.first { $0.key == chosen }?.name ?? "Default").font(.system(size: 13, weight: .semibold)); Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
              .padding(.horizontal, 10).frame(height: 24).background(Color(hex: 0x4E4E5D), in: Capsule())
          }
          .menuStyle(.button).buttonStyle(.plain).fixedSize()
          Spacer()
          Image(systemName: "info.circle").font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
            .help("Each Space can use its own browser profile, so its logins stay separate.")
        }
        .padding(.horizontal, 13).frame(height: 36).background(row, in: RoundedRectangle(cornerRadius: 8))
        HStack(spacing: 8) {
          Image(systemName: "paintbrush.pointed.fill").font(.system(size: 13)).frame(width: 18)
          Text("Choose a Theme").font(.system(size: 15, weight: .semibold))
          Spacer()
          if let swatch { Circle().fill(Color(hex: swatch)).frame(width: 14, height: 14) }
        }
        .padding(.horizontal, 13).frame(height: 36).background(row, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle()).onTapGesture { showTheme = true }
        .popover(isPresented: $showTheme, arrowEdge: .trailing) { ThemePicker(swatch: $swatch, mode: $mode) }
      }
      .padding(.horizontal, 14).padding(.top, 54)
      Spacer()
      Button(action: create) {
        Text("Create Space").font(.system(size: 15, weight: .semibold))
          .foregroundStyle(name.isEmpty ? Color(hex: 0x6C6FAF) : .white)
          .frame(maxWidth: .infinity).frame(height: 36)
          .background(Color(hex: name.isEmpty ? 0x212B8B : 0x3240E0), in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty).padding(.horizontal, 14)
      Button("Cancel", action: onDone).buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
        .foregroundStyle(Color(hex: 0x93919A)).padding(.top, 14).padding(.bottom, 14)
    }
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
    .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { nameFocused = true } }
    .onExitCommand(perform: onDone)
  }

  /// Three tilted cards, like Arc's illustration.
  private var illustration: some View {
    ZStack {
      card("🌴").rotationEffect(.degrees(-12)).offset(x: -22, y: 4)
      card("📚").rotationEffect(.degrees(12)).offset(x: 22, y: 4)
      card("💻")
    }
    .frame(height: 50)
  }
  private func card(_ e: String) -> some View {
    RoundedRectangle(cornerRadius: 4).fill(.white).frame(width: 30, height: 40)
      .overlay(Text(e).font(.system(size: 16))).shadow(color: .black.opacity(0.3), radius: 2, y: 1)
  }

  private func create() {
    let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    let i = state.addSpace(title: t)
    if let profile { state.setSpaceProfile(i, profile) }
    state.setSpaceIcon(i, icon)
    if swatch != nil || mode != 0 {
      let t = ThemeColors.choice(swatch: swatch, mode: mode)
      state.setSpaceTheme(i, color: t.color, dark: t.dark)
    }
    onDone()
  }
}

/// Arc's theme editor: auto / light / dark, a colour field to drag a dot across, and Arc's swatches
/// (5 pages × 9). shortcut: one colour per Space (no gradients, intensity or grain); add them if asked.
/// Drag (or click) anywhere: left to right goes round the colours, top is pale, the middle vivid, the
/// bottom dark. The picked colour is computed with the same blend the field is drawn with, so they match.
struct ColorField: View {
  @Binding var swatch: UInt32?
  @State private var dot: CGPoint?
  static let hues = (0...12).map { Color(hue: Double($0) / 12, saturation: 0.8, brightness: 0.95) }

  var body: some View {
    GeometryReader { g in
      ZStack {
        LinearGradient(colors: Self.hues, startPoint: .leading, endPoint: .trailing)
        LinearGradient(stops: [.init(color: .white.opacity(0.9), location: 0), .init(color: .white.opacity(0), location: 0.5)], startPoint: .top, endPoint: .bottom)
        LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.5), .init(color: .black.opacity(0.85), location: 1)], startPoint: .top, endPoint: .bottom)
        if let dot {
          Circle().fill(swatch.map { Color(hex: $0) } ?? .clear).frame(width: 22, height: 22)
            .overlay(Circle().strokeBorder(.white, lineWidth: 3)).shadow(color: .black.opacity(0.35), radius: 3)
            .position(dot)
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 12))
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { v in
        let p = CGPoint(x: min(max(v.location.x, 0), g.size.width), y: min(max(v.location.y, 0), g.size.height))
        dot = p
        swatch = Self.hex(x: p.x / g.size.width, y: p.y / g.size.height)
      })
      .accessibilityLabel("Theme colour")
    }
  }

  /// The colour at (x, y), both 0…1: the hue strip blended toward white above the middle, black below.
  static func hex(x: Double, y: Double) -> UInt32 {
    let rgb = NSColor(hue: x, saturation: 0.8, brightness: 0.95, alpha: 1).usingColorSpace(.sRGB)!
    var c = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map(Double.init)
    let (target, a) = y < 0.5 ? (1.0, 0.9 * (0.5 - y) / 0.5) : (0.0, 0.85 * (y - 0.5) / 0.5)
    c = c.map { $0 * (1 - a) + target * a }
    return c.reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) }
  }
}

/// The theme editor for an existing Space: changes show on the Space as you pick (Library and sidebar).
struct SpaceThemeEditor: View {
  let state: SidebarState, index: Int
  @State private var swatch: UInt32?
  @State private var mode: Int
  /// Opens on what the Space has now: its swatch ringed (and its page shown), its mode lit.
  init(state: SidebarState, index: Int) {
    (self.state, self.index) = (state, index)
    let now = ThemeColors.pickerState(color: state.space(at: index)?.color, dark: state.space(at: index)?.dark ?? false)
    _swatch = State(initialValue: now.swatch)
    _mode = State(initialValue: now.mode)
  }
  var body: some View {
    ThemePicker(swatch: $swatch, mode: $mode)
      .onChange(of: swatch) { _, _ in apply() }
      .onChange(of: mode) { _, _ in apply() }
  }
  private func apply() {
    let t = ThemeColors.choice(swatch: swatch, mode: mode)
    state.setSpaceTheme(index, color: t.color, dark: t.dark)
  }
}

struct ThemePicker: View {
  @Binding var swatch: UInt32?
  @Binding var mode: Int
  @State private var page = 0
  @State private var code = ""
  static let pages = ThemeColors.swatches

  var body: some View {
    VStack(spacing: 16) {
      HStack(spacing: 6) {
        ForEach(Array(Self.modes.enumerated()), id: \.offset) { i, m in
          Image(systemName: m.symbol).frame(width: 32, height: 32)
            .background(mode == i ? Color(hex: 0x51505B) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle()).onTapGesture { mode = i }
            .help(m.help).accessibilityLabel(m.help).accessibilityAddTraits(mode == i ? [.isButton, .isSelected] : .isButton)
        }
      }
      ColorField(swatch: $swatch).frame(width: 340, height: 220)
      HStack(spacing: 5.5) {
        Image(systemName: "chevron.left").frame(width: 24).contentShape(Rectangle()).onTapGesture { page = (page + Self.pages.count - 1) % Self.pages.count }
        ForEach(Self.pages[page].1, id: \.self) { hex in
          Circle().fill(Color(hex: hex)).frame(width: 24, height: 24)
            // The ring sits just outside the swatch, so it shows on white and black swatches alike.
            .overlay(Circle().stroke(.white, lineWidth: swatch == hex ? 2 : 0).padding(-3))
            .onTapGesture { swatch = hex }
            .accessibilityLabel(String(format: "Colour #%06X", hex)).accessibilityAddTraits(swatch == hex ? [.isButton, .isSelected] : .isButton)
        }
        Image(systemName: "chevron.right").frame(width: 24).contentShape(Rectangle()).onTapGesture { page = (page + 1) % Self.pages.count }
      }
      Text(Self.pages[page].0).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
      HStack(spacing: 8) {
        Text("Colour code").font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        TextField("#444e6c", text: $code)
          .textFieldStyle(.roundedBorder).frame(width: 110).font(.system(size: 12, design: .monospaced))
          .onSubmit { if let h = ThemeColors.parseHex(code) { swatch = h } }
          .accessibilityLabel("Colour code, like #444e6c")
        Button("Use") { if let h = ThemeColors.parseHex(code) { swatch = h } }
          .disabled(ThemeColors.parseHex(code) == nil)
      }
    }
    .padding(21).frame(width: 382)
    .foregroundStyle(.white).environment(\.colorScheme, .dark)
    .presentationBackground(Color(hex: 0x26252E)) // Arc's editor is dark whatever the Space colour
    .onAppear {
      if let swatch { code = String(format: "#%06x", swatch) }
      if let swatch, let p = Self.pages.firstIndex(where: { $0.colors.contains(swatch) }) { page = p }
    }
    .onChange(of: swatch) { _, s in if let s, ThemeColors.parseHex(code) != s { code = String(format: "#%06x", s) } }
  }

  static let modes: [(symbol: String, help: String)] = [
    ("sparkles", "Auto: dark with a dark colour, light with a light one (with no colour, follows the Mac)"),
    ("sun.max.fill", "Light"), ("moon.fill", "Dark"),
  ]
}
