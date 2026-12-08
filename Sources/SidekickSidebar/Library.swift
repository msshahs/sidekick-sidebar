import AppKit
import Quartz
import QuickLookThumbnailing
import SidebarCore
import SwiftUI

// Arc's Library, as measured in Arc: a hover stack of recent files over the sidebar, and a
// full Library screen (rail: Media, Downloads, Spaces, Archived Tabs). Easels and Boosts are left out on purpose.

// MARK: files (Downloads + the screenshots folder)

enum RecentFiles {
  static let downloads = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads")
  /// Where macOS saves screenshots (Desktop unless changed in the Screenshot app).
  static var screenshots: URL {
    UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
      .map { URL(filePath: ($0 as NSString).expandingTildeInPath) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop")
  }

  struct File: Hashable { let url: URL; let added: Date }

  /// Newest first. macOS asks once for access to each folder.
  static func load(_ folders: [URL], imagesOnly: Bool = false, screenshotsOnly: [URL] = []) -> [File] {
    let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey, .contentTypeKey, .isDirectoryKey]
    var out: [File] = []
    for folder in Set(folders) {
      let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
      for u in items {
        guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
        let isImage = v.contentType?.conforms(to: .image) ?? false
        if imagesOnly, !isImage { continue }
        // From the screenshots folder (often the Desktop) only screenshots and screen recordings count.
        if screenshotsOnly.contains(folder), !(isImage || (v.contentType?.conforms(to: .movie) ?? false)) { continue }
        out.append(File(url: u, added: v.addedToDirectoryDate ?? v.contentModificationDate ?? .distantPast))
      }
    }
    return out.sorted { $0.added > $1.added }
  }

  static func ago(_ d: Date) -> String { d.formatted(.relative(presentation: .named)) }
}

/// Quick Look thumbnail, cached per file.
struct Thumbnail: View {
  let url: URL, size: CGFloat
  @State private var image: NSImage?
  @MainActor private static var cache: [URL: NSImage] = [:]
  var body: some View {
    Group {
      if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
      else { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable() }
    }
    .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 6))
    .task(id: url) {
      if let c = Self.cache[url] { image = c; return }
      let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                             scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
      if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req) {
        Self.cache[url] = rep.nsImage; image = rep.nsImage
      }
    }
  }
}

// MARK: hover stack (sidebar)

/// Hovering the Library button: the 4 newest files slide up over the bottom of the sidebar (newest next to the
/// button), like Arc. Click opens; drag out to use the file elsewhere.
struct RecentStack: View {
  let files: [RecentFiles.File]
  let theme: Theme
  @State private var hovered: URL?
  var body: some View {
    VStack(spacing: 8) {
      ForEach(files.prefix(4).reversed(), id: \.self) { f in
        HStack(spacing: 12) {
          Thumbnail(url: f.url, size: 40)
          VStack(alignment: .leading, spacing: 1) {
            Text(f.url.lastPathComponent).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text(RecentFiles.ago(f.added)).font(.system(size: 11)).foregroundStyle(theme.muted)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 4).frame(width: 241, height: 48)
        .background(hovered == f.url ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? f.url : (hovered == f.url ? nil : hovered) }
        .onTapGesture { NSWorkspace.shared.open(f.url) }
        .onDrag { NSItemProvider(contentsOf: f.url) ?? NSItemProvider() }
        .help(f.url.lastPathComponent)
      }
    }
    .padding(.bottom, 8)
  }
}

/// The black "View Library ⇧⌘L" pill next to the button.
struct LibraryPill: View {
  var body: some View {
    HStack(spacing: 6) {
      Text("View Library").font(.system(size: 13, weight: .semibold))
      ForEach(["⇧", "⌘", "L"], id: \.self) { k in
        Text(k).font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
          .frame(width: 20, height: 20).background(Color(white: 0.85), in: RoundedRectangle(cornerRadius: 5))
      }
    }
    .foregroundStyle(.white).padding(.leading, 12).padding(.trailing, 8).frame(height: 32)
    .background(.black, in: Capsule()).fixedSize()
  }
}

// MARK: Library screen

enum LibrarySection: String, CaseIterable {
  case media = "Media", downloads = "Downloads", spaces = "Spaces", archive = "Archived Tabs"
  var icon: String {
    switch self {
    case .media: "photo.on.rectangle"
    case .downloads: "arrow.down.circle"
    case .spaces: "square.on.square"
    case .archive: "archivebox"
    }
  }
}

struct LibraryScreen: View {
  @Bindable var state: SidebarState
  let close: () -> Void
  @AppStorage("librarySection") private var section: LibrarySection = .spaces // Arc remembers the last one

