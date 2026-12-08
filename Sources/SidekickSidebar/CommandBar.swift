import AppKit
import Observation
import SidebarCore
import SwiftUI

/// What's typed and which row is chosen.
@MainActor @Observable final class CommandBarModel {
  var text = ""
  var selected = 0
  /// Cmd+L / address pill: load in the current tab. Cmd+T / Cmd+N: new tab.
  var inCurrentTab = false
  /// Bumped on every open: refocus the field and select its text (so typing replaces it, like Arc).
  var opened = 0
}

/// Arc's command bar: a floating search box over the page. It takes the keyboard without making the
/// sidebar app "active", so the browser stays the app in front (like Spotlight).
@MainActor final class CommandBar {
  private let model = CommandBarModel()
  private var panel: CommandPanel?
  private let state: SidebarState
  /// The browser area (AppKit screen coordinates) to center over.
  private let area: () -> NSRect?
  private var top: CGFloat = 0
  static let width: CGFloat = 670

  init(state: SidebarState, area: @escaping () -> NSRect?) { (self.state, self.area) = (state, area) }

  var isOpen: Bool { panel?.isVisible == true }

  func show(inCurrentTab: Bool) {
    model.inCurrentTab = inCurrentTab
    // Cmd+L starts with the current page's address, selected, like Arc.
    let current = state.selectedTab.flatMap { state.liveInfo[$0]?.url ?? state.find($0)?.url }
    model.text = inCurrentTab ? (current ?? "") : ""
    model.selected = 0
    model.opened += 1
    let panel = self.panel ?? makePanel()
    guard let rect = area() ?? NSScreen.main?.visibleFrame else { return }
    let width = min(Self.width, rect.width - 40)
    top = rect.maxY - rect.height * 0.18
    panel.setFrame(NSRect(x: rect.midX - width / 2, y: top - 66, width: width, height: 66), display: false)
    panel.makeKeyAndOrderFront(nil)
  }

  func close() {
    panel?.orderOut(nil)
    state.splitAnchor = nil // Esc cancels a pending "New Split"
  }

  /// Keeps the top edge fixed while the list grows or shrinks.
  private func resize(height: CGFloat) {
    guard let panel else { return }
    var f = panel.frame
    f.origin.y = top - height; f.size.height = height
    panel.setFrame(f, display: true)
  }

  private func makePanel() -> CommandPanel {
    let p = CommandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.level = .floating + 1 // above the sidebar
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.hidesOnDeactivate = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    p.onResignKey = { [weak self] in self?.close() } // clicking anywhere else closes it, like Arc
    p.contentView = NSHostingView(rootView: CommandBarView(model: model, state: state,
      onDone: { [weak self] in self?.close() },
      onHeight: { [weak self] in self?.resize(height: $0) }))
    panel = p
    return p
  }
}

final class CommandPanel: NSPanel {
  var onResignKey: (() -> Void)?
  override var canBecomeKey: Bool { true } // borderless panels can't take the keyboard by default
  override func resignKey() { super.resignKey(); onResignKey?() }
}

struct CommandBarView: View {
  @Bindable var model: CommandBarModel
  let state: SidebarState
  let onDone: () -> Void
  let onHeight: (CGFloat) -> Void
  @FocusState private var focused: Bool

  private var results: [CommandResult] {
    CommandSearch.results(for: model.text, layout: state.layout, favorites: state.favorites, spaceIndex: state.spaceIndex)
  }

  var body: some View {
    let rows = results
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(Color(hex: 0x6B7080))
        TextField("Search or Enter URL…", text: $model.text)
          .textFieldStyle(.plain).font(.system(size: 17)).focused($focused)
          .onSubmit { run(rows) }
          .onKeyPress(.downArrow) { move(1, rows.count); return .handled }
          .onKeyPress(.upArrow) { move(-1, rows.count); return .handled }
          .onKeyPress(.escape) { onDone(); return .handled }
      }
      .padding(.horizontal, 18).frame(height: 62)
      if !rows.isEmpty {
        Rectangle().fill(Color.black.opacity(0.07)).frame(height: 1).padding(.horizontal, 12)
        VStack(spacing: 2) {
          ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
            ResultRow(result: r, selected: i == model.selected)
              .contentShape(Rectangle())
              .onTapGesture { model.selected = i; run(rows) }
              .onHover { if $0 { model.selected = i } }
          }
        }
        .padding(8)
      }
    }
    .frame(width: CommandBar.width)
    .background(
      RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0xEEF1F7).opacity(0.97))
        .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
    )
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .environment(\.colorScheme, .light)
    .onAppear { focusAndSelect() }
    .onChange(of: model.opened) { focusAndSelect() }
    .onChange(of: model.text) { model.selected = 0 }
    .onChange(of: rows.count, initial: true) { _, n in onHeight(62 + (n == 0 ? 0 : 1 + 16 + CGFloat(n) * 46 - 2)) }
  }

  private func focusAndSelect() {
    focused = true
    DispatchQueue.main.async { NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil) }
  }

  private func move(_ by: Int, _ count: Int) {
    guard count > 0 else { return }
    model.selected = (model.selected + by + count) % count
  }

  private func run(_ rows: [CommandResult]) {
    guard rows.indices.contains(model.selected) else { return }
    state.run(rows[model.selected], inCurrentTab: model.inCurrentTab)
    onDone()
  }
}

/// One result: icon, title, and Arc's right-hand hint ("Switch to Tab →" or the other Space's name).
struct ResultRow: View {
  let result: CommandResult, selected: Bool
  var body: some View {
    HStack(spacing: 12) {
      icon.frame(width: 20, height: 20)
      Text(result.title).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.tail)
      Spacer(minLength: 8)
      if let hint {
        Text(hint).font(.system(size: 13)).foregroundStyle(selected ? .white : Color(hex: 0x5F6575)) // AA on both
        Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
          .frame(width: 22, height: 22)
          .background(selected ? .white.opacity(0.25) : Color.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
      }
    }
    .foregroundStyle(selected ? .white : Color(hex: 0x1D1D24))
    .padding(.horizontal, 12).frame(height: 44)
    .background(selected ? Color(hex: 0x5B6178) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }

  private var hint: String? {
    if case let .tab(_, space) = result.kind { return space ?? "Switch to Tab" }
    return nil
  }

  @ViewBuilder private var icon: some View {
    switch result.kind {
    case let .tab(id, _):
      if let img = FaviconCache.image(for: id, url: result.url) { Image(nsImage: img).resizable().clipShape(RoundedRectangle(cornerRadius: 4)) }
      else { Image(systemName: "globe").font(.system(size: 15)) }
    case .url: Image(systemName: "globe").font(.system(size: 15))
    case .search: Image(systemName: "magnifyingglass").font(.system(size: 15))
    }
  }
}
