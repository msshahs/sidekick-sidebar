import AppKit
import ServiceManagement
import SidebarCore
import SwiftUI

/// Arc's Settings window (Arc › Settings…, ⌘,): a toolbar of tabs over one page each. We keep the tabs that
/// mean something for a sidebar that drives other browsers: General, Profiles, Links, Shortcuts, Advanced.
/// Also reachable from the gear in the Library, since the sidebar never shows a menu bar of its own.
@MainActor enum SettingsWindow {
  enum Tab: Int { case general, profiles, links, shortcuts, advanced }
  private static var window: NSWindow?
  private static var tabs: NSTabViewController?
  /// Profile ids of the Chrome profiles connected right now (for the "Connected" label).
  static var connected: () -> Set<String> = { [] }
  /// The user picked which Chrome profile a sidebar profile is: open it and link to it.
  static var linkChromeFolder: (_ key: String, _ folder: String) -> Void = { _, _ in }
  /// Profiles › Delete All Spaces…: the app deletes them and keeps every other sidebar window on its own Space.
  static var deleteProfileSpaces: (_ state: SidebarState, _ key: String) -> Void = { state, key in state.deleteAllSpaces(ofProfile: key) }
  /// Advanced › Reset Everything…
  static var resetEverything: () -> Void = {}

  /// Opens Settings on `tab`, or on the tab used last time (like Arc).
  static func show(_ state: SidebarState, tab: Tab? = nil) {
    if window == nil {
      let t = NSTabViewController()
      t.tabStyle = .toolbar // Arc's look: icons with labels in the title bar
      func add(_ title: String, _ symbol: String, _ view: some View) {
        // One fixed size for every tab, like Arc's 684-wide window; pages start at the top.
        let vc = NSHostingController(rootView: ScrollView { view }.frame(width: 684, height: 560, alignment: .top))
        vc.sizingOptions = []
        vc.view.frame = NSRect(x: 0, y: 0, width: 684, height: 560)
        vc.title = title // shown as the window title, like Arc ("General", "Links"…)
        let item = NSTabViewItem(viewController: vc)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        t.addTabViewItem(item)
      }
      add("General", "gearshape", GeneralSettings(state: state))
      add("Profiles", "person.crop.circle", ProfileSettings(state: state))
      add("Links", "link", LinkSettings(state: state))
      add("Shortcuts", "command", ShortcutSettings())
      add("Advanced", "slider.horizontal.3", AdvancedSettings(state: state))
      let w = NSWindow(contentViewController: t)
      w.setContentSize(NSSize(width: 684, height: 560))
      w.styleMask = [.titled, .closable]
      w.isReleasedWhenClosed = false
      window = w; tabs = t
    }
    if let tab { tabs?.selectedTabViewItemIndex = tab.rawValue }
    window?.center()
    NSApp.activate()
    window?.makeKeyAndOrderFront(nil)
  }
}

/// One Arc settings row: icon, label, then the control on the right.
private struct SettingRow<Control: View>: View {
  let icon: String, label: String
  var note: String? = nil
  @ViewBuilder let control: Control
  var body: some View {
    HStack(alignment: .center, spacing: 10) {
      Image(systemName: icon).font(.system(size: 12)).frame(width: 16).foregroundStyle(.secondary)
      VStack(alignment: .leading, spacing: 2) {
        Text(label).font(.system(size: 13))
        if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }
      }
      Spacer(minLength: 20)
      control
    }
    .padding(.vertical, 8)
  }
}

private struct Page<Content: View>: View {
  @ViewBuilder let content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 4) { content }
      .padding(.horizontal, 64).padding(.vertical, 28)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

// MARK: General