  var body: some View {
    let bg = ThemeColors.library(color: state.space?.color) // solid, never washed out; text reads on it (AA)
    HStack(spacing: 0) {
      VStack(spacing: 20) {
        Spacer().frame(height: 160)
        ForEach(LibrarySection.allCases, id: \.self) { s in
          VStack(spacing: 6) {
            Image(systemName: s.icon).font(.system(size: 18))
            Text(s.rawValue).font(.system(size: 11, weight: .semibold))
          }
          .frame(width: 97, height: 80)
          .background(section == s ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
          .contentShape(Rectangle()).onTapGesture { section = s }
        }
        // The same Settings window as ⌘, (the sidebar has no menu bar of its own while a browser is in front).
        VStack(spacing: 6) {
          Image(systemName: "gearshape").font(.system(size: 18))
          Text("Settings").font(.system(size: 11, weight: .semibold))
        }
        .frame(width: 97, height: 80)
        .contentShape(Rectangle()).onTapGesture { close(); SettingsWindow.show(state) }.help("Settings (⌘,)")
        VStack(spacing: 6) {
          Image(systemName: "sparkles").font(.system(size: 18))
          Text("Welcome").font(.system(size: 11, weight: .semibold))
        }
        .frame(width: 97, height: 80)
        .contentShape(Rectangle()).onTapGesture { close(); state.onWelcome?() }.help("Welcome & Tour")
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        Spacer()
        HStack {
          Image(systemName: "arrow.left").font(.system(size: 14, weight: .semibold)).frame(width: 32, height: 32)
            .contentShape(Rectangle()).onTapGesture(perform: close).help("Exit Library")
          Spacer()
        }
        .padding(.bottom, 8)
      }
      .padding(.leading, 8).frame(width: 112)
      Group {
        switch section {
        case .spaces: SpacesColumns(state: state)
        case .archive: ArchiveList(state: state, close: close)
        case .downloads: FileList(kind: .downloads)
        case .media: FileList(kind: .media)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .foregroundStyle(.white)
    .background(Color(red: bg.r, green: bg.g, blue: bg.b).ignoresSafeArea())
    .environment(\.colorScheme, .dark)
    .onExitCommand(perform: close)
  }
}

// MARK: Spaces (every Space as a column)

struct SpacesColumns: View {
  @Bindable var state: SidebarState
  @State private var confirmDelete: Int?
  @State private var pickIcon: Int?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
    if state.profiles.count > 1 { // which profile's Spaces the columns show
      Picker("", selection: Binding(get: { state.currentProfile }, set: { state.showProfile($0) })) {
        ForEach(state.profiles) { Text($0.name).tag($0.key) }
      }
      .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.leading, 24).padding(.top, 20)
    }
    ScrollView(.horizontal) {
      HStack(alignment: .top, spacing: 24) {
        ForEach(state.visibleSpaces.compactMap { i in state.space(at: i).map { (index: i, id: $0.id) } }, id: \.id) { item in
          SpaceColumn(state: state, index: item.index, confirmDelete: $confirmDelete, pickIcon: $pickIcon)
        }
      }
      .padding(.horizontal, 24).padding(.vertical, 48)
    }
    }
    .confirmationDialog("Delete this Space?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
      Button("Delete Space", role: .destructive) { if let i = confirmDelete { state.deleteSpace(i) }; confirmDelete = nil }
    } message: { Text("Its tabs move to Archived Tabs, so nothing is lost.") }
  }
}

struct SpaceColumn: View {
  @Bindable var state: SidebarState
  let index: Int
  @Binding var confirmDelete: Int?
  @Binding var pickIcon: Int?
  @State private var editTheme = false
  @State private var dropTarget = false

  private static let rowTheme = Theme(top: .black, bottom: .black, fill: .white.opacity(0.08), text: .white, muted: Color(white: 0.6),
                                      card: .white.opacity(0.14), hover: .white.opacity(0.08), dark: true)

  var body: some View {
    // A deleted Space's column can be asked to draw once more before it goes: draw nothing.
    if let space = state.space(at: index) { column(space) }
  }

