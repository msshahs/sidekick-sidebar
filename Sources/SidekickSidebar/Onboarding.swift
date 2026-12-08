import AppKit
import ServiceManagement
import SidebarCore
import SwiftUI

// MARK: - Model

/// Everything the welcome shows and changes. The app fills it from the real Mac; the snapshot renderer fills it
/// with made-up data, so every page and state can be drawn offscreen.
@MainActor @Observable final class OnboardingModel {
  var flow: Onboarding
  var forward = true
  /// The window is on screen and in front: demos animate only then.
  var visible = true

  // Browsers
  let hasChrome: Bool
  var chromeProfiles: [ChromeProfiles.Info]
  /// Chrome profile folders to use (ticked).
  var picked: Set<String>
  /// Folders whose extension has said hello.
  var connected: Set<String> = []
  /// Folders that have the extension (its storage is there), connected right now or not.
  var installed: Set<String> = []
  /// Chrome is running (an installed extension can only connect then).
  var chromeRunning = true
  /// Folders where "Add extension" was clicked (shown as "Waiting…" until they connect).
  var requested: Set<String> = []
  var storeLive = ChromeHelper.storeLive

  // Arc
  var plan: ArcImportPlan?
  enum ArcChoice: Hashable { case everything, choose, fresh }
  var arcChoice: ArcChoice = .everything
  var imported: Int?

  // Preferences
  var openAtLogin = true
  var autoUpdate = true
  var engine = UserDefaults.standard.string(forKey: "searchEngine") ?? "Google"
  var archiveAfter = UserDefaults.standard.integer(forKey: "archiveAfterHours")
  /// The preferences page was shown, so its choices (including the defaults) apply.
  var sawPreferences = false

  /// What the buttons do (the app wires these; offscreen renders leave them empty).
  var addExtension: (String) -> Void = { _ in }
  var applyChrome: ([ChromeProfiles.Info]) -> Void = { _ in }
  var importArc: (ArcImportPlan) -> Int = { _ in 0 }
  var finish: (_ openSettings: Bool) -> Void = { _ in }
  var pageChanged: (OnboardingPage) -> Void = { _ in }

  init(flow: Onboarding, hasChrome: Bool, chromeProfiles: [ChromeProfiles.Info], plan: ArcImportPlan?) {
    self.flow = flow
    self.hasChrome = hasChrome
    self.chromeProfiles = chromeProfiles
    picked = Set(chromeProfiles.map(\.folder))
    self.plan = plan
  }

  var page: OnboardingPage { flow.page }
  var pickedProfiles: [ChromeProfiles.Info] { chromeProfiles.filter { picked.contains($0.folder) } }

  /// The sidebar profile key for a Chrome folder (an existing profile bound to it keeps its own key).
  var keyForFolder: (String) -> String = { $0 }
  /// Where imported Spaces can go: the picked Chrome profiles.
  var targets: [(key: String, name: String)] { pickedProfiles.map { (keyForFolder($0.folder), $0.name) } }

  func move(_ change: () -> Void) {
    let before = flow.index
    change()
    forward = flow.index >= before
    pageChanged(flow.page)
  }

  /// The main button: does the page's job (apply the profiles, import), then moves on.
  func primary() {
    switch page {
    case .chrome: applyChrome(pickedProfiles)
    case .arc:
      if let plan, imported == nil {
        var p = plan
        switch arcChoice {
        case .everything: p.includeAll(true)
        case .fresh: p.includeAll(false)
        case .choose: break
        }
        imported = importArc(p)
      }
    case .done: finish(false); return
    default: break
    }
    move { flow.next() }
  }

  /// The small button under the main one: skip this step (setup) or the rest of the tour.
  var secondaryTitle: String? {
    switch page {
    case .welcome: "Skip setup"
    case .browsers, .preferences: nil
    case .chrome, .arc: "Skip this step"
    case .done: "Open Settings"
    default: "Skip tour"
    }
  }
  func secondary() {
    switch page {
    case .welcome: finish(false)
    case .done: finish(true)
    case .chrome, .arc: move { flow.next() }
    default: move { flow.skipTour() }
    }
  }

