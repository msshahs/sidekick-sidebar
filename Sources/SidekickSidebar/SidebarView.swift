import AppKit
import Observation
import SidebarCore
import SwiftUI

// Every size below comes from Arc's own accessibility data, in points.
enum M {
  static let width: CGFloat = 257, inset: CGFloat = 8, rowHeight: CGFloat = 40, rowGap: CGFloat = 1
  static let favicon: CGFloat = 18, indent: CGFloat = 16, radius: CGFloat = 10
}

struct Theme {
  var top: Color, bottom: Color, fill: Color, text: Color, muted: Color, card: Color, hover: Color
  var dark: Bool
  /// How much of the Space colour sits over the see-through background: light Spaces let the desktop show faintly
  /// (Arc's frosted look); dark ones are solid, so no light material washes them out.
  var tintOpacity: Double { dark ? 1 : 0.88 }

  /// The Space's colours (ThemeColors: WCAG AA on every surface). The Default Space follows the Mac's Light/Dark mode
  /// (`systemDark`; views pass their colour scheme so a switch redraws them). `forceDark`: the Library, always dark.
  @MainActor static func of(_ space: Space?, systemDark: Bool? = nil, forceDark: Bool = false) -> Theme {
    let system = systemDark ?? (NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    let t = ThemeColors.of(color: space?.color, dark: forceDark || (space?.dark ?? false), systemDark: forceDark || system)
    func c(_ v: RGB) -> Color { Color(red: v.r, green: v.g, blue: v.b) }
    return Theme(top: c(t.background), bottom: t.dark ? c(t.background) : c(t.background).opacity(0.94), fill: c(t.fill),
                 text: c(t.text), muted: c(t.muted), card: c(t.card), hover: c(t.hover), dark: t.dark)
  }
}

extension Color {
  init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

/// Scroll position lives here, not in SidebarView's state, so scrolling only redraws the
/// scroll bar and the ↓ button, never the rows. That is what keeps scrolling as smooth as Arc's.
@MainActor @Observable final class ScrollModel {
  var metrics = ScrollMetrics()
  var showBar = false
  var tick = 0
}

struct SidebarView: View {
  @Bindable var state: SidebarState
  @Environment(\.colorScheme) private var system // the Mac's Light/Dark mode: the Default Space follows it
  @State private var scroll = ScrollModel()
  @State private var confirmDelete: Int?
  @State private var iconPickerFor: Int? // Arc's "Change Space Icon…" picker, shown under the Space header
  @State private var plusOpen = false
  // Arc's Library hover: recent files slide up over the bottom of the list while the button (or the stack) is hovered.
  @State private var overButton = false
  @State private var overStack = false
  @State private var stackShown = false
  @State private var recent: [RecentFiles.File] = []
  var body: some View {
    let systemDark = system == .dark // the Default Space follows it; reading it here redraws on a switch
    let theme = Theme.of(state.space, systemDark: systemDark)
    VStack(spacing: 0) {
      toolbar(theme)
      if state.drafting {
        // Arc's New Space page takes over the sidebar until Create Space / Cancel / Esc.
        NewSpaceDraft(state: state) { state.drafting = false }
      } else {
        AddressPill(state: state, theme: theme).padding(.top, 8)
          .contentShape(Rectangle()).onTapGesture { state.onCommandBar?(true) } // like Arc: edits the current tab; "+ New Tab" / Cmd+T make new ones
        FavoritesGrid(state: state, theme: theme).padding(.top, 8)
        // Only the Space's own page (its name and list) slides; the address bar, favorites and bottom bar stay put.
        SwipePages(state: state) { i in
          let t = Theme.of(state.space(at: i), systemDark: systemDark)
          VStack(spacing: 0) {
            spaceHeader(t, i).padding(.top, 8)
            Rectangle().fill(t.text.opacity(0.08)).frame(height: 1) // Arc's hairline under the Space name
            SpaceList(state: state, index: i, current: i == state.spaceIndex, theme: t, scroll: scroll, chrome: !stackShown)
          }
          .foregroundStyle(t.text)
        }
        .mask {
          // The list fades toward the bottom while the recent-files stack is up, like Arc.
          LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black.opacity(stackShown ? 0.08 : 1), location: stackShown ? 0.55 : 1)],
                         startPoint: .top, endPoint: .bottom)
        }
        .overlay(alignment: .bottom) {
          if stackShown, !recent.isEmpty {
            RecentStack(files: recent, theme: theme)
              .onHover { overStack = $0; updateStack() }
              .transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
      }
      bottomBar(theme)
    }
    .frame(width: M.width)
    .frame(maxHeight: .infinity) // no minimum: the panel takes its page's height, however small
    .ignoresSafeArea(edges: .top) // content starts under the hidden title bar, like Arc
    .foregroundStyle(theme.text)
    .background {
      // Arc's sidebar is see-through: the wallpaper shows faintly behind the Space color.
      // While state.drafting a new Space, Arc shows a dark preview gradient instead.
      ZStack {
        Translucency(dark: state.drafting || theme.dark)
        LinearGradient(colors: state.drafting ? [Color(hex: 0x10112C), Color(hex: 0x181532)] : [theme.top, theme.bottom],
                       startPoint: .top, endPoint: .bottom).opacity(state.drafting ? 0.97 : theme.tintOpacity)
        SwipeTint(state: state, systemDark: systemDark)
      }
      .ignoresSafeArea()
    }
    .environment(\.colorScheme, theme.dark ? .dark : .light)
    .animation(.easeOut(duration: 0.18), value: state.spaceIndex)
  }