  private func column(_ space: Space) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        SpaceIcon(name: space.icon).font(.system(size: 13, weight: .semibold)).frame(width: 22)
          .popover(isPresented: Binding(get: { pickIcon == index }, set: { if !$0 { pickIcon = nil } }), arrowEdge: .bottom) {
            IconPicker(current: space.icon, canRemove: true) { state.setSpaceIcon(index, $0); pickIcon = nil }
          }
        Text(space.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Color(white: 0.65)).lineLimit(1)
        Spacer()
        Image(systemName: "paintbrush.pointed").font(.system(size: 12)).frame(width: 26, height: 26)
          .background(editTheme ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 6))
          .contentShape(Rectangle()).onTapGesture { editTheme = true }.help("Edit Space theme")
          .popover(isPresented: $editTheme, arrowEdge: .trailing) { SpaceThemeEditor(state: state, index: index) }
      }
      .padding(.horizontal, 12).frame(height: 40)
      ScrollView {
        VStack(spacing: M.rowGap) {
          ForEach(space.pinned) { NodeRows(node: $0, depth: 0, state: state, theme: Self.rowTheme) }
          if !space.today.isEmpty {
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 14).padding(.vertical, 6)
          }
          ForEach(space.today) { NodeRows(node: $0, depth: 0, state: state, theme: Self.rowTheme) }
        }
        .frame(maxWidth: .infinity, alignment: .top)
      }
      HStack {
        // Drag this handle onto another column to reorder Spaces.
        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.system(size: 12)).frame(width: 30, height: 30)
          .contentShape(Rectangle()).onDrag { NSItemProvider(object: "space:\(space.id)" as NSString) }.help("Drag to reorder")
        Spacer()
        Menu {
          SpaceMenu(state: state, index: index, confirmDelete: $confirmDelete, pickIcon: $pickIcon)
        } label: { Image(systemName: "ellipsis").frame(width: 30, height: 30) }
          .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
      }
      .foregroundStyle(Color(white: 0.6)).padding(.horizontal, 8).frame(height: 40)
    }
    .frame(width: 240)
    .frame(maxHeight: .infinity)
    .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(dropTarget ? 0.5 : 0), lineWidth: 2))
    // Drop a tab (to the top of Today) or another column's handle (to reorder) onto this column.
    .dropDestination(for: String.self) { ids, _ in
      for id in ids {
        if id.hasPrefix("space:") {
          if let from = state.layout.spaces.firstIndex(where: { "space:" + $0.id == id }) { state.moveSpace(from, to: index) }
        } else { state.undoable { state.move(id, to: .todayTop(space: index)) } }
      }
      return true
    } isTargeted: { dropTarget = $0 }
  }
}

// MARK: Archived Tabs

struct ArchiveList: View {
  @Bindable var state: SidebarState
  let close: () -> Void
  @State private var query = ""
  @State private var selected: Int?

  var body: some View {
    let q = query.lowercased()
    let items = state.archive.indices.reversed().filter { i in
      let t = state.archive[i].tab
      return q.isEmpty || t.title.lowercased().contains(q) || (t.url ?? "").lowercased().contains(q)
    }
    HStack(spacing: 0) {
      ListColumn(placeholder: "Search Archive…", query: $query, empty: items.isEmpty,
                 emptyIcon: "archivebox", emptyText: state.archive.isEmpty ? "Tabs you close show up here." : "No archived tab matches.") {
        ForEach(DayGroup.groups(items.map { ($0, state.archive[$0].closedAt) }), id: \.title) { g in
          DayHeader(title: g.title)
          ForEach(g.items, id: \.self) { i in
            let t = state.archive[i].tab
            ListRow(selected: selected == i, title: t.title.isEmpty ? (t.url ?? "Tab") : t.title, detail: Self.short(t.url)) {
              Favicon(node: t, live: nil, size: 16, theme: .library)
            }
            .onTapGesture(count: 2) { restore(i) }
            .simultaneousGesture(TapGesture().onEnded { selected = i })
          }
        }
      }
      Group {
        if let i = selected, state.archive.indices.contains(i) {
          let c = state.archive[i]
          VStack(alignment: .leading, spacing: 10) {
            Favicon(node: c.tab, live: nil, size: 32, theme: .library)
            Text(c.tab.title).font(.system(size: 20, weight: .bold)).lineLimit(3)
            if let u = c.tab.url { Text(u).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled) }
            if let d = c.closedAt { Text("Archived \(RecentFiles.ago(d))").font(.system(size: 12)).foregroundStyle(.secondary) }
            Button("Restore Tab") { restore(i) }.buttonStyle(.borderedProminent).padding(.top, 6)
            Spacer()
          }
          .padding(32).frame(maxWidth: .infinity, alignment: .leading)
        } else { PreviewPlaceholder(text: "Select a tab to see it here. Double-click to restore it.") }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12)).padding(10)
    }
  }

  private func restore(_ i: Int) { selected = nil; state.restore(at: i); close() }
  private static func short(_ url: String?) -> String {
    guard let url, let u = URL(string: url), let host = u.host() else { return "" }
    return host.replacingOccurrences(of: "www.", with: "") + u.path()
  }
}