  var primaryTitle: String {
    switch page {
    case .welcome: return "Get started"
    case .chrome: return picked.isEmpty ? "Continue without Chrome" : "Use \(picked.count == 1 ? "this profile" : "these \(picked.count) profiles")"
    case .arc:
      if imported != nil { return "Continue" }
      guard let plan else { return "Continue" }
      switch arcChoice {
      case .everything: return plan.nothingNew ? "Continue" : "Import \(plan.newSpaces) Space\(plan.newSpaces == 1 ? "" : "s")"
      case .choose: let n = plan.selected.count; return n == 0 ? "Continue without importing" : "Import \(n) Space\(n == 1 ? "" : "s")"
      case .fresh: return "Start fresh"
      }
    case .done: return "Start using Sidekick"
    default: return "Continue"
    }
  }
}

// MARK: - Window

/// The welcome window and the one-time "What's new" card. Dark, like the sidebar; centered; closing it with ×
/// counts as "Skip" (the app is left usable: an empty Home Space at least).
@MainActor final class OnboardingWindow: NSObject, NSWindowDelegate {
  private var window: NSWindow?
  private(set) var model: OnboardingModel?
  var onClose: () -> Void = {}

  var isOpen: Bool { window?.isVisible == true }

  func show(_ model: OnboardingModel) {
    self.model = model
    let w = window ?? makeWindow(size: OnboardingView.size)
    w.contentView = NSHostingView(rootView: OnboardingView(model: model))
    place(w)
    if AppDelegate.headless { w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderBack(nil); return } // tests: never on screen
    w.makeKeyAndOrderFront(nil)
    if !AppDelegate.testing { NSApp.activate() } // test runs never take focus from what the user is doing
    window = w
  }

  func showWhatsNew(tour: @escaping () -> Void, done: @escaping () -> Void) {
    let w = makeWindow(size: WhatsNewCard.size)
    w.contentView = NSHostingView(rootView: WhatsNewCard(tour: { [weak self] in self?.close(); tour() },
                                                          done: { [weak self] in self?.close(); done() }))
    place(w)
    w.makeKeyAndOrderFront(nil)
    NSApp.activate()
    window = w
  }

  /// Centered on the active sidebar's screen (not wherever the mouse is).
  var screen: () -> NSRect? = { NSScreen.screens.first?.visibleFrame }
  private func place(_ w: NSWindow) {
    guard let v = screen() else { w.center(); return }
    w.setFrameOrigin(NSPoint(x: v.midX - w.frame.width / 2, y: v.midY - w.frame.height / 2))
  }

  func close() { window?.delegate = nil; window?.close(); window = nil; model = nil }

  private func makeWindow(size: CGSize) -> NSWindow {
    let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView],
                     backing: .buffered, defer: false)
    w.titlebarAppearsTransparent = true
    w.titleVisibility = .hidden
    w.title = "Welcome to Sidekick Sidebar"
    w.isMovableByWindowBackground = true
    w.isReleasedWhenClosed = false
    w.appearance = NSAppearance(named: .darkAqua)
    w.backgroundColor = NSColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1)
    w.delegate = self
    for note in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
      NotificationCenter.default.addObserver(forName: note, object: w, queue: .main) { [weak self, weak w] _ in
        MainActor.assumeIsolated { self?.model?.visible = (w?.occlusionState.contains(.visible) ?? false) && (w?.isKeyWindow ?? false) }
      }
    }
    return w
  }

  func windowWillClose(_ notification: Notification) { window = nil; model = nil; onClose() }
}

// MARK: - Look

enum Welcome {
  static let denim = Color(red: 0.27, green: 0.42, blue: 0.75)
  static let denimDeep = Color(red: 0.20, green: 0.32, blue: 0.62)
  static let sun = Color(red: 0.96, green: 0.76, blue: 0.30)
  static let ink = Color(red: 0.07, green: 0.08, blue: 0.11)
  static let panel = Color(red: 0.11, green: 0.12, blue: 0.16)
  static let line = Color.white.opacity(0.09)
  static let good = Color(red: 0.42, green: 0.82, blue: 0.55)

  static var appIcon: NSImage {
    if let app = NSImage(named: "AppIcon") ?? Bundle.main.image(forResource: "AppIcon") { return app }
    #if DEBUG // `swift run` and offscreen renders have no bundle: the repo's copy
    let repo = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/AppIcon.icns")
    if let icon = NSImage(contentsOf: repo) { return icon }
    #endif
    return NSApp.applicationIconImage
  }
}