  /// Shows the stack while the button or the stack is hovered; hides a moment after leaving both
  /// (so moving from the button up into the stack doesn't close it).
  private func updateStack() {
    if overButton || overStack {
      guard !stackShown, !state.libraryOpen else { return }
      recent = Array(RecentFiles.load([RecentFiles.downloads, RecentFiles.screenshots], screenshotsOnly: [RecentFiles.screenshots]).prefix(4))
      withAnimation(.easeOut(duration: 0.2)) { stackShown = true }
    } else {
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(250))
        if !overButton && !overStack { withAnimation(.easeIn(duration: 0.15)) { stackShown = false } }
      }
    }
  }

  private func toolbar(_ theme: Theme) -> some View {
    HStack(spacing: 2) {
      ToolbarIcon(name: "sidebar.left", label: "Hide sidebar", theme: theme) { state.onToggleSidebar?() }
      Spacer()
      ToolbarIcon(name: "arrow.left", label: "Go back", theme: theme) { state.navigate(.back) }
      ToolbarIcon(name: "arrow.right", label: "Go forward", theme: theme) { state.navigate(.forward) }
      ToolbarIcon(name: "arrow.clockwise", label: "Reload this page", theme: theme) { state.navigate(.reload) }
    }
    .padding(.leading, 77).padding(.trailing, 6)
    .frame(height: 32)
    .padding(.top, 7) // same row as the traffic lights, like Arc
  }

  private func spaceHeader(_ theme: Theme, _ i: Int) -> some View {
    let space = state.space(at: i), current = i == state.spaceIndex
    return HStack(spacing: 2) {
      SpaceIcon(name: space?.icon).font(.system(size: 13, weight: .semibold)).frame(width: 26, height: 26)
        .popover(isPresented: Binding(get: { current && state.editingTheme }, set: { if !$0 { state.editingTheme = false } }), arrowEdge: .trailing) {
          SpaceThemeEditor(state: state, index: i)
        }
      if current, state.renaming == "space" {
        RenameField(initial: space?.title ?? "") { state.renameSpace(i, to: $0); state.renaming = nil }
          cancel: { state.renaming = nil }
          .font(.system(size: 14, weight: .medium))
      } else {
        Text(space?.title ?? "").font(.system(size: 14, weight: .medium))
      }
      Spacer()
    }
    .foregroundStyle(theme.muted)
    .padding(.leading, 13).frame(height: 36)
    .contentShape(Rectangle())
    .onTapGesture(count: 2) { state.renaming = "space" }
    .contextMenu { SpaceMenu(state: state, index: i, confirmDelete: $confirmDelete, pickIcon: $iconPickerFor) }
    .dropDestination(for: String.self) { ids, _ in state.undoable { ids.forEach { state.move($0, to: .pinnedEnd(space: i)) } }; return true }
    .popover(isPresented: Binding(get: { current && iconPickerFor != nil }, set: { if !$0 { iconPickerFor = nil } }), arrowEdge: .bottom) {
      IconPicker(current: space?.icon, canRemove: true) { state.setSpaceIcon(i, $0); iconPickerFor = nil }
    }
  }

  private func bottomBar(_ theme: Theme) -> some View {
    HStack(spacing: 0) {
      ToolbarIcon(name: "archivebox", label: "Library", theme: theme) { stackShown = false; state.libraryOpen.toggle() }
        .onHover { overButton = $0; updateStack() }
        .overlay(alignment: .leading) {
          if stackShown { LibraryPill().offset(x: 38).allowsHitTesting(false).transition(.opacity) }
        }
        .zIndex(1)
        .padding(.leading, 8)
      SpaceStrip(state: state, theme: theme, confirmDelete: $confirmDelete, pickIcon: $iconPickerFor)
        .padding(.horizontal, 4)
      ToolbarIcon(name: plusOpen ? "xmark" : "plus", label: "New", theme: theme) { plusOpen.toggle() } // "+" becomes "×" while open, like Arc
        .popover(isPresented: $plusOpen, arrowEdge: .top) {
          PlusMenu(newSpace: { plusOpen = false; state.drafting = true },
                   newFolder: { plusOpen = false; state.renaming = state.newFolder() },
                   newSplit: { plusOpen = false; state.onNewSplit?() },
                   newTab: { plusOpen = false; state.onCommandBar?(false) })
            .presentationBackground(Color(hex: 0x000108))
        }
        .padding(.trailing, 8)
    }
    .frame(height: 50)
    .confirmationDialog("Delete this Space?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
      Button("Delete Space", role: .destructive) { if let i = confirmDelete { state.deleteSpace(i) }; confirmDelete = nil }
    } message: {
      Text("Its tabs move to the Archive. Nothing is lost: Cmd+Shift+T brings them back.")
    }
  }
}

/// Right-click menu for a Space (on its name or its icon).
struct SpaceMenu: View {
  let state: SidebarState, index: Int
  @Binding var confirmDelete: Int?
  @Binding var pickIcon: Int?
  var body: some View {
    Button("Change Space Icon…") { state.select(spaceAt: index); pickIcon = index }
    Button("Rename Space…") { state.select(spaceAt: index); state.renaming = "space" }
    Button("Edit Theme…") { state.select(spaceAt: index); state.editingTheme = true }
    if let s = state.space(at: index) {
      ProfileMenu(state: state, current: s.profile) { state.setSpaceProfile(index, $0) }
    }
    Divider()
    Button("New Folder") { state.select(spaceAt: index); state.renaming = state.newFolder() }
    Divider()
    Button("Manage Spaces…") { UserDefaults.standard.set("Spaces", forKey: "librarySection"); state.libraryOpen = true }
    SwitchProfileMenu(state: state)
    Divider()
    Button("Delete Space", role: .destructive) { confirmDelete = index }
      .disabled(state.visibleSpaces.count < 2)
  }
  static func symbol(_ name: String?) -> String {
    switch name { case "planet": "globe.americas.fill"; case "triangle": "triangle.fill"; case "grid": "square.grid.2x2.fill"
    case "book": "book.fill"; case nil: "circle.fill"; case let n?: n }
  }
}