struct GeneralSettings: View {
  let state: SidebarState
  @AppStorage("paused") private var paused = false
  @State private var atLogin = SMAppService.mainApp.status == .enabled
  @State private var autoUpdate: Bool? // mirrors Sparkle's setting so the switch redraws
  var body: some View {
    Page {
      SettingRow(icon: "power", label: "Open the sidebar when I log in") {
        Toggle("", isOn: $atLogin).toggleStyle(.switch).labelsHidden()
          .onChange(of: atLogin) { _, on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { atLogin = SMAppService.mainApp.status == .enabled } // e.g. a development build outside /Applications
          }
      }
      Divider()
      SettingRow(icon: "sparkles", label: "Welcome & Tour", note: "Set up Chrome profiles, import from Arc and see the shortcuts again.") {
        Button("Show") { state.onWelcome?() }
      }
      Divider()
      SettingRow(icon: "pause.circle", label: "Pause Sidekick Sidebar",
                 note: "Puts your tabs back in a normal Chrome window, with the tab bar. ⌃⌥⌘S pauses and resumes from anywhere.") {
        Toggle("", isOn: Binding(get: { paused }, set: { state.onPause?($0) })).toggleStyle(.switch).labelsHidden()
      }
      if let updater = AppDelegate.updater?.updater {
        Divider()
        SettingRow(icon: "arrow.down.circle", label: "Check for updates automatically", note: "Once a day. You are asked before an update installs.") {
          Toggle("", isOn: Binding(get: { autoUpdate ?? updater.automaticallyChecksForUpdates },
                                   set: { updater.automaticallyChecksForUpdates = $0; autoUpdate = $0 }))
            .toggleStyle(.switch).labelsHidden()
        }
      }
      Divider()
      Text("Manage your default search engine and Auto-Archive in Profile settings.")
        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 10)
    }
  }
}

// MARK: Profiles

struct ProfileSettings: View {
  @Bindable var state: SidebarState
  @State private var selected: String?
  @State private var confirmDelete: Profile?
  @AppStorage("searchEngine") private var engine = "Google"
  @AppStorage("archiveAfterHours") private var archiveAfter = 0
  private let chrome = ChromeProfiles.list()

  var body: some View {
    let all = state.profiles
    let pick = all.first { $0.key == selected } ?? all.first
    Page {
      Text("Profiles keep your Spaces separate: one set per Chrome profile. The sidebar shows the profile of the browser window in front.")
        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack(alignment: .top, spacing: 16) {
        List(selection: Binding(get: { pick?.key }, set: { selected = $0 })) {
          Section("Your Profiles") {
            ForEach(all) { p in
              VStack(alignment: .leading, spacing: 1) {
                Text(p.name).font(.system(size: 13, weight: .medium))
                Text("\(state.layout.spaces.filter { $0.profile == p.key }.count) Spaces · Chrome")
                  .font(.system(size: 11)).foregroundStyle(.secondary)
              }
              .tag(p.key)
            }
          }
        }
        .frame(width: 200, height: 190)
        if let p = pick {
          VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: Binding(get: { p.name }, set: { state.renameProfile(p.key, to: $0) }))
              .textFieldStyle(.roundedBorder).frame(width: 220)
            // Picking one opens that Chrome profile, and its window coming to the front links it to these Spaces.
            Picker("Chrome profile", selection: Binding(get: { p.chromeFolder ?? "" }, set: { folder in
              state.setChromeFolder(p.key, folder.isEmpty ? nil : folder)
              if !folder.isEmpty { SettingsWindow.linkChromeFolder(p.key, folder) }
            })) {
              Text("Not chosen").tag("")
              ForEach(chrome, id: \.folder) { c in Text(c.name).tag(c.folder) }
            }
            .frame(width: 320)
            Text(p.extensionID.map { SettingsWindow.connected().contains($0) ? "● Connected" : "Not connected right now" } ?? "Waiting for this Chrome profile to connect")
              .font(.system(size: 11)).foregroundStyle(.secondary)
            Button("Delete All Spaces…", role: .destructive) { confirmDelete = p }
              .padding(.top, 6)
              .help("Deletes every Space of this profile and leaves one empty Home. Their tabs go to the Archive.")
          }
        }
      }
      .padding(.vertical, 10)
      .confirmationDialog("Delete all of \u{201C}\(confirmDelete?.name ?? "")\u{201D} Spaces?",
                          isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
        Button("Delete All Spaces", role: .destructive) {
          if let p = confirmDelete { SettingsWindow.deleteProfileSpaces(state, p.key) }
          confirmDelete = nil
        }
      } message: {
        let n = state.layout.spaces.filter { $0.profile == confirmDelete?.key }.count
        Text("Its \(n) Space\(n == 1 ? "" : "s") go, and one empty Home is left. Their tabs move to the Archive (Library › Archived Tabs).")
      }
      Text("To add a Chrome profile: open that profile in Chrome and add the Sidekick Sidebar Bridge extension there. It shows up here with its own Spaces.")
        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Divider().padding(.vertical, 6)
      SettingRow(icon: "magnifyingglass", label: "Search engine") {
        Picker("", selection: $engine) { ForEach(CommandSearch.engines, id: \.name) { Text($0.name).tag($0.name) } }
          .labelsHidden().frame(width: 160)
      }
      SettingRow(icon: "archivebox", label: "Archive tabs after",
                 note: "Today tabs you haven't looked at go to the Archive. Pinned tabs and favorites stay.") {
        Picker("", selection: $archiveAfter) {
          Text("Never").tag(0); Text("12 hours").tag(12); Text("24 hours").tag(24); Text("7 days").tag(168); Text("30 days").tag(720)
        }
        .labelsHidden().frame(width: 160)
      }
    }
  }
}