struct WelcomeBackground: View {
  var body: some View {
    ZStack {
      Welcome.ink
      RadialGradient(colors: [Welcome.denim.opacity(0.38), .clear], center: UnitPoint(x: 0.12, y: 0.0), startRadius: 0, endRadius: 520)
      RadialGradient(colors: [Welcome.sun.opacity(0.12), .clear], center: UnitPoint(x: 0.95, y: 1.0), startRadius: 0, endRadius: 460)
    }
    .ignoresSafeArea()
  }
}

struct PrimaryButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
      .frame(minWidth: 260).padding(.horizontal, 22).frame(height: 40)
      .background(Capsule().fill(LinearGradient(colors: [Welcome.denim, Welcome.denimDeep], startPoint: .top, endPoint: .bottom)))
      .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
      .shadow(color: Welcome.denim.opacity(0.45), radius: configuration.isPressed ? 4 : 12, y: 4)
      .scaleEffect(configuration.isPressed ? 0.98 : 1)
      .contentShape(Capsule())
  }
}

struct SmallButtonStyle: ButtonStyle {
  var tint: Color = .white
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
      .padding(.horizontal, 12).frame(height: 26)
      .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.18 : 0.1)))
      .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
      .contentShape(Capsule())
  }
}

// MARK: - The welcome

struct OnboardingView: View {
  @Bindable var model: OnboardingModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var focused: Bool
  static let size = CGSize(width: 820, height: 690)

  var body: some View {
    let p = model.page
    ZStack {
      WelcomeBackground()
      VStack(spacing: 0) {
        Group {
          OnboardingStage(model: model)
            .frame(width: 740, height: 360)
            .padding(.top, 38)
          PageDots(count: model.flow.pages.count, index: model.flow.index) { i in
            go(model.flow.pages[i])
          }
          .padding(.top, 18)
          VStack(spacing: 9) {
            Text(title(p)).font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
            Text(text(p)).font(.system(size: 14)).foregroundStyle(.white.opacity(0.66)).multilineTextAlignment(.center)
              .lineSpacing(2).frame(maxWidth: 600).fixedSize(horizontal: false, vertical: true)
          }
          .padding(.top, 14)
          .accessibilityElement(children: .combine)
        }
        .id(p)
        .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: model.forward ? .trailing : .leading).combined(with: .opacity),
                                                           removal: .opacity))
        Spacer(minLength: 12)
        Button(model.primaryTitle) { withAnimation(animation) { model.primary() } }
          .buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
        HStack(spacing: 20) {
          if !model.flow.isFirst { Button("Back") { withAnimation(animation) { model.move { model.flow.back() } } } }
          if let s = model.secondaryTitle { Button(s) { withAnimation(animation) { model.secondary() } } }
        }
        .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.55))
        .frame(height: 36)
        .padding(.bottom, 12)
      }
    }
    .foregroundStyle(.white)
    .frame(width: Self.size.width, height: Self.size.height)
    .environment(\.colorScheme, .dark)
    .environment(\.demoVisible, model.visible)
    // Return = the main button, ← / → = back and next, Esc = skip this step.
    .focusable().focusEffectDisabled().focused($focused)
    .onKeyPress(.rightArrow) { if !model.flow.isLast { withAnimation(animation) { model.move { model.flow.next() } } }; return .handled }
    .onKeyPress(.leftArrow) { withAnimation(animation) { model.move { model.flow.back() } }; return .handled }
    .onKeyPress(.escape) { if model.secondaryTitle != nil, !model.flow.isLast { withAnimation(animation) { model.secondary() } }; return .handled }
    .onAppear { focused = true }
  }

  private var animation: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.38) }
  private func go(_ p: OnboardingPage) { withAnimation(animation) { model.move { model.flow.go(to: p) } } }

  func title(_ p: OnboardingPage) -> String {
    switch p {
    case .welcome: "Welcome to Sidekick Sidebar"
    case .browsers: "Your browsers"
    case .chrome: "Your Chrome profiles"
    case .arc: model.imported != nil ? "Your Arc Spaces are here" : "Bring your Arc Spaces"
    case .tourSidebar: "Show and hide with ⌘S"
    case .tourCommandBar: "⌘T for everything"
    case .tourPins: "Pin it, keep it"
    case .tourLibrary: "Library and Air Traffic Control"
    case .tourPause: "Pause any time"
    case .preferences: "A few choices"
    case .done: "You're all set"
    }
  }

  func text(_ p: OnboardingPage) -> String {
    switch p {
    case .welcome:
      "The Arc sidebar you know, beside Chrome: Spaces, pinned tabs, folders and Favorites. Everything stays on your Mac. Setup takes about a minute."
    case .browsers:
      model.hasChrome
        ? "Sidekick isn't a browser. Your pages open in Chrome, each in a clean window without a tab bar. Chrome needs a small extension."
        : "Sidekick isn't a browser: it needs Google Chrome, which isn't on this Mac yet. Install Chrome, then add it in Settings › Profiles."
    case .chrome:
      model.storeLive
        ? "Tick the profiles you want in the sidebar and add the extension to each. Each profile keeps its own Spaces."
        : "Tick the profiles you want in the sidebar. Each profile keeps its own Spaces. The Chrome extension is waiting for Google's review: we'll remind you when it's out."
    case .arc:
      model.imported.map { n in n == 0 ? "Nothing new to add. You can import from Arc any time in Settings › Advanced."
                                     : "Added \(n) Space\(n == 1 ? "" : "s") from Arc. Arc itself was only read, never changed." }
        ?? "Import everything, choose Spaces and where each goes, or start fresh. Importing only adds; Arc isn't changed."
    case .tourSidebar:
      "⌘S hides the sidebar and gives the page the full width; ⌘S brings it back. Swipe with two fingers on the sidebar to switch Spaces."
    case .tourCommandBar:
      "Search your tabs across every Space, type an address or search the web. ⌘L edits the current tab's address."
    case .tourPins:
      "Drag a tab above the line to pin it: pinned tabs stay, Today tabs tidy themselves away. ⌘1 to ⌘9 open your Favorites."
    case .tourLibrary:
      "The Library shows every Space side by side: drag tabs between them. Air Traffic Control sends links from Mail, Slack and other apps to the right Space."
    case .tourPause:
      "⌃⌥⌘S puts your tabs back in a normal Chrome window instantly, and back in the sidebar when you resume. You can import from Arc any time in Settings."
    case .preferences:
      "You can change any of these later in Settings."
    case .done:
      "Replay this welcome any time from Help › Welcome & Tour, the Library or Settings."
    }
  }
}

