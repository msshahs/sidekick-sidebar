import AppKit
import SidebarCore
import SwiftUI

// The welcome's looping demos. Each is a pure function of time, drawn from the app's own views (the real sidebar,
// command bar rows, Library columns) with made-up Spaces (DemoData), never anyone's tabs.

extension EnvironmentValues {
  /// The welcome window is on screen and in front: demos play only then.
  @Entry var demoVisible = true
  /// Offscreen renders: draw the demo at this time instead of playing it.
  @Entry var demoTime: Double?
}

/// Plays a demo on a loop while the window is visible and in front; otherwise shows a still frame. Reduce Motion:
/// a slow storyboard of key frames that cross-fade. Low Power Mode: 30 fps.
struct DemoClock<Content: View>: View {
  let duration: Double
  let keyframes: [Double]
  @ViewBuilder let content: (Double) -> Content
  @Environment(\.demoVisible) private var visible
  @Environment(\.demoTime) private var fixed
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var start = Date()

  var body: some View {
    Group {
      if let fixed {
        content(fixed.truncatingRemainder(dividingBy: duration))
      } else if !visible {
        content(keyframes.last ?? 0)
      } else if reduceMotion {
        TimelineView(.periodic(from: start, by: 2.2)) { ctx in
          let i = Int(ctx.date.timeIntervalSince(start) / 2.2) % keyframes.count
          ZStack { content(keyframes[i]).id(i).transition(.opacity) }.animation(.easeInOut(duration: 0.6), value: i)
        }
      } else {
        TimelineView(.animation(minimumInterval: ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 / 30 : 1 / 60)) { ctx in
          content(ctx.date.timeIntervalSince(start).truncatingRemainder(dividingBy: duration))
        }
      }
    }
    .onChange(of: visible) { _, v in if v { start = Date() } }
  }
}

func ramp(_ t: Double, _ a: Double, _ b: Double) -> Double { min(1, max(0, (t - a) / (b - a))) }
func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
/// 0 → 1 over a…a+d, then 1 → 0 over b…b+d.
func pulse(_ t: Double, _ a: Double, _ b: Double, _ d: Double = 0.35) -> Double { smooth(ramp(t, a, a + d)) * (1 - smooth(ramp(t, b, b + d))) }

/// Made-up sidebars for the demos, made once.
@MainActor enum DemoStates {
  private static func make(_ change: (SidebarState) -> Void = { _ in }) -> SidebarState {
    let s = SidebarState(layout: (try? DemoData.layout()) ?? SidebarState.empty().layout)
    change(s)
    return s
  }
  static let work = make { $0.selectedTab = "demo-roadmap" }
  static let personal = make { $0.select(spaceAt: 1); $0.selectedTab = "demo-pasta" }
  static let reading = make { $0.select(spaceAt: 2) }
  /// "Release Checklist" dragged above the line: pinned.
  static let pinned = make { s in
    s.selectedTab = "demo-release"
    s.togglePin("demo-release")
  }
  static let beforePin = make { $0.selectedTab = "demo-release" }
}

/// The real sidebar, drawn small and not clickable (it's a picture of the app here).
struct MiniSidebar: View {
  let state: SidebarState
  var height: CGFloat = 470
  var body: some View {
    SidebarView(state: state)
      .frame(width: 257, height: 600)
      .frame(height: height, alignment: .top).clipped()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// A made-up web page: a title and grey lines (not anyone's site, not a browser's chrome).
struct DemoPage: View {
  var title = "Product Roadmap"
  var accent = Color(red: 0.36, green: 0.45, blue: 0.85)
  var tabStrip: [String] = []
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !tabStrip.isEmpty {
        HStack(spacing: 4) {
          ForEach(Array(tabStrip.enumerated()), id: \.offset) { i, t in
            Text(t).font(.system(size: 10.5, weight: .medium)).lineLimit(1).foregroundStyle(i == 0 ? .black.opacity(0.8) : .black.opacity(0.55))
              .padding(.horizontal, 10).frame(height: 24).frame(maxWidth: 140)
              .background(i == 0 ? Color.white : Color.black.opacity(0.06), in: UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7))
          }
          Spacer()
        }
        .padding(.top, 6).padding(.horizontal, 8).background(Color(white: 0.86))
      }
      VStack(alignment: .leading, spacing: 10) {
        RoundedRectangle(cornerRadius: 8).fill(accent.opacity(0.85)).frame(height: 70)
        Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(.black.opacity(0.82))
        ForEach(0..<5, id: \.self) { i in
          RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.1)).frame(width: [380, 330, 360, 250, 300][i], height: 8)
        }
      }
      .padding(18)
      Spacer(minLength: 0)
    }
    .background(Color.white)
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
    .accessibilityHidden(true)
  }
}