// MARK: Downloads and Media

struct FileList: View {
  enum Kind { case downloads, media }
  let kind: Kind
  @State private var query = ""
  @State private var files: [RecentFiles.File] = []
  @State private var selected: URL?

  var body: some View {
    let q = query.lowercased()
    let shown = files.filter { q.isEmpty || $0.url.lastPathComponent.lowercased().contains(q) }
    HStack(spacing: 0) {
      ListColumn(placeholder: kind == .media ? "Search Media…" : "Search Downloads…", query: $query, empty: shown.isEmpty,
                 emptyIcon: kind == .media ? "photo.on.rectangle" : "arrow.down.circle",
                 emptyText: files.isEmpty ? "Nothing here yet!\nCome back after you've found some cool stuff to save." : "Nothing matches.") {
        if kind == .media {
          LazyVGrid(columns: [GridItem(.fixed(130), spacing: 16), GridItem(.fixed(130))], spacing: 16) {
            ForEach(shown, id: \.self) { f in
              Thumbnail(url: f.url, size: 112).padding(9)
                .background(selected == f.url ? Color.white.opacity(0.16) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                .onTapGesture(count: 2) { NSWorkspace.shared.open(f.url) }
                .simultaneousGesture(TapGesture().onEnded { selected = f.url })
                .onDrag { NSItemProvider(contentsOf: f.url) ?? NSItemProvider() }
                .help(f.url.lastPathComponent)
            }
          }
          .padding(.top, 4)
        } else {
          ForEach(DayGroup.groups(shown.map { ($0, $0.added) }), id: \.title) { g in
            DayHeader(title: g.title)
            ForEach(g.items, id: \.self) { f in
              ListRow(selected: selected == f.url, title: f.url.lastPathComponent, detail: RecentFiles.ago(f.added)) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: f.url.path)).resizable().frame(width: 18, height: 18)
              }
              .onTapGesture(count: 2) { NSWorkspace.shared.open(f.url) }
              .simultaneousGesture(TapGesture().onEnded { selected = f.url })
              .onDrag { NSItemProvider(contentsOf: f.url) ?? NSItemProvider() }
              .contextMenu { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) } }
            }
          }
        }
      }
      Group {
        if let selected {
          VStack(spacing: 10) {
            QuickLookPreview(url: selected).clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
              Text(selected.lastPathComponent).font(.system(size: 13, weight: .semibold)).lineLimit(1)
              Spacer()
              Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([selected]) }
              Button("Open") { NSWorkspace.shared.open(selected) }.buttonStyle(.borderedProminent)
            }
          }
          .padding(16)
        } else { PreviewPlaceholder(text: "Select a file to preview it. Double-click to open it.") }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12)).padding(10)
    }
    .task(id: kind == .media) {
      let shots = RecentFiles.screenshots
      files = kind == .media
        ? RecentFiles.load([RecentFiles.downloads, shots], imagesOnly: true)
        : RecentFiles.load([RecentFiles.downloads])
    }
  }
}

struct QuickLookPreview: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> QLPreviewView {
    let v = QLPreviewView(frame: .zero, style: .normal)!
    v.autostarts = true
    return v
  }
  func updateNSView(_ v: QLPreviewView, context: Context) {
    if (v.previewItem as? NSURL) as URL? != url { v.previewItem = url as NSURL }
  }
}

// MARK: shared list pieces

/// Arc's ~300pt list column: search field on top, then the scrolling list (or an empty state).
struct ListColumn<Content: View>: View {
  let placeholder: String
  @Binding var query: String
  let empty: Bool, emptyIcon: String, emptyText: String
  @ViewBuilder let content: () -> Content
  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(placeholder, text: $query).textFieldStyle(.plain).font(.system(size: 13))
      }
      .padding(.horizontal, 10).frame(height: 36).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
      if empty {
        VStack(spacing: 8) {
          Image(systemName: emptyIcon).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
          Text(emptyText).font(.system(size: 13)).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .frame(maxHeight: .infinity)
      } else {
        ScrollView { LazyVStack(alignment: .leading, spacing: 2) { content() } }
      }
    }
    .padding(.top, 10).padding(.horizontal, 8).frame(width: 300)
  }
}