/// Page dots: the current one stretches into a capsule. Each is a button ("Page 3 of 10").
struct PageDots: View {
  let count: Int, index: Int
  let go: (Int) -> Void
  var body: some View {
    HStack(spacing: 7) {
      ForEach(0..<count, id: \.self) { i in
        Button { go(i) } label: {
          Capsule().fill(i == index ? AnyShapeStyle(Welcome.sun) : AnyShapeStyle(Color.white.opacity(0.2)))
            .frame(width: i == index ? 22 : 7, height: 7).padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Page \(i + 1) of \(count)")
        .accessibilityAddTraits(i == index ? .isSelected : [])
      }
    }
    .animation(.spring(duration: 0.3), value: index)
  }
}

// MARK: - The stage: a demo, or the page's setup controls

struct OnboardingStage: View {
  @Bindable var model: OnboardingModel
  var body: some View {
    Group {
      switch model.page {
      case .welcome: DemoFrame { WelcomeDemo() }
      case .browsers: DemoFrame { BrowsersPanel(model: model) }
      case .chrome: SetupFrame { ChromePanel(model: model) }
      case .arc: SetupFrame { ArcPanel(model: model) }
      case .tourSidebar: DemoFrame { SidebarDemo() }
      case .tourCommandBar: DemoFrame { CommandBarDemo() }
      case .tourPins: DemoFrame { PinsDemo() }
      case .tourLibrary: DemoFrame { LibraryDemo() }
      case .tourPause: DemoFrame { PauseDemo() }
      case .preferences: SetupFrame { PreferencesPanel(model: model) }
      case .done: DemoFrame { DonePanel(model: model) }
      }
    }
  }
}

/// A rounded screen the demos play in.
struct DemoFrame<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    ZStack {
      LinearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.22), Color(red: 0.09, green: 0.10, blue: 0.14)], startPoint: .top, endPoint: .bottom)
      content
    }
    .frame(width: 740, height: 360)
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Welcome.line, lineWidth: 1))
    .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
  }
}