/// A keyboard shortcut drawn as keycaps; `press` 0…1 pushes them down and lights them.
struct Keys: View {
  let keys: [String]
  var press: Double = 0
  var body: some View {
    HStack(spacing: 6) {
      ForEach(keys, id: \.self) { k in
        Text(k).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.white)
          .frame(minWidth: 40).frame(height: 40).padding(.horizontal, 4)
          .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(white: 0.17 + 0.1 * press).opacity(0.94)))
          .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Welcome.sun.opacity(press), lineWidth: 1.5))
          .offset(y: 2 * press)
          .shadow(color: .black.opacity(0.4), radius: 4, y: 3 - 2 * press)
      }
    }
    .accessibilityHidden(true)
  }
}

// MARK: - Welcome

struct WelcomeDemo: View {
  var body: some View {
    DemoClock(duration: 7, keyframes: [0.4, 2.0, 4.5]) { t in
      let slide = smooth(ramp(t, 0.6, 1.4)) * (1 - smooth(ramp(t, 6.3, 6.9)))
      ZStack(alignment: .leading) {
        DemoPage(title: "Product Roadmap").frame(width: 470, height: 300).offset(x: 236, y: 0)
        MiniSidebar(state: DemoStates.work, height: 480).scaleEffect(0.7, anchor: .topLeading).frame(width: 180, height: 330, alignment: .topLeading)
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          .offset(x: -200 + 212 * slide).opacity(slide)
        Image(nsImage: Welcome.appIcon).resizable().frame(width: 112, height: 112)
          .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
          .offset(x: 568, y: 84).scaleEffect(0.96 + 0.04 * slide)
      }
      .frame(width: 740, height: 360, alignment: .leading)
      .padding(.leading, 12)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animation: the Sidekick sidebar slides in beside a web page, with Spaces, pinned tabs and Favorites.")
  }
}

// MARK: - ⌘S and swiping

struct SidebarDemo: View {
  var body: some View {
    DemoClock(duration: 9.5, keyframes: [0.5, 2.2, 3.6, 5.6, 7.0]) { t in
      let hide = smooth(ramp(t, 1.2, 1.6)) - smooth(ramp(t, 2.9, 3.3))
      let swipe = smooth(ramp(t, 4.8, 5.5)) - smooth(ramp(t, 8.2, 8.9))
      let w: CGFloat = 186
      ZStack(alignment: .topLeading) {
        DemoPage(title: swipe > 0.5 ? "Weeknight Pasta" : "Product Roadmap", accent: swipe > 0.5 ? .orange : Color(red: 0.36, green: 0.45, blue: 0.85))
          .frame(width: 700 - w * (1 - hide), height: 310)
          .offset(x: 20 + w * (1 - hide), y: 25)
        ZStack(alignment: .topLeading) {
          MiniSidebar(state: DemoStates.work).scaleEffect(0.7, anchor: .topLeading).offset(x: -w * swipe)
          MiniSidebar(state: DemoStates.personal).scaleEffect(0.7, anchor: .topLeading).offset(x: w * (1 - swipe))
        }
        .frame(width: w - 6, height: 330, alignment: .topLeading).clipped()
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .offset(x: 12 - w * hide, y: 15)
        Keys(keys: ["⌘", "S"], press: pulse(t, 1.0, 1.45, 0.2) + pulse(t, 2.7, 3.15, 0.2))
          .opacity(pulse(t, 0.8, 3.4)).offset(x: 450, y: 150)
        Image(systemName: "hand.draw.fill").font(.system(size: 30)).foregroundStyle(.white.opacity(0.9))
          .shadow(radius: 4)
          .offset(x: 130 - 70 * smooth(ramp(t, 4.7, 5.5)), y: 236).opacity(pulse(t, 4.3, 5.6, 0.3))
        Text("Two-finger swipe").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 10).frame(height: 26)
          .background(.black.opacity(0.6), in: Capsule()).offset(x: 36, y: 300).opacity(pulse(t, 4.3, 5.6, 0.3))
      }
      .frame(width: 740, height: 360, alignment: .topLeading)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animation: Command S slides the sidebar away and the page fills the screen; Command S again brings it back. A two-finger swipe on the sidebar moves from the Work Space to the Personal Space.")
  }
}

// MARK: - ⌘T command bar

struct CommandBarDemo: View {
  var body: some View {
    DemoClock(duration: 8, keyframes: [0.5, 2.0, 3.4, 5.6]) { t in
      let open = pulse(t, 1.0, 4.9, 0.25)
      let typed = String("pas".prefix(Int(ramp(t, 1.5, 2.4) * 3.99)))
      let chosen = t > 3.4
      let state = DemoStates.work
      let rows = typed.isEmpty ? [] : CommandSearch.results(for: typed, layout: state.layout, favorites: state.favorites, spaceIndex: 0, limit: 3)
      ZStack(alignment: .topLeading) {
        DemoPage(title: t > 5.0 ? "Weeknight Pasta" : "Product Roadmap", accent: t > 5.0 ? .orange : Color(red: 0.36, green: 0.45, blue: 0.85))
          .frame(width: 514, height: 310).offset(x: 206, y: 25)
        MiniSidebar(state: t > 5.0 ? DemoStates.personal : state).scaleEffect(0.7, anchor: .topLeading)
          .frame(width: 180, height: 330, alignment: .topLeading).clipShape(RoundedRectangle(cornerRadius: 10)).offset(x: 12, y: 15)
        // The command bar, as the app draws it: a search field over its real result rows.
        VStack(spacing: 0) {
          HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(Color(red: 0.42, green: 0.44, blue: 0.5))
            Text(typed.isEmpty ? "Search or Enter URL…" : typed).font(.system(size: 16)).foregroundStyle(typed.isEmpty ? Color.black.opacity(0.35) : .black.opacity(0.85))
            Spacer()
          }
          .padding(.horizontal, 16).frame(height: 52)
          if !rows.isEmpty {
            Rectangle().fill(Color.black.opacity(0.07)).frame(height: 1).padding(.horizontal, 10)
            VStack(spacing: 2) {
              ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in ResultRow(result: r, selected: i == (chosen ? 1 : 0)) }
            }
            .padding(6)
          }
        }
        .frame(width: 440)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.93, green: 0.945, blue: 0.97)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        .environment(\.colorScheme, .light)
        .scaleEffect(0.94 + 0.06 * open).opacity(open)
        .offset(x: 242, y: 60)
        Keys(keys: ["⌘", "T"], press: pulse(t, 0.7, 1.1, 0.2)).opacity(pulse(t, 0.3, 1.5)).offset(x: 420, y: 250)
        Keys(keys: ["↩"], press: pulse(t, 4.4, 4.8, 0.2)).opacity(pulse(t, 3.9, 5.0)).offset(x: 440, y: 270)
      }
      .frame(width: 740, height: 360, alignment: .topLeading)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animation: Command T opens the command bar; typing p a s finds the Weeknight Pasta tab in the Personal Space and Return switches to it.")
  }
}