// MARK: Links (Air Traffic Control)

struct LinkSettings: View {
  @Bindable var state: SidebarState
  @State private var showATC = false
  var body: some View {
    Page {
      Text("Air Traffic Control").font(.system(size: 15, weight: .semibold))
      Text("Choose where links open. A link you open from another app (Mail, Slack, Teams…) or type in the sidebar goes to the Space its rule names.")
        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Button("Air Traffic Control…") { showATC = true }.padding(.top, 8)
        .sheet(isPresented: $showATC) { AirTrafficControl(state: state) { showATC = false } }
    }
  }
}

/// Arc's Air Traffic Control sheet: "Link URL [Contains ▾] [text] [−]" / "↳ Open in [Space ▾]" per route,
/// "New Route" and "Close" on top, the default destination at the bottom. Changes save immediately.
struct AirTrafficControl: View {
  @Bindable var state: SidebarState
  let close: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Air Traffic Control").font(.system(size: 15, weight: .bold))
        Spacer()
        Button { state.rules.append(RoutingRule(hosts: [""], spaceID: state.space?.id)) } label: { Label("New Route", systemImage: "plus") }
        Button("Close", action: close).keyboardShortcut(.cancelAction)
      }
      .padding(16)
      Divider()
      ScrollView {
        VStack(spacing: 10) {
          if state.rules.isEmpty {
            Text("No routes yet. Add one with New Route.").foregroundStyle(.secondary).padding(30)
          }
          ForEach(Array(state.rules.indices), id: \.self) { i in
            if state.rules.indices.contains(i) { route(i) }
          }
        }
        .padding(16)
      }
      .frame(height: 300)
      Divider()
      HStack {
        Text("Default").font(.system(size: 13))
        Spacer()
        Text("Most Recent Space").font(.system(size: 13)).foregroundStyle(.secondary)
          .help("Links without a matching route open in the Space you're in.")
      }
      .padding(16)
    }
    .frame(width: 560)
  }

  private func binding<T>(_ i: Int, _ get: @escaping (RoutingRule) -> T, _ set: @escaping (inout RoutingRule, T) -> Void, _ empty: T) -> Binding<T> {
    Binding(get: { state.rules.indices.contains(i) ? get(state.rules[i]) : empty },
            set: { v in if state.rules.indices.contains(i) { set(&state.rules[i], v) } })
  }

  private func route(_ i: Int) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text("Link URL").font(.system(size: 13)).frame(width: 70, alignment: .leading)
        Picker("", selection: binding(i, { $0.exact == true }, { $0.exact = $1 ? true : nil }, false)) {
          Text("Contains").tag(false); Text("Is equal to").tag(true)
        }
        .labelsHidden().frame(width: 110)
        TextField("e.g. dropbox.com", text: binding(i, { $0.hosts.joined(separator: ", ") },
                                                  { $0.hosts = $1.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } }, ""))
          .textFieldStyle(.roundedBorder)
        Button { state.rules.remove(at: i) } label: { Image(systemName: "minus.circle") }
          .buttonStyle(.borderless).help("Remove this route")
      }
      HStack(spacing: 8) {
        Label("Open in", systemImage: "arrow.turn.down.right").font(.system(size: 13)).frame(width: 186, alignment: .trailing)
        Picker("", selection: binding(i, { $0.spaceID ?? "" }, { $0.spaceID = $1.isEmpty ? nil : $1 }, "")) {
          Text("Most Recent Space").tag("")
          ForEach(state.profiles) { p in
            Section(p.name) {
              ForEach(state.layout.spaces.filter { $0.profile == p.key }, id: \.id) { s in Text(s.title).tag(s.id) }
            }
          }
        }
        .labelsHidden().frame(width: 200)
        Spacer()
      }
    }
    .padding(12)
    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
  }
}