/// A plain panel for pages with choices (lists, switches).
struct SetupFrame<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    content
      .frame(width: 740, height: 360)
      .background(Welcome.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Welcome.line, lineWidth: 1))
      .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
  }
}

// MARK: - Browsers

struct BrowsersPanel: View {
  let model: OnboardingModel
  var body: some View {
    HStack(spacing: 22) {
      BrowserCard(name: "Chrome", symbol: "globe", found: model.hasChrome,
                  detail: model.hasChrome ? "\(model.chromeProfiles.count) profile\(model.chromeProfiles.count == 1 ? "" : "s") found · needs the Sidekick extension"
                                          : "Not on this Mac. Sidekick needs Chrome: install it, then add it in Settings › Profiles.")
    }
    .padding(30)
    .accessibilityElement(children: .contain)
  }
}

struct BrowserCard: View {
  let name: String, symbol: String, found: Bool, detail: String
  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: symbol).font(.system(size: 46, weight: .light))
        .foregroundStyle(found ? AnyShapeStyle(LinearGradient(colors: [Welcome.sun, Welcome.denim], startPoint: .topLeading, endPoint: .bottomTrailing))
                               : AnyShapeStyle(Color.white.opacity(0.3)))
      Text(name).font(.system(size: 18, weight: .semibold))
      Label(found ? "Found" : "Not installed", systemImage: found ? "checkmark.circle.fill" : "minus.circle")
        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(found ? Welcome.good : .white.opacity(0.5))
      Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center).frame(width: 240)
    }
    .frame(width: 300, height: 260)
    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Welcome.line, lineWidth: 1))
    .accessibilityElement(children: .combine)
  }
}

// MARK: - Chrome profiles

struct ChromePanel: View {
  @Bindable var model: OnboardingModel
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("\(model.chromeProfiles.count) Chrome profile\(model.chromeProfiles.count == 1 ? "" : "s")").font(.system(size: 13, weight: .semibold))
        Spacer()
        if !model.storeLive, model.chromeProfiles.contains(where: { !model.installed.contains($0.folder) && !model.connected.contains($0.folder) }) {
          Label("Extension coming soon", systemImage: "hourglass").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Welcome.sun)
        }
      }
      .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 10)
      ScrollView {
        VStack(spacing: 8) {
          ForEach(model.chromeProfiles) { p in ProfileRow(model: model, profile: p) }
        }
        .padding(.horizontal, 18).padding(.bottom, 10)
      }
      .scrollIndicators(.automatic)
      Text("Use a profile later? Add the extension to it in Chrome any time: it shows up with its own Spaces.")
        .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45)).padding(.horizontal, 22).padding(.bottom, 14)
    }
  }
}