/// Inline rename: Enter or clicking away saves, Esc cancels.
struct RenameField: View {
  let initial: String
  let commit: (String) -> Void
  let cancel: () -> Void
  @State private var text = ""
  @State private var hadFocus = false
  @FocusState private var focused: Bool
  var body: some View {
    TextField("", text: $text).textFieldStyle(.plain).focused($focused)
      .onAppear {
        text = initial
        // Focus a beat later: a field created mid-animation (new Space) isn't in the window yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
          focused = true
          // Select the old name so typing replaces it, like Arc.
          DispatchQueue.main.async { NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil) }
        }
      }
      .onSubmit { commit(text) }
      .onExitCommand { cancel() }
      // Clicking away saves, but only once the field really had focus.
      .onChange(of: focused) { _, now in if now { hadFocus = true } else if hadFocus { commit(text) } }
  }
}

/// Arc's toolbar/bottom-bar buttons: muted glyph, soft rounded highlight on hover.
struct ToolbarIcon: View {
  let name: String, label: String, theme: Theme
  var action: (() -> Void)? = nil
  @State private var hovered = false
  var body: some View {
    Image(systemName: name).font(.system(size: 14, weight: .medium)).foregroundStyle(theme.muted)
      .frame(width: 32, height: 32)
      .background(hovered && action != nil ? theme.hover : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
      .contentShape(Rectangle())
      .onHover { hovered = $0 }
      .onTapGesture { action?() }
      .help(label)
      .accessibilityLabel(label)
  }
}

struct AddressPill: View {
  let state: SidebarState, theme: Theme
  var body: some View {
    let host = state.selectedHost
    Text(host ?? "Search or Enter URL…")
      .font(.system(size: 14)).foregroundStyle(host == nil ? theme.muted : theme.text)
      .lineLimit(1).padding(.horizontal, 12)
      .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
      .background(theme.fill, in: RoundedRectangle(cornerRadius: M.radius, style: .continuous))
      .padding(.horizontal, M.inset)
  }
}

/// Arc's favorites: icon tiles above the Space. Any number of them: up to 4 share a row, then more rows, and
/// past 8 the tiles get smaller so more fit. Drag any tab up here to make it a favorite (the tiles make room
/// where it will land); drag a tile to reorder, or down into the list to unfavorite it.
struct FavoritesGrid: View {
  let state: SidebarState, theme: Theme
  @State private var slot: Int? // where a dragged tab would land, while a drag is over the grid
  @State private var width: CGFloat = M.width - 2 * M.inset

  static func columns(_ n: Int) -> Int { n <= 4 ? max(n, 1) : n <= 8 ? 4 : n <= 15 ? 5 : 6 }
  static func tileHeight(_ cols: Int) -> CGFloat { cols <= 4 ? 47 : cols == 5 ? 42 : 38 }

  var body: some View {
    let dragged = slot == nil ? nil : state.dragging
    let favs = state.favorites.filter { $0.id != dragged } // a tile being reordered leaves its old place
    let cells = slot.map { min($0, favs.count) }.map { s in favs.map(Optional.some).inserting(nil, at: s) } ?? favs.map(Optional.some)
    let cols = Self.columns(cells.count), h = Self.tileHeight(cols)
    Group {
      if cells.isEmpty {
        Color.clear.frame(height: 4) // still a drop target: drag a tab here for the first favorite
      } else {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols), spacing: 8) {
          ForEach(Array(cells.enumerated()), id: \.element?.id) { _, fav in
            if let fav { FavoriteTile(fav: fav, state: state, theme: theme, height: h) }
            else { // the gap a dropped tab will fill
              RoundedRectangle(cornerRadius: M.radius, style: .continuous).strokeBorder(theme.text.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .frame(height: h)
            }
          }
        }
        .animation(.easeOut(duration: 0.15), value: slot)
      }
    }
    .padding(.horizontal, M.inset)
    .padding(.vertical, cells.isEmpty ? 2 : 0)
    .onGeometryChange(for: CGFloat.self) { $0.size.width - 2 * M.inset } action: { width = $0 }
    .contentShape(Rectangle())
    .onDrop(of: [.utf8PlainText, .plainText], delegate: FavoriteDrop(state: state, slot: $slot, count: favs.count, cols: cols, height: h, width: width))
  }
}

/// One drop target for the whole grid: the pointer's cell is where the tab lands.
private struct FavoriteDrop: DropDelegate {
  let state: SidebarState
  @Binding var slot: Int?
  let count: Int, cols: Int, height: CGFloat, width: CGFloat

  private func canDrop() -> Bool { state.dragging.flatMap(state.find)?.kind == .tab }

  func validateDrop(info: DropInfo) -> Bool { canDrop() }
  func dropEntered(info: DropInfo) { update(info) }
  func dropUpdated(info: DropInfo) -> DropProposal? { update(info); return DropProposal(operation: .move) }
  func dropExited(info: DropInfo) { slot = nil }

  private func update(_ info: DropInfo) {
    guard canDrop() else { slot = nil; return }
    let cellW = (width - CGFloat(cols - 1) * 8) / CGFloat(cols)
    let col = min(cols - 1, max(0, Int(info.location.x / (cellW + 8))))
    let row = max(0, Int((info.location.y - M.inset) / (height + 8)))
    let s = min(count, row * cols + col)
    if s != slot { slot = s }
  }