// MARK: - Pins and Favorites

struct PinsDemo: View {
  var body: some View {
    DemoClock(duration: 8, keyframes: [0.5, 2.3, 4.0, 6.0]) { t in
      let drag = smooth(ramp(t, 1.2, 2.6))
      let dropped = t > 2.7 && t < 7.4
      let favGlow = pulse(t, 4.4, 6.4)
      ZStack(alignment: .topLeading) {
        DemoPage(title: "Release Checklist", accent: .teal).frame(width: 474, height: 310).offset(x: 246, y: 25)
        MiniSidebar(state: dropped ? DemoStates.pinned : DemoStates.beforePin, height: 500).scaleEffect(0.68, anchor: .topLeading)
          .frame(width: 176, height: 340, alignment: .topLeading).clipShape(RoundedRectangle(cornerRadius: 10)).offset(x: 40, y: 12)
        // The row being dragged, like the app's drag card.
        HStack(spacing: 8) {
          Image(nsImage: FaviconCache.image(for: "demo-release") ?? NSImage()).resizable().frame(width: 16, height: 16)
          Text("Release Checklist").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 8))
        .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
        .offset(x: 70, y: 304 - 170 * drag).opacity(pulse(t, 1.0, 2.6, 0.2))
        Image(systemName: "cursorarrow").font(.system(size: 20)).foregroundStyle(.white).shadow(radius: 2)
          .offset(x: 150, y: 312 - 170 * drag).opacity(pulse(t, 1.0, 2.6, 0.2))
        RoundedRectangle(cornerRadius: 12).strokeBorder(Welcome.sun, lineWidth: 2).frame(width: 172, height: 52)
          .offset(x: 42, y: 66).opacity(favGlow)
        Keys(keys: ["⌘", "1"], press: pulse(t, 5.0, 5.5, 0.2)).opacity(favGlow).offset(x: 420, y: 250)
      }
      .frame(width: 740, height: 360, alignment: .topLeading)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animation: the Release Checklist tab is dragged from Today above the line and becomes a pinned tab. Then the Favorites row lights up and Command 1 opens the first one.")
  }
}