struct ProfileRow: View {
  @Bindable var model: OnboardingModel
  let profile: ChromeProfiles.Info
  var body: some View {
    let on = model.picked.contains(profile.folder)
    HStack(spacing: 12) {
      Toggle("", isOn: Binding(get: { on }, set: { v in if v { model.picked.insert(profile.folder) } else { model.picked.remove(profile.folder) } }))
        .toggleStyle(.checkbox).labelsHidden()
        .accessibilityLabel("Use \(profile.name)")
      Avatar(name: profile.name, color: profile.color)
      VStack(alignment: .leading, spacing: 2) {
        Text(profile.name).font(.system(size: 13.5, weight: .semibold))
        Text(profile.folder).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
      }
      Spacer()
      status
    }
    .padding(.horizontal, 12).frame(height: 54)
    .background(.white.opacity(on ? 0.07 : 0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Welcome.line, lineWidth: 1))
    .opacity(on ? 1 : 0.6)
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder private var status: some View {
    if model.connected.contains(profile.folder) {
      Label("Connected", systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Welcome.good)
        .accessibilityLabel("\(profile.name): extension connected")
    } else if model.installed.contains(profile.folder), !model.chromeRunning {
      // The extension is there, but Chrome is closed: nothing to wait for until it's opened.
      Text("Open Chrome to connect").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
        .accessibilityLabel("\(profile.name): extension added; open Chrome to connect")
    } else if model.installed.contains(profile.folder) {
      // The extension is there; it connects on its own (at once when this Chrome profile is used).
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Extension added · connecting…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
      }
      .accessibilityElement(children: .combine).accessibilityLabel("\(profile.name): extension added, connecting")
    } else if !model.storeLive {
      Text("Coming soon").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.5))
        .padding(.horizontal, 10).frame(height: 24).background(.white.opacity(0.06), in: Capsule())
    } else if model.requested.contains(profile.folder) {
      HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text("Waiting…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
        Button("Open again") { model.addExtension(profile.folder) }.buttonStyle(SmallButtonStyle())
      }
      .accessibilityElement(children: .combine).accessibilityLabel("\(profile.name): waiting for the extension")
    } else {
      Button("Add extension") { model.requested.insert(profile.folder); model.picked.insert(profile.folder); model.addExtension(profile.folder) }
        .buttonStyle(SmallButtonStyle(tint: Welcome.sun))
        .accessibilityLabel("Add the extension to \(profile.name)")
    }
  }
}

/// Chrome-style round avatar: the profile's colour and initial.
struct Avatar: View {
  let name: String, color: NSColor?
  var body: some View {
    let c = color.map(Color.init(nsColor:)) ?? Self.palette[abs(name.hashValue) % Self.palette.count]
    Text(String(name.prefix(1)).uppercased()).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
      .frame(width: 32, height: 32).background(Circle().fill(c))
      .accessibilityHidden(true)
  }
  static let palette: [Color] = [Welcome.denim, Color(red: 0.85, green: 0.42, blue: 0.35), Color(red: 0.35, green: 0.66, blue: 0.48),
                                 Color(red: 0.62, green: 0.45, blue: 0.80), Color(red: 0.86, green: 0.62, blue: 0.25)]
}

// MARK: - Arc

struct ArcPanel: View {
  @Bindable var model: OnboardingModel
  var body: some View {
    if let plan = model.plan {
      VStack(alignment: .leading, spacing: 12) {
        if let n = model.imported { importedSummary(n, plan) } else {
          summary(plan)
          HStack(spacing: 10) {
            choice(.everything, "Import everything", plan.nothingNew ? "Already imported" : "\(plan.newSpaces) Space\(plan.newSpaces == 1 ? "" : "s") into your profiles", "square.and.arrow.down.on.square")
            choice(.choose, "Choose…", "Pick Spaces and their profiles", "checklist")
            choice(.fresh, "Start fresh", "Nothing from Arc; import later", "sparkles")
          }
          if model.arcChoice == .choose { chooser(plan) } else { spaceStrip(plan) }
        }
      }
      .padding(20)
    }
  }