struct ListRow<Icon: View>: View {
  let selected: Bool, title: String, detail: String
  @ViewBuilder let icon: () -> Icon
  @State private var hovered = false
  var body: some View {
    HStack(spacing: 12) {
      icon().frame(width: 20)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
        if !detail.isEmpty { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
      }
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 10).frame(height: 48)
    .background(selected ? Color.white.opacity(0.16) : hovered ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 8))
    .contentShape(Rectangle()).onHover { hovered = $0 }
  }
}

struct DayHeader: View {
  let title: String
  var body: some View {
    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 6).padding(.top, 10).padding(.bottom, 2)
  }
}

struct PreviewPlaceholder: View {
  let text: String
  var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
}

/// "Today", "Yesterday", then dates, newest first (input is already newest first).
struct DayGroup<T: Hashable> {
  let title: String
  var items: [T]
  static func groups(_ list: [(T, Date?)]) -> [DayGroup] {
    let cal = Calendar.current
    var out: [DayGroup] = []
    for (item, date) in list {
      let title: String
      if let date {
        title = cal.isDateInToday(date) ? "Today" : cal.isDateInYesterday(date) ? "Yesterday" : date.formatted(.dateTime.weekday(.wide).month().day())
      } else { title = "Earlier" }
      if out.last?.title == title { out[out.count - 1].items.append(item) } else { out.append(DayGroup(title: title, items: [item])) }
    }
    return out
  }
}

extension Theme {
  /// Favicon placeholders on the Library's dark background.
  static let library = Theme(top: .black, bottom: .black, fill: Color(hex: 0x2B334B), text: .white, muted: Color(hex: 0x888B92),
                             card: Color(hex: 0x2B334B), hover: Color(hex: 0x2B334B), dark: true)
}

// MARK: the Library window

/// Covers the sidebar and the page (Arc's Library takes over its whole window). It can take typing for
/// search without making the app the active one.
@MainActor final class LibraryWindow {
  private var panel: KeyablePanel?
  /// The sidebar the Library is showing for (nil while hidden).
  private(set) weak var state: SidebarState?

  /// Every show rebuilds the content for this sidebar: the panel is shared by all sidebar windows, and content (and
  /// its back button, Esc) left over from another sidebar would close that one's Library instead of this one.
  func show(state: SidebarState, frame: NSRect, close: @escaping () -> Void) {
    if panel == nil {
      let p = KeyablePanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      p.level = .floating
      p.isOpaque = false
      p.backgroundColor = .clear
      p.hasShadow = true
      p.isReleasedWhenClosed = false
      panel = p
    }
    self.state = state
    // Back, Esc and the swipe all close it the same way; the panel goes even if the sidebar already thought it closed.
    let done = { [weak self] in close(); self?.hide(state) }
    panel?.contentView = NSHostingView(rootView: LibraryScreen(state: state, close: done))
    panel?.onEscape = done
    panel?.onUndo = { state.undo() }
    panel?.setFrame(frame, display: true)
    panel?.orderFrontRegardless()
    panel?.makeKey()
  }

  /// Hides it if it's showing for `state` (any sidebar when nil).
  func hide(_ state: SidebarState? = nil) {
    guard state == nil || state === self.state else { return }
    panel?.orderOut(nil)
    self.state = nil
  }

  func owns(_ window: NSWindow?) -> Bool { window != nil && window === panel && state != nil }

  /// Whether a sideways swipe starting here may close the Library: on the left rail, in the lists (they only scroll
  /// up and down), or over the Spaces columns when they all fit (so they don't scroll sideways themselves).
  func takesSwipe(at p: NSPoint) -> Bool {
    guard let panel, let state else { return false }
    let section = UserDefaults.standard.string(forKey: "librarySection") ?? LibrarySection.spaces.rawValue
    if p.x < 112 || section != LibrarySection.spaces.rawValue { return true }
    let n = CGFloat(state.visibleSpaces.count)
    return 112 + 48 + n * 240 + max(0, n - 1) * 24 <= panel.frame.width
  }
}

final class KeyablePanel: NSPanel {
  override var canBecomeKey: Bool { true }
  /// Esc anywhere in the Library closes it (the Quick Look preview would otherwise swallow it).
  var onEscape: (() -> Void)?
  var onUndo: (() -> Void)?
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, event.keyCode == 53 { onEscape?(); return }
    // Cmd+Z / Ctrl+Z (not while typing in a search field): undo the last move or merge.
    let mods = event.modifierFlags.intersection([.command, .control, .shift, .option])
    if event.type == .keyDown, event.charactersIgnoringModifiers == "z", mods == .command || mods == .control, !(firstResponder is NSText) {
      onUndo?(); return
    }
    super.sendEvent(event)
  }
}