// MARK: - Library and Air Traffic Control

struct LibraryDemo: View {
  var body: some View {
    DemoClock(duration: 9, keyframes: [1.0, 3.0, 6.0]) { t in
      let atc = smooth(ramp(t, 4.2, 4.8)) * (1 - smooth(ramp(t, 8.3, 8.9)))
      ZStack {
        SpacesColumns(state: DemoStates.work)
          .frame(width: 816, height: 500)
          .scaleEffect(0.68).frame(width: 700, height: 344)
          .environment(\.colorScheme, .dark).foregroundStyle(.white)
          .allowsHitTesting(false)
          .opacity(1 - 0.75 * atc).blur(radius: 6 * atc)
        RouteCard().scaleEffect(0.96 + 0.04 * atc).opacity(atc)
      }
      .frame(width: 740, height: 360)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animation: the Library shows the Work, Personal and Reading Spaces side by side. Then an Air Traffic Control route appears: links to docs.example.com open in the Work Space.")
  }
}

/// One Air Traffic Control route, laid out like the app's sheet.
struct RouteCard: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Air Traffic Control").font(.system(size: 15, weight: .bold))
      HStack(spacing: 8) {
        Text("Link URL").font(.system(size: 13)).frame(width: 70, alignment: .leading)
        field("Contains ▾", 100); field("docs.example.com", 190)
      }
      HStack(spacing: 8) {
        Label("Open in", systemImage: "arrow.turn.down.right").font(.system(size: 13)).frame(width: 178, alignment: .trailing)
        field("Work ▾", 120)
      }
      HStack(spacing: 8) {
        Image(systemName: "envelope.fill").foregroundStyle(Welcome.sun)
        Text("A docs link in Mail → opens in Work").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
      }
      .padding(.top, 4)
    }
    .padding(22).frame(width: 440, alignment: .leading)
    .background(Welcome.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Welcome.line, lineWidth: 1))
    .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
  }
  private func field(_ s: String, _ w: CGFloat) -> some View {
    Text(s).font(.system(size: 12.5)).padding(.horizontal, 8).frame(width: w, height: 24, alignment: .leading)
      .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
  }
}

// MARK: - Pause

struct PauseDemo: View {
  var body: some View {
    DemoClock(duration: 9, keyframes: [0.6, 2.6, 4.6, 6.6]) { t in
      let paused = smooth(ramp(t, 1.5, 2.1)) * (1 - smooth(ramp(t, 5.3, 5.9)))
      let w: CGFloat = 186
      ZStack(alignment: .topLeading) {
        DemoPage(title: "Product Roadmap", tabStrip: paused > 0.5 ? ["Product Roadmap", "Design Review", "Team Chat", "Q1 Planning"] : [])
          .frame(width: 700 - w * (1 - paused), height: 310).offset(x: 20 + w * (1 - paused), y: 25)
        MiniSidebar(state: DemoStates.work).scaleEffect(0.7, anchor: .topLeading)
          .frame(width: w - 6, height: 330, alignment: .topLeading).clipShape(RoundedRectangle(cornerRadius: 10))
          .offset(x: 12 - w * paused, y: 15).opacity(1 - paused)
        Keys(keys: ["⌃", "⌥", "⌘", "S"], press: pulse(t, 1.2, 1.7, 0.2) + pulse(t, 5.0, 5.5, 0.2))
          .opacity(pulse(t, 0.8, 2.3) + pulse(t, 4.6, 6.0)).offset(x: 380, y: 160)
        Label("Paused · normal Chrome tabs", systemImage: "pause.circle.fill").font(.system(size: 12, weight: .semibold))
          .padding(.horizontal, 10).frame(height: 26).background(.black.opacity(0.7), in: Capsule())
          .offset(x: 470, y: 292).opacity(pulse(t, 2.2, 4.8))
      }
      .frame(width: 740, height: 360, alignment: .topLeading)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Animation: Control Option Command S pauses Sidekick: the sidebar goes away and the tabs appear in a normal Chrome tab strip, still loaded. The same keys resume.")
  }
}