  func performDrop(info: DropInfo) -> Bool {
    let at = slot
    slot = nil
    guard let at, let provider = info.itemProviders(for: [.utf8PlainText, .plainText]).first else { return false }
    _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
      guard let id = obj as? String else { return }
      Task { @MainActor in
        let others = state.favorites.filter { $0.id != id }
        let before = others.indices.contains(at) ? others[at].id : nil
        state.undoable { state.move(id, to: .favorite(before: before)) }
      }
    }
    return true
  }
}

private extension Array {
  func inserting(_ e: Element, at i: Int) -> [Element] { var a = self; a.insert(e, at: i); return a }
}

struct FavoriteTile: View {
  let fav: Node, state: SidebarState, theme: Theme
  var height: CGFloat = 47
  @State private var hovered = false
  var body: some View {
    let selected = state.selectedTab == fav.id
    let shape = RoundedRectangle(cornerRadius: M.radius, style: .continuous)
    Favicon(node: fav, live: state.liveInfo[fav.id], size: 20, theme: theme)
      .frame(maxWidth: .infinity).frame(height: height)
      .background(selected ? theme.card : hovered ? theme.hover : theme.fill, in: shape)
      .overlay { if selected { shape.strokeBorder(theme.dark ? .white.opacity(0.7) : .black.opacity(0.14), lineWidth: 1.5) } }
      .shadow(color: .black.opacity(selected && !theme.dark ? 0.1 : 0), radius: 3, y: 1)
      .contentShape(shape)
      .onHover { hovered = $0 }
      .onTapGesture { state.activate(fav.id) }
      .help(fav.title)
      .contextMenu { FavoriteMenu(node: fav, state: state) }
      .onDrag { state.beginDrag(fav.id); return NSItemProvider(object: fav.id as NSString) }
  }
}

/// A node and, for open folders, everything inside it.
struct NodeRows: View {
  let node: Node, depth: Int, state: SidebarState, theme: Theme
  var body: some View {
    switch node.kind {
    case .folder:
      let open = !state.collapsed.contains(node.id)
      Row(id: node.id, title: node.title, depth: depth, bold: true, closable: false, state: state, theme: theme,
          action: { withAnimation(.easeOut(duration: 0.15)) { state.toggleFolder(node.id) } }) {
        Image(systemName: open ? "folder" : "folder.fill").font(.system(size: 14)).foregroundStyle(theme.muted)
      }
      .contextMenu { FolderMenu(node: node, state: state) }
      .onDrag { state.beginDrag(node.id); return NSItemProvider(object: node.id as NSString) }
      .rowDropZones(node.id, folder: true, state: state)
      if open { ForEach(node.children) { NodeRows(node: $0, depth: depth + 1, state: state, theme: theme) } }
    case .split:
      SplitRow(node: node, depth: depth, state: state, theme: theme)
        .rowDropZones(node.id, state: state) // middle = add to this split view
    case .tab:
      Row(id: node.id, title: state.title(of: node), depth: depth, bold: false, closable: true, state: state, theme: theme,
          action: { state.activate(node.id) }) {
        Favicon(node: node, live: state.liveInfo[node.id], size: M.favicon, theme: theme)
      }
      .contextMenu { TabMenu(node: node, state: state) }
      .onDrag { state.beginDrag(node.id); return NSItemProvider(object: node.id as NSString) }
      .rowDropZones(node.id, state: state)
    }
  }
}

/// One sidebar row. Hover is tracked per row, so moving the mouse redraws one row, not the list.
/// The whole row is the click target (one gesture, so folders toggle reliably).
struct Row<Leading: View>: View {
  let id: String, title: String, depth: Int, bold: Bool, closable: Bool
  let state: SidebarState, theme: Theme
  let action: () -> Void
  @ViewBuilder let leading: Leading
  @State private var hovered = false

  var body: some View {
    let selected = closable && state.selectedTab == id
    HStack(spacing: 8) {
      leading.frame(width: M.favicon, height: M.favicon)
      if state.renaming == id {
        RenameField(initial: title) { state.rename(id, to: $0); state.renaming = nil } cancel: { state.renaming = nil }
          .font(.system(size: 14, weight: bold ? .semibold : .regular))
      } else {
        Text(title).font(.system(size: 14, weight: bold ? .semibold : .regular)).lineLimit(1).truncationMode(.tail)
      }
      Spacer(minLength: 0)
      if closable && hovered { CloseButton(theme: theme) { state.close(id) } }
    }
    .padding(.leading, 9).padding(.trailing, 7)
    .frame(height: M.rowHeight)
    .background {
      let shape = RoundedRectangle(cornerRadius: M.radius, style: .continuous)
      if selected {
        shape.fill(theme.card).shadow(color: .black.opacity(theme.dark ? 0 : 0.08), radius: 2, y: 1)
      } else if hovered {
        shape.fill(theme.hover)
      }
    }
    .contentShape(Rectangle())
    .onHover { hovered = $0 }
    .onTapGesture(perform: action)
    .padding(.horizontal, M.inset)
    // Like Arc, everything in a folder shifts right 16 pt per level, its highlight included, so it reads as inside.
    .padding(.leading, CGFloat(depth) * M.indent)
    .id(id) // lets the list scroll to the active tab
  }
}

/// Arc's right-click menu for a tab. Only what works is listed (Arc's Change Icon, Mute and Edit are left out).
struct TabMenu: View {
  let node: Node, state: SidebarState
  var body: some View {
    let pinned = state.space.map { SidebarState.contains($0.pinned, node.id) } ?? false
    let url = state.liveInfo[node.id]?.url ?? node.url ?? ""
    Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url, forType: .string) }
    if let u = URL(string: url) { ShareLink("Share", item: u) }
    Divider()
    Button("Rename…") { state.renaming = node.id }
    if pinned, let now = state.liveInfo[node.id]?.url, now != node.url {
      Button("Replace Pinned URL with Current Page") { state.replacePinnedURL(node.id) }
    }
    Divider()
    if state.splitPeers(of: node.id) != nil {
      Button("Separate Page from Split View") { state.separate(node.id) }
    } else {
      Button("Open in Split View") { if let cur = state.selectedTab { state.makeSplit(cur, with: node.id); state.activate(node.id) } }
        .disabled(state.selectedTab == nil || state.selectedTab == node.id)
    }
    Button("Duplicate") { state.duplicate(node.id) }
    MoveToMenu(id: node.id, state: state)
    Divider()
    if pinned {
      Button("Remove Pin") { state.togglePin(node.id) }
    } else {
      Button("Archive Tab") { state.close(node.id) }
      Button("Archive Tabs Below") { state.archiveBelow(node.id) }
    }
  }
}