  private func summary(_ plan: ArcImportPlan) -> some View {
    let tabs = plan.choices.map { $0.pinned + $0.today }.reduce(0, +), folders = plan.choices.map(\.folders).reduce(0, +)
    return Text("Found in Arc: \(plan.choices.count) Spaces · \(tabs) tabs · \(folders) folders · \(plan.favorites) favorites · \(plan.rules) link rules")
      .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.7))
  }

  private func choice(_ c: OnboardingModel.ArcChoice, _ title: String, _ detail: String, _ symbol: String) -> some View {
    let on = model.arcChoice == c
    return Button { withAnimation(.easeOut(duration: 0.2)) { model.arcChoice = c } } label: {
      HStack(spacing: 10) {
        Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(on ? Welcome.sun : .white.opacity(0.6)).frame(width: 24)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.system(size: 13, weight: .semibold))
          Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
        }
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 54)
      .background(.white.opacity(on ? 0.1 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Welcome.sun.opacity(0.8) : Welcome.line, lineWidth: on ? 1.5 : 1))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  /// The Spaces as Arc showed them: colour, icon, name, tab count.
  private func spaceStrip(_ plan: ArcImportPlan) -> some View {
    ScrollView {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
        ForEach(plan.choices) { c in
          HStack(spacing: 8) {
            SpaceBadge(space: c.space)
            VStack(alignment: .leading, spacing: 1) {
              Text(c.space.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
              Text(c.alreadyHere ? "Already here" : "\(c.pinned + c.today) tabs · \(model.name(of: c.target))")
                .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
          }
          .padding(8).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
          .opacity(model.arcChoice == .fresh || c.alreadyHere ? 0.45 : 1)
          .accessibilityElement(children: .combine)
        }
      }
    }
  }

  private func chooser(_ plan: ArcImportPlan) -> some View {
    ScrollView {
      VStack(spacing: 6) {
        ForEach(plan.choices) { c in
          HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { c.include && !c.alreadyHere }, set: { model.plan?.set(c.id, include: $0) }))
              .toggleStyle(.checkbox).labelsHidden().disabled(c.alreadyHere).accessibilityLabel("Import \(c.space.title)")
            SpaceBadge(space: c.space)
            VStack(alignment: .leading, spacing: 1) {
              Text(c.space.title).font(.system(size: 12.5, weight: .semibold))
              Text(c.alreadyHere ? "Already here" : "\(c.pinned) pinned · \(c.today) today · \(c.folders) folder\(c.folders == 1 ? "" : "s")")
                .font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            Picker("", selection: Binding(get: { c.target }, set: { model.plan?.set(c.id, target: $0) })) {
              ForEach(model.targets, id: \.key) { Text($0.name).tag($0.key) }
            }
            .labelsHidden().frame(width: 170).disabled(c.alreadyHere)
            .accessibilityLabel("Profile for \(c.space.title)")
          }
          .padding(.horizontal, 10).frame(height: 44)
          .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
      }
    }
  }

  private func importedSummary(_ n: Int, _ plan: ArcImportPlan) -> some View {
    VStack(spacing: 14) {
      Spacer()
      Image(systemName: n > 0 ? "checkmark.seal.fill" : "tray").font(.system(size: 44)).foregroundStyle(n > 0 ? Welcome.good : .white.opacity(0.5))
      Text(n > 0 ? "\(n) Space\(n == 1 ? "" : "s") added" : "Nothing imported").font(.system(size: 18, weight: .semibold))
      HStack(spacing: 8) {
        ForEach(plan.choices.filter { $0.include || $0.alreadyHere }.prefix(6)) { c in SpaceBadge(space: c.space) }
      }
      Spacer()
    }
    .frame(maxWidth: .infinity)
  }
}

extension OnboardingModel {
  func name(of key: String) -> String { targets.first { $0.key == key }?.name ?? key }
}

/// An Arc Space's colour and icon, like the sidebar's bottom bar.
struct SpaceBadge: View {
  let space: Space
  var body: some View {
    let c = space.color.map { Color(red: $0.r, green: $0.g, blue: $0.b) } ?? Color(white: 0.5)
    SpaceIcon(name: space.icon).font(.system(size: 12)).foregroundStyle(.white)
      .frame(width: 28, height: 28)
      .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(c.opacity(0.9)))
      .accessibilityHidden(true)
  }
}

// MARK: - Preferences

struct PreferencesPanel: View {
  @Bindable var model: OnboardingModel
  var body: some View {
    VStack(spacing: 0) {
      row("power", "Open Sidekick when I log in", "Your sidebar is ready when you are.") {
        Toggle("", isOn: $model.openAtLogin).toggleStyle(.switch).labelsHidden().accessibilityLabel("Open at login")
      }
      Divider().overlay(Welcome.line)
      row("arrow.down.circle", "Check for updates automatically", "Once a day. You're asked before anything installs.") {
        Toggle("", isOn: $model.autoUpdate).toggleStyle(.switch).labelsHidden().accessibilityLabel("Check for updates automatically")
      }
      Divider().overlay(Welcome.line)
      row("magnifyingglass", "Search engine", "For searches typed in the command bar.") {
        Picker("", selection: $model.engine) { ForEach(CommandSearch.engines, id: \.name) { Text($0.name).tag($0.name) } }
          .labelsHidden().frame(width: 150).accessibilityLabel("Search engine")
      }
      Divider().overlay(Welcome.line)
      row("archivebox", "Archive Today tabs after", "Like Arc: unpinned tabs you haven't looked at tidy themselves away.") {
        Picker("", selection: $model.archiveAfter) {
          Text("Never").tag(0); Text("12 hours").tag(12); Text("24 hours").tag(24); Text("7 days").tag(168); Text("30 days").tag(720)
        }
        .labelsHidden().frame(width: 150).accessibilityLabel("Archive Today tabs after")
      }
    }
    .padding(.horizontal, 26).padding(.vertical, 14)
  }

