import SidebarCore
import SwiftUI
import UniformTypeIdentifiers

/// Arc-style drop targets on sidebar rows (measured in Arc): while dragging over a row,
/// - its top edge shows a white line above it (the tab lands there),
/// - its bottom edge shows the line below it,
/// - its middle shows a split preview for a tab (merge into a split view) or lights up a folder (put it inside).
/// Each row keeps its own highlight, so only the row under the pointer redraws while dragging.
struct RowDropZones: ViewModifier {
  let id: String
  let isFolder: Bool
  let state: SidebarState
  @State private var zone: Zone?

  enum Zone { case above, below, merge, into }

  func body(content: Content) -> some View {
    content
      .overlay(alignment: zone == .above ? .top : .bottom) {
        if zone == .above || zone == .below { InsertLine().offset(y: zone == .above ? -1.5 : 1.5).allowsHitTesting(false) }
      }
      .overlay {
        if zone == .merge {
          // The row splits in two: the dropped tab takes the right half, like Arc's preview.
          HStack(spacing: 4) {
            Color.clear
            RoundedRectangle(cornerRadius: M.radius - 2, style: .continuous).fill(.white.opacity(0.35))
          }
          .padding(.horizontal, M.inset + 3).padding(.vertical, 3)
          .allowsHitTesting(false)
        } else if zone == .into {
          RoundedRectangle(cornerRadius: M.radius, style: .continuous).fill(.white.opacity(0.22))
            .padding(.horizontal, M.inset).allowsHitTesting(false)
        }
      }
      .onDrop(of: [.utf8PlainText, .plainText], delegate: Delegate(id: id, isFolder: isFolder, state: state, zone: $zone))
  }

  struct Delegate: DropDelegate {
    let id: String, isFolder: Bool, state: SidebarState
    @Binding var zone: Zone?

    private func zone(at y: CGFloat) -> Zone? {
      guard let dragged = state.dragging, dragged != id else { return nil }
      let edge = M.rowHeight * 0.28 // the outer ~quarter of the row at each edge places above/below
      if y < edge { return .above }
      if y > M.rowHeight - edge { return .below }
      if isFolder { return .into }
      return state.canMerge(dragged, into: id) ? .merge : (y < M.rowHeight / 2 ? .above : .below)
    }

    func validateDrop(info: DropInfo) -> Bool { state.dragging != nil }
    func dropEntered(info: DropInfo) { set(zone(at: info.location.y)) }
    func dropUpdated(info: DropInfo) -> DropProposal? { set(zone(at: info.location.y)); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { set(nil) }

    private func set(_ z: Zone?) { if zone != z { zone = z } }

    func performDrop(info: DropInfo) -> Bool {
      let z = zone(at: info.location.y)
      set(nil)
      guard let z, let provider = info.itemProviders(for: [.utf8PlainText, .plainText]).first else { return false }
      let (target, state) = (id, state)
      // The item's own text is the truth (the "dragging" hint only drives the preview).
      _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
        guard let dragged = obj as? String else { return }
        Task { @MainActor in
          state.dragging = nil
          guard dragged != target, state.find(dragged) != nil else { return }
          switch z {
          case .above: state.undoable { state.move(dragged, to: .before(target)) }
          case .below: state.undoable { state.move(dragged, to: .after(target)) }
          case .into: state.undoable { state.move(dragged, to: .into(target)) }
          case .merge: state.merge(dragged, into: target) // also shows them side by side in the browser
          }
        }
      }
      return true
    }
  }
}

/// Arc's insertion marker: a white 2pt line with a small open circle at its left end.
struct InsertLine: View {
  var body: some View {
    HStack(spacing: 0) {
      Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 7, height: 7)
      Rectangle().fill(.white).frame(height: 2)
    }
    .padding(.horizontal, M.inset + 4)
    .frame(height: 7)
  }
}

extension View {
  func rowDropZones(_ id: String, folder: Bool = false, state: SidebarState) -> some View {
    modifier(RowDropZones(id: id, isFolder: folder, state: state))
  }
}