/// "Move to ›": the profile's other Spaces, each with its icon (hidden when there's no other Space).
struct MoveToMenu: View {
  let id: String, state: SidebarState
  var body: some View {
    let others = state.visibleSpaces.filter { $0 != state.spaceIndex }.compactMap { i in state.space(at: i).map { (i, $0) } }
    if !others.isEmpty {
      Menu("Move to") {
        ForEach(others, id: \.1.id) { i, s in
          Button { state.move(id, to: .todayTop(space: i)) } label: { Label(s.title, systemImage: SpaceMenu.symbol(s.icon)) }
        }
      }
    }
  }
}

/// Arc's right-click menu for a folder.
struct FolderMenu: View {
  let node: Node, state: SidebarState
  var body: some View {
    Button("New Nested Folder…") { state.renaming = state.newNestedFolder(in: node.id) }
    Button("Turn \"\(node.title)\" into Space") { state.turnIntoSpace(node.id) }
    Button("Copy All Links") {
      let links = CommandSearch.flat(node.children).compactMap(\.url).joined(separator: "\n")
      NSPasteboard.general.clearContents(); NSPasteboard.general.setString(links, forType: .string)
    }
    Divider()
    Button("Rename…") { state.renaming = node.id }
    Divider()
    Button("Duplicate") { state.duplicate(node.id) }
    MoveToMenu(id: node.id, state: state)
    Divider()
    Button("Delete Folder, Keep Its Tabs") { state.deleteFolder(node.id) }
  }
}

/// Arc's right-click menu for a favorite tile.
struct FavoriteMenu: View {
  let node: Node, state: SidebarState
  var body: some View {
    let url = state.liveInfo[node.id]?.url ?? node.url ?? ""
    Button("Copy Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(url, forType: .string) }
    if let u = URL(string: url) { ShareLink("Share", item: u) }
    if let now = state.liveInfo[node.id]?.url, now != node.url {
      Button("Replace Favorite URL with Current Page") { state.replacePinnedURL(node.id) }
    }
    Divider()
    Button("Remove from Favorites") { state.removeFavorite(node.id) }
      .help("It moves to the top of Today in this Space.")
  }
}

/// Arc's Space icons mapped to the closest SF Symbols; Spaces without an icon get Arc's small dot.
struct SpaceIcon: View {
  let name: String?
  var body: some View {
    switch name {
    case "planet": Image(systemName: "globe.americas.fill")
    case "triangle": Image(systemName: "triangle.fill")
    case "grid": Image(systemName: "square.grid.2x2.fill")
    case "book": Image(systemName: "book.fill")
    case let other? where !other.allSatisfy(\.isASCII): Text(other) // an emoji (SF Symbol names are plain ASCII)
    case let other?: Image(systemName: other).symbolRenderingMode(.monochrome)
    case nil: Image(systemName: "circle.fill").font(.system(size: 7))
    }
  }
}

/// Site icons. In order: an icon for this tab id (Arc's own cache when the tab came from Arc; made-up icons in
/// demos), then this site's icon cached in our data folder (Favicons/, one file per host, so pinned tabs, folder
/// children and Favorites show it whether open or not, after restarts too). Missing ones are fetched in the
/// background: the icon Chrome reports for the page, else the site's /favicon.ico or /apple-touch-icon.png.
@MainActor enum FaviconCache {
  static var images: [String: NSImage?] = [:] // by tab id (nil = Arc has none); demos seed made-up icons here
  /// By host: nil = looked on disk, nothing there (yet).
  private static var byHost: [String: NSImage?] = [:]
  /// Bumped when a fetched icon lands, so the favicons on screen redraw.
  @Observable final class Signal { var arrived = 0 }
  static let signal = Signal()
  private static var tried: Set<URL> = []
  private static var fetching: Set<String> = []
  static var folder: URL { AppDelegate.folder.appending(path: "Favicons") }
  /// No cookies or cache: a site sees a plain request for its icon, never the user's sign-in.
  private static let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.httpCookieAcceptPolicy = .never; c.httpShouldSetCookies = false
    c.timeoutIntervalForRequest = 10; c.timeoutIntervalForResource = 20
    return URLSession(configuration: c)
  }()

  static func image(for id: String, url: String? = nil, chromeIcon: String? = nil) -> NSImage? {
    if images[id] == nil { images[id] = .some(NSImage(contentsOf: ArcImport.faviconFile(for: id))) } // Arc's, read once
    if let img = images[id] ?? nil { return img }
    guard let host = SiteIcon.host(of: url) else { return nil }
    if byHost[host] == nil { byHost[host] = .some(NSImage(contentsOf: folder.appending(path: SiteIcon.fileName(host)))) }
    let have = byHost[host] ?? nil
    // Chrome's own icon for the page wins over a guessed /favicon.ico, so it's fetched even when one is cached.
    let wanted = SiteIcon.candidates(url: url, chrome: chromeIcon).filter { !tried.contains($0) }
    let next = have == nil ? wanted : wanted.filter { $0.absoluteString == chromeIcon }
    if !next.isEmpty, !fetching.contains(host), !AppDelegate.testing || AppDelegate.fetchIconsInTests { fetch(host, next) }
    return have
  }