  private func row<C: View>(_ icon: String, _ title: String, _ note: String, @ViewBuilder _ control: () -> C) -> some View {
    HStack(spacing: 14) {
      Image(systemName: icon).font(.system(size: 16)).foregroundStyle(Welcome.sun).frame(width: 26)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13.5, weight: .semibold))
        Text(note).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5))
      }
      Spacer()
      control()
    }
    .frame(height: 76)
    .accessibilityElement(children: .contain)
  }
}

// MARK: - Done

struct DonePanel: View {
  let model: OnboardingModel
  var body: some View {
    HStack(spacing: 34) {
      Image(nsImage: Welcome.appIcon).resizable().frame(width: 150, height: 150).shadow(color: .black.opacity(0.4), radius: 18, y: 8)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 12) {
        ForEach(lines, id: \.text) { l in
          Label { Text(l.text).font(.system(size: 13.5)) } icon: {
            Image(systemName: l.done ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(l.done ? Welcome.good : .white.opacity(0.45))
          }
        }
      }
      .frame(width: 380, alignment: .leading)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var lines: [(text: String, done: Bool)] {
    var out: [(String, Bool)] = []
    let picked = model.pickedProfiles
    if model.hasChrome {
      if picked.isEmpty { out.append(("Chrome: not used for now", false)) }
      else {
        let on = picked.filter { model.connected.contains($0.folder) }.count
        let added = picked.filter { model.installed.contains($0.folder) || model.connected.contains($0.folder) }.count
        out.append(("Chrome: \(picked.count) profile\(picked.count == 1 ? "" : "s"), \(on) connected", on == picked.count))
        if added > on { out.append((model.chromeRunning ? "\(added - on) more ha\(added - on == 1 ? "s" : "ve") the extension and will connect when used" : "Open Chrome to connect \(added - on == 1 ? "it" : "them")", false)) }
        if added < picked.count { out.append((model.storeLive ? "Add the extension in Settings › Profiles when you're ready" : "The Chrome extension is coming soon: we'll remind you", false)) }
      }
    }
    if let n = model.imported { out.append((n > 0 ? "Arc: \(n) Space\(n == 1 ? "" : "s") imported" : "Arc: nothing imported", n > 0)) }
    out.append((model.openAtLogin ? "Opens when you log in" : "Doesn't open at login", model.openAtLogin))
    out.append(("Pause any time with ⌃⌥⌘S", true))
    return out
  }
}

// MARK: - What's new (people who used the app before the welcome existed)

struct WhatsNewCard: View {
  let tour: () -> Void, done: () -> Void
  static let size = CGSize(width: 480, height: 400)
  var body: some View {
    ZStack {
      WelcomeBackground()
      VStack(spacing: 14) {
        Image(nsImage: Welcome.appIcon).resizable().frame(width: 84, height: 84).accessibilityHidden(true).padding(.top, 34)
        Text("What's new in Sidekick").font(.system(size: 22, weight: .bold))
        VStack(alignment: .leading, spacing: 12) {
          Label { Text("**Pause** with ⌃⌥⌘S: your tabs go back to a normal Chrome window, and return when you resume.") } icon: {
            Image(systemName: "pause.circle.fill").foregroundStyle(Welcome.sun)
          }
          Label { Text("**Welcome & Tour**: set up Chrome profiles, import more from Arc, and see the shortcuts. Any time from Help.") } icon: {
            Image(systemName: "sparkles").foregroundStyle(Welcome.sun)
          }
        }
        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)).frame(width: 380)
        Spacer()
        Button("Take the tour", action: tour).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
        Button("Got it", action: done).buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.55))
          .keyboardShortcut(.cancelAction).padding(.bottom, 18)
      }
    }
    .foregroundStyle(.white)
    .frame(width: Self.size.width, height: Self.size.height)
    .environment(\.colorScheme, .dark)
  }
}