// MARK: Shortcuts

struct ShortcutSettings: View {
  static let list: [(String, String)] = [
    ("New Tab…", "⌘T"), ("Open Command Bar (edit this tab's address)", "⌘L"), ("Restore Last Closed Tab", "⇧⌘T"),
    ("Archive Tab", "⌘W"), ("Pin/Unpin Tab", "⌘D"), ("Show/Hide Sidebar", "⌘S"), ("Pause/Resume Sidekick Sidebar", "⌃⌥⌘S"), ("Clear Unpinned Tabs", "⇧⌘K"),
    ("Undo (move, merge, close)", "⌘Z / ⌃Z"), ("Go to Sidebar Item 1…9", "⌘1…⌘9"), ("Go to Space 1…9", "⌃1…⌃9"),
    ("Next Space", "⌥⌘→  or two-finger swipe"), ("Previous Space", "⌥⌘←  or two-finger swipe"),
    ("Next Tab", "⌥⌘↓"), ("Previous Tab", "⌥⌘↑"), ("Add Split View", "⌃⇧="), ("Close this Split Pane", "⌃⇧-"),
    ("Copy URL", "⇧⌘C"), ("Copy URL as Markdown", "⌥⇧⌘C"), ("View Library", "⇧⌘L"), ("View Downloads", "⇧⌘J"),
    ("Settings…", "⌘,"),
  ]
  var body: some View {
    Page {
      Text("Default Shortcuts").font(.system(size: 15, weight: .semibold))
      Text("They work while the sidebar or one of its tabs is in front. Everything else goes to the web page.")
        .font(.system(size: 12)).foregroundStyle(.secondary).padding(.bottom, 8)
      Grid(alignment: .leading, horizontalSpacing: 30, verticalSpacing: 6) {
        ForEach(Self.list, id: \.0) { name, keys in
          GridRow {
            Text(name).font(.system(size: 13))
            Text(keys).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
          }
        }
      }
    }
  }
}

// MARK: Advanced

struct AdvancedSettings: View {
  let state: SidebarState
  @State private var imported: String?
  @State private var confirmReset = false
  var body: some View {
    Page {
      SettingRow(icon: "square.and.arrow.up", label: "Export your Spaces, tabs and routes as a file") {
        Button("Export Data…") { export() }
      }
      Divider()
      SettingRow(icon: "square.and.arrow.down", label: "Import from Arc", note: imported ?? "Adds Arc's Spaces that aren't here yet. Arc itself is only read, never changed.") {
        Button("Import") {
          if let arc = try? ArcImport.load(from: AppDelegate.arcFolder) { imported = "Added \(state.importArc(arc)) Space(s)." } else { imported = "No Arc data found on this Mac." }
        }
      }
      Divider()
      SettingRow(icon: "folder", label: "Show the sidebar's data folder in Finder", note: "Encrypted; only this Mac can read it.") {
        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([AppDelegate.folder]) }
      }
      Divider()
      SettingRow(icon: "arrow.counterclockwise", label: "Reset Everything",
                 note: "Removes all Spaces, tabs, the Archive, routes and settings, then starts again with Getting Started.") {
        Button("Reset Everything…", role: .destructive) { confirmReset = true }
      }
      .confirmationDialog("Reset everything?", isPresented: $confirmReset) {
        Button("Reset Everything", role: .destructive) { SettingsWindow.resetEverything() }
      } message: {
        Text("All Spaces, tabs, the Archive, routes and settings are removed, and the app restarts. Pages open in Chrome go back to a normal Chrome window. The saved data goes to the Trash.")
      }
    }
  }

  private func export() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "Sidekick Sidebar Spaces.json"
    panel.allowedContentTypes = [.json]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try? enc.encode(state.layout).write(to: url, options: .atomic)
  }
}