  private static func fetch(_ host: String, _ urls: [URL]) {
    fetching.insert(host); tried.formUnion(urls)
    Task {
      defer { fetching.remove(host) }
      for u in urls {
        guard let (data, response) = try? await session.data(from: u), data.count < 1_000_000,
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true, // data: icons have no status
              let img = NSImage(data: data), img.isValid, img.size.width >= 8 else { continue }
        byHost[host] = .some(img)
        signal.arrived += 1
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? data.write(to: folder.appending(path: SiteIcon.fileName(host)), options: .atomic)
        return
      }
    }
  }
}

/// A tab's site icon (FaviconCache); while there is none, a letter tile in the site's colour, never a grey square.
struct Favicon: View {
  let node: Node, live: SidebarState.LiveInfo?, size: CGFloat, theme: Theme
  var body: some View {
    let url = live?.url ?? node.url
    let _ = FaviconCache.signal.arrived // redraw when a fetched icon lands
    if let img = FaviconCache.image(for: node.id, url: url, chromeIcon: live?.icon) {
      Image(nsImage: img).resizable().interpolation(.high).frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    } else {
      LetterTile(host: SiteIcon.host(of: url), title: live?.title ?? node.title, size: size)
    }
  }
}

/// The fallback icon: the site's first letter, white on a colour picked from its name (each passes WCAG AA, 4.5:1).
struct LetterTile: View {
  let host: String?, title: String, size: CGFloat
  static let colors: [UInt32] = [0x3B5BDB, 0xC2255C, 0x2B8A3E, 0xC92A2A, 0x5F3DC4, 0x0B7285, 0x862E9C, 0x495057, 0xA61E4D, 0x1864AB]
  var body: some View {
    let key = host ?? title
    let c = Self.colors[Int(key.utf8.reduce(UInt32(7)) { $0 &* 31 &+ UInt32($1) } % UInt32(Self.colors.count))]
    Text(SiteIcon.letter(host: host, title: title))
      .font(.system(size: size * 0.58, weight: .bold, design: .rounded)).foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(Color(hex: c), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
      .accessibilityHidden(true)
  }
}

/// Arc's small × that appears on hover; it gets its own darker hover so it reads as a separate target.
struct CloseButton: View {
  let theme: Theme, action: () -> Void
  @State private var over = false
  var body: some View {
    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.muted)
      .frame(width: 24, height: 24)
      .background(over ? theme.text.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
      .contentShape(Rectangle())
      .onHover { over = $0 }
      .onTapGesture(perform: action)
      .help("Close tab")
      .accessibilityLabel("Close tab")
  }
}

struct ScrollMetrics: Equatable {
  var offset: CGFloat = 0, content: CGFloat = 0, visible: CGFloat = 0
  /// Points of list still hidden below the visible area.
  var remaining: CGFloat { max(0, content - visible - offset) }
}

/// Everything that reacts to scrolling: the hairline scroll bar and the ↓ button.
struct ScrollChrome: View {
  let model: ScrollModel, theme: Theme, jump: () -> Void
  var body: some View {
    let showDown = model.metrics.remaining > 40
    ZStack(alignment: .topTrailing) {
      ThinScrollbar(metrics: model.metrics, color: theme.text).opacity(model.showBar ? 1 : 0)
      VStack {
        Spacer()
        if showDown {
          ScrollDownButton(action: jump).padding(.bottom, 10).transition(.opacity.combined(with: .scale(scale: 0.8)))
        }
      }
      .frame(maxWidth: .infinity)
    }
    .animation(.easeOut(duration: 0.2), value: showDown)
    .task(id: model.tick) { // fade the hairline out a moment after scrolling stops, like Arc
      do { try await Task.sleep(for: .seconds(1.2)) } catch { return } // a newer scroll restarted the timer
      withAnimation(.easeOut(duration: 0.3)) { model.showBar = false }
    }
  }
}

/// Arc's scroll bar: a ~3 pt rounded hairline at the right edge, no track.
struct ThinScrollbar: View {
  let metrics: ScrollMetrics, color: Color
  var body: some View {
    let m = metrics
    if m.content > m.visible, m.visible > 0 {
      let thumb = max(28, m.visible * m.visible / m.content)
      let progress = min(1, max(0, m.offset / (m.content - m.visible)))
      Capsule().fill(color.opacity(0.35))
        .frame(width: 3, height: thumb)
        .offset(x: -3, y: progress * (m.visible - thumb))
        .allowsHitTesting(false)
    }
  }
}

/// Arc's round "↓" that appears when there is more list below; jumps to the end.
struct ScrollDownButton: View {
  let action: () -> Void
  var body: some View {
    Image(systemName: "arrow.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0x1D1D24))
      .frame(width: 30, height: 30)
      .background(Circle().fill(.white).shadow(color: .black.opacity(0.18), radius: 4, y: 1))
      .contentShape(Circle())
      .onTapGesture(perform: action)
      .help("Scroll to bottom")
      .accessibilityLabel("Scroll to bottom")
  }
}

/// macOS "behind window" blur, so the desktop shows through like Arc's sidebar.
struct Translucency: NSViewRepresentable {
  let dark: Bool
  func makeNSView(context: Context) -> NSVisualEffectView {
    let v = NSVisualEffectView()
    v.blendingMode = .behindWindow
    v.material = .underWindowBackground
    v.state = .active // stay translucent even when the browser is the active app
    return v
  }
  func updateNSView(_ v: NSVisualEffectView, context: Context) {
    v.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
  }
}

/// Arc's split-view row: one card holding each pane's favicon and title side by side.
struct SplitRow: View {
  let node: Node, depth: Int, state: SidebarState, theme: Theme
  @State private var hovered = false
  var body: some View {
    let selected = node.children.contains { $0.id == state.selectedTab }
    HStack(spacing: 0) {
      ForEach(Array(node.children.enumerated()), id: \.element.id) { k, pane in
        if k > 0 { Rectangle().fill(theme.muted.opacity(0.35)).frame(width: 1, height: 18) }
        HStack(spacing: 6) {
          Favicon(node: pane, live: state.liveInfo[pane.id], size: 16, theme: theme)
          Text(state.title(of: pane)).font(.system(size: 13, weight: pane.id == state.selectedTab ? .medium : .regular)).lineLimit(1)
        }
        .padding(.horizontal, 7).frame(maxWidth: .infinity, alignment: .leading).frame(height: M.rowHeight)
        .contentShape(Rectangle()).onTapGesture { state.activate(pane.id) }
        .contextMenu { TabMenu(node: pane, state: state) }
        .onDrag { state.beginDrag(pane.id); return NSItemProvider(object: pane.id as NSString) }
      }
    }
    .background {
      let shape = RoundedRectangle(cornerRadius: M.radius, style: .continuous)
      if selected { shape.fill(theme.card).shadow(color: .black.opacity(theme.dark ? 0 : 0.08), radius: 2, y: 1) }
      else if hovered { shape.fill(theme.hover) }
    }
    .onHover { hovered = $0 }
    .padding(.horizontal, M.inset)
    .padding(.leading, CGFloat(depth) * M.indent)
    .id(node.id)
  }
}

/// The Space icons in the bottom bar. They share the room between the Library button and "+": with many
/// Spaces they get narrower (down to small dots, like Arc), and past that the strip scrolls sideways.
struct SpaceStrip: View {
  let state: SidebarState, theme: Theme
  @Binding var confirmDelete: Int?
  @Binding var pickIcon: Int?

