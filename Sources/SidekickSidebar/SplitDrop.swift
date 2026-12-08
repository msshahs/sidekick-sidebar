import AppKit

/// Arc's "drag a tab onto the page to split": while a sidebar tab is dragged over the page, the current page
/// moves to one side (the real browser window) and an outlined empty slot opens on the other side with a dark
/// card for the dragged tab. Dropping makes the split; leaving the page or letting go elsewhere undoes the preview.
@MainActor final class SplitDropOverlay {
  /// Side changed while hovering: true = new pane on the left, nil = left the page (restore).
  var onPreview: ((Bool?) -> Void)?
  /// Dropped: (dragged tab id, new pane on the left).
  var onDrop: ((String, Bool) -> Void)?
  private var panel: NSPanel?
  private var timer: Timer?

  func begin(page: NSRect, panes: Int, title: String, icon: NSImage?) {
    end()
    let p = NSPanel(contentRect: page, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.level = .floating
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.isReleasedWhenClosed = false
    let view = DropView(frame: NSRect(origin: .zero, size: page.size), panes: panes, title: title, icon: icon)
    view.onSide = { [weak self] in self?.onPreview?($0) }
    view.onDrop = { [weak self] id, left in self?.onDrop?(id, left); self?.end() }
    p.contentView = view
    p.orderFrontRegardless()
    panel = p
    // The drag runs in its own event loop; watch for the mouse being released anywhere (cancelled drag).
    let t = Timer(timeInterval: 0.1, repeats: true) { _ in
      MainActor.assumeIsolated { [weak self] in
        guard NSEvent.pressedMouseButtons & 1 == 0, let self, self.panel != nil else { return }
        if (self.panel?.contentView as? DropView)?.side != nil { self.onPreview?(nil) }
        self.end()
      }
    }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func end() {
    timer?.invalidate(); timer = nil
    panel?.orderOut(nil); panel = nil
  }
}

private final class DropView: NSView {
  var onSide: ((Bool?) -> Void)?
  var onDrop: ((String, Bool) -> Void)?
  private(set) var side: Bool?
  private let panes: Int
  private let slot = CALayer(), card = CALayer(), iconLayer = CALayer(), label = CATextLayer()

  init(frame: NSRect, panes: Int, title: String, icon: NSImage?) {
    self.panes = panes
    super.init(frame: frame)
    wantsLayer = true
    layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor // invisible, but still receives the drag
    registerForDraggedTypes([.string])
    // Arc's empty slot: dark, rounded, thin light outline.
    slot.backgroundColor = NSColor(red: 0.12, green: 0.13, blue: 0.24, alpha: 1).cgColor
    slot.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
    slot.borderWidth = 2
    slot.cornerRadius = 10
    slot.opacity = 0
    // Arc's dragged-tab card: near-black, rounded, favicon over a bold title.
    card.backgroundColor = NSColor(red: 0.02, green: 0.01, blue: 0.05, alpha: 1).cgColor
    card.cornerRadius = 16
    card.bounds = CGRect(x: 0, y: 0, width: 145, height: 220)
    iconLayer.contents = icon
    iconLayer.contentsGravity = .resizeAspect
    iconLayer.frame = CGRect(x: 62, y: 128, width: 20, height: 20)
    label.string = title
    label.font = NSFont.systemFont(ofSize: 13, weight: .bold)
    label.fontSize = 13
    label.alignmentMode = .center
    label.isWrapped = true
    label.truncationMode = .end
    label.foregroundColor = NSColor.white.cgColor
    label.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
    label.frame = CGRect(x: 12, y: 60, width: 121, height: 56)
    card.addSublayer(iconLayer)
    card.addSublayer(label)
    slot.addSublayer(card)
    layer?.addSublayer(slot)
  }
  required init?(coder: NSCoder) { fatalError() }

  /// The new pane's share of the page: one slice of (panes + 1), at the left or right end.
  private func slotFrame(left: Bool) -> CGRect {
    let w = bounds.width / CGFloat(panes + 1)
    return CGRect(x: left ? 0 : bounds.width - w, y: 0, width: w, height: bounds.height).insetBy(dx: 4, dy: 4)
  }

  private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
    let left = convert(sender.draggingLocation, from: nil).x < bounds.midX
    if left != side {
      let first = side == nil
      side = left
      CATransaction.begin()
      CATransaction.setAnimationDuration(first ? 0 : 0.2)
      CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
      slot.frame = slotFrame(left: left)
      card.position = CGPoint(x: slot.bounds.midX, y: slot.bounds.midY + 60)
      CATransaction.commit()
      CATransaction.begin(); CATransaction.setAnimationDuration(0.15); slot.opacity = 1; CATransaction.commit()
      onSide?(left)
    }
    return .move
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
  override func draggingExited(_ sender: NSDraggingInfo?) {
    side = nil
    slot.opacity = 0
    onSide?(nil)
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let id = sender.draggingPasteboard.string(forType: .string), let left = side else { return false }
    side = nil
    onDrop?(id, left)
    return true
  }
}