  var body: some View {
    GeometryReader { geo in
      let items = state.visibleSpaces.compactMap { i in state.space(at: i).map { (index: i, space: $0) } }
      let cell = max(14, min(34, (geo.size.width / CGFloat(max(items.count, 1))).rounded(.down)))
      let scrolls = cell * CGFloat(items.count) > geo.size.width
      ScrollViewReader { proxy in
        ScrollView(.horizontal) {
          HStack(spacing: 0) {
            ForEach(items, id: \.space.id) { item in
              let current = item.index == state.spaceIndex
              Group {
                if cell >= 26 { SpaceIcon(name: item.space.icon).font(.system(size: 13, weight: .semibold)) }
                else { Circle().frame(width: current ? 7 : 5, height: current ? 7 : 5) } // crowded: dots, like Arc
              }
              .foregroundStyle(current ? theme.text : theme.muted)
              .frame(width: cell, height: 34).contentShape(Rectangle())
              .onTapGesture { state.select(spaceAt: item.index) }
              .help(item.space.title)
              .contextMenu { SpaceMenu(state: state, index: item.index, confirmDelete: $confirmDelete, pickIcon: $pickIcon) }
              // Drop a tab on a Space's icon to move it there.
              .dropDestination(for: String.self) { ids, _ in state.undoable { ids.forEach { state.move($0, to: .todayTop(space: item.index)) } }; return true }
              .id(item.space.id)
            }
          }
          .frame(minWidth: geo.size.width) // centered when they fit
        }
        .scrollIndicators(.never)
        .scrollDisabled(!scrolls)
        // Too many to fit: the ends fade out, like Arc, and the current Space is kept in view.
        .mask(LinearGradient(stops: scrolls ? [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                               .init(color: .black, location: 0.92), .init(color: .clear, location: 1)]
                                            : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
        .onAppear { reveal(proxy) }
        .onChange(of: state.spaceIndex) { _, _ in reveal(proxy) }
        .onChange(of: items.count) { _, _ in reveal(proxy) }
      }
    }
    .frame(height: 34)
  }

  private func reveal(_ proxy: ScrollViewProxy) {
    guard let id = state.space?.id else { return }
    DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } } // after the new icon is laid out
  }
}

/// "Set Profile ›" / the New Space draft's profile picker: the profiles of the browser that's showing.
struct ProfileMenu: View {
  let state: SidebarState, current: String
  let pick: (String) -> Void
  var body: some View {
    let browser = state.profiles.first { $0.key == current }?.browser ?? "chrome"
    Menu("Set Profile") {
      ForEach(state.profiles.filter { $0.browser == browser }) { p in
        Button((p.key == current ? "✓ " : "") + p.name) { pick(p.key) }.disabled(p.key == current)
      }
      Divider()
      Button("Profile Settings…") { SettingsWindow.show(state, tab: .profiles) }
    }
  }
}

/// Arc's two-finger swipe: the Space's page and its neighbour sit side by side and both follow the fingers.
/// Both are the real lists (keyed by Space id), so when the swipe lands nothing is swapped or rebuilt: the
/// incoming page simply stays where it is. Only this body runs per frame; the pages themselves aren't redrawn.
struct SwipePages<Page: View>: View {
  let state: SidebarState
  @ViewBuilder let page: (Int) -> Page
  var body: some View {
    let off = state.swipeOffset
    let shown = ([state.spaceIndex] + (state.swipeNeighbour(off).map { [$0] } ?? []))
      .compactMap { i in state.space(at: i).map { (index: i, id: $0.id) } }
    ZStack(alignment: .top) {
      ForEach(shown, id: \.id) { p in
        let current = p.index == state.spaceIndex
        page(p.index)
          .offset(x: current ? off : off + (off < 0 ? M.width : -M.width))
          .opacity(current && state.swipeLeaving ? 0 : 1)
          .allowsHitTesting(current)
      }
      if off != 0, state.swipeNeighbour(off) == nil {
        EdgePage(newSpace: off < 0).offset(x: off + (off < 0 ? M.width : -M.width)).allowsHitTesting(false)
      }
    }
    .clipped()
  }
}

/// What a swipe pulls in past the ends, like Arc: "New Space" after the last Space, the Library before the first.
struct EdgePage: View {
  let newSpace: Bool
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: newSpace ? "plus" : "archivebox").font(.system(size: 26, weight: .medium))
      Text(newSpace ? "New Space" : "Library").font(.system(size: 14, weight: .medium))
    }
    .opacity(0.85) // still reads (AA) on every theme
    .frame(width: M.width).frame(maxHeight: .infinity)
  }
}

/// One Space's pinned and Today tabs. Lazy: only the rows on screen are built, so a Space with hundreds of
/// tabs swipes in as cheaply as a short one. Each Space remembers where it was scrolled to, like Arc.
struct SpaceList: View {
  let state: SidebarState, index: Int, current: Bool, theme: Theme, scroll: ScrollModel, chrome: Bool
  @State private var position = ScrollPosition()
  @State private var metrics = ScrollMetrics()
  @State private var restored = false
  @MainActor static var savedOffset: [String: CGFloat] = [:]

  var body: some View {
    let space = state.space(at: index)
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(spacing: M.rowGap) {
          ForEach(space?.pinned ?? []) { NodeRows(node: $0, depth: 0, state: state, theme: theme) }
          TodayDivider(state: state, theme: theme)
            .dropDestination(for: String.self) { ids, _ in state.undoable { ids.forEach { state.move($0, to: .todayTop(space: index)) } }; return true }
          ForEach(space?.today ?? []) { NodeRows(node: $0, depth: 0, state: state, theme: theme) }
          Row(id: "newtab", title: "New Tab", depth: 0, bold: false, closable: false, state: state, theme: theme,
              action: { state.onCommandBar?(false) }) {
            Image(systemName: "plus").font(.system(size: 14, weight: .medium))
          }
          .foregroundStyle(theme.muted)
          Color.clear.frame(height: 1).id("end")
        }
        .padding(.top, 3)
      }
      .scrollPosition($position)
      // Arc draws its own hairline scroll bar. `.never`, not `.hidden`: with "Show scroll bars: Always" macOS still
      // shows a `.hidden` one, a second bar in its own track beside ours.
      .scrollIndicators(.never)
      .onScrollGeometryChange(for: ScrollMetrics.self) {
        ScrollMetrics(offset: $0.contentOffset.y + $0.contentInsets.top, content: $0.contentSize.height, visible: $0.containerSize.height)
      } action: { [scroll] old, new in
        metrics = new
        // The first layout reports the top; put the list back where it was before saving anything.
        if !restored, new.content > 0 {
          restored = true
          if let id = space?.id, let y = Self.savedOffset[id], y > 0 { position.scrollTo(y: y); return }
        }
        if let id = space?.id { Self.savedOffset[id] = new.offset }
        guard current else { return }
        scroll.metrics = new
        if old.offset != new.offset { scroll.showBar = true; scroll.tick += 1 }
      }
      .onChange(of: current) { _, now in if now { scroll.metrics = metrics } }
      .overlay {
        if current, chrome { // the ↓ button would sit on the recent-files stack
          ScrollChrome(model: scroll, theme: theme) {
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("end", anchor: .bottom) }
          }
        }
      }
      // Like Arc: when a tab becomes active (clicked, opened from Chrome, focused), scroll it into view.
      .onChange(of: state.selectedTab) { _, id in
        guard current, let id else { return }
        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id, anchor: .center) }
      }
    }
  }
}

/// While swiping, the neighbour Space's colour blends in as its page slides in.
struct SwipeTint: View {
  let state: SidebarState, systemDark: Bool
  var body: some View {
    let off = state.swipeOffset
    if off != 0, let n = state.swipeNeighbour(off), let s = state.space(at: n) {
      let t = Theme.of(s, systemDark: systemDark)
      LinearGradient(colors: [t.top, t.bottom], startPoint: .top, endPoint: .bottom)
        .opacity(min(1, abs(off) / M.width) * t.tintOpacity)
        .allowsHitTesting(false)
    }
  }
}

/// The line between pinned and Today tabs. Hovering it shows Arc's "↓ Clear", which sends this Space's
/// Today tabs to the Archive (⇧⌘K does the same; Cmd+Shift+T or the Library bring them back).
struct TodayDivider: View {
  let state: SidebarState, theme: Theme
  @State private var hovered = false
  var body: some View {
    HStack(spacing: 6) {
      Rectangle().fill(theme.muted.opacity(0.3)).frame(height: 1)
      if hovered, !(state.space?.today.isEmpty ?? true) {
        Button { withAnimation(.easeOut(duration: 0.2)) { state.clearToday() } } label: {
          Label("Clear", systemImage: "arrow.down").font(.system(size: 11, weight: .medium)).labelStyle(.titleAndIcon)
        }
        .buttonStyle(.plain).foregroundStyle(theme.muted).help("Archive this Space's Today tabs (⇧⌘K)")
      }
    }
    .padding(.horizontal, 18).frame(height: 13)
    .contentShape(Rectangle())
    .onHover { hovered = $0 }
  }
}

/// "Switch to Profile ›": show another Chrome profile's Spaces without first bringing its window to the front.
struct SwitchProfileMenu: View {
  let state: SidebarState
  var body: some View {
    if state.profiles.count > 1 {
      Menu("Switch to Profile") {
        ForEach(state.profiles) { p in
          Button((p.key == state.currentProfile ? "✓ " : "") + p.name) { state.showProfile(p.key) }
        }
      }
    }
  }
}
