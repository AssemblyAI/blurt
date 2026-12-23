import AppKit
import BlurtEngine

extension OverlayWindowController {
  func targetPanelSize(forPillWidth width: CGFloat, preview: Bool) -> CGSize {
    let contentWidth = preview ? max(width, Self.previewMaxWidth) : width
    let contentHeight = Self.pillSize.height + (preview ? Self.previewSlotHeight : 0)
    return OverlayPlacement.panelSize(
      pillSize: CGSize(width: contentWidth, height: contentHeight),
      shadowMargin: Self.shadowMargin
    )
  }

  func panelNeedsResize(forPillWidth width: CGFloat, preview: Bool) -> Bool {
    targetPanelSize(forPillWidth: width, preview: preview) != panel.frame.size
  }

  /// Resizes the panel to hold a `width`-wide pill, plus the live preview slot
  /// above it when `preview` is true. Widening grows evenly on both sides so
  /// the pill stays horizontally centred; height grows strictly upward so the
  /// pill's bottom anchor never jumps. Returning to the standard size restores
  /// `reposition()`. A programmatic move either way, so it isn't persisted.
  func resizePanel(toPillWidth width: CGFloat, preview: Bool) {
    let target = targetPanelSize(forPillWidth: width, preview: preview)
    let deltaX = target.width - panel.frame.width
    let deltaY = target.height - panel.frame.height
    guard deltaX != 0 || deltaY != 0 else {
      return
    }
    var frame = panel.frame
    frame.origin.x -= deltaX / 2
    frame.size.width += deltaX
    frame.size.height += deltaY
    let widened = width > Self.pillSize.width || preview
    if widened, let screen = panel.screen ?? NSScreen.main {
      frame.origin.x =
        OverlayPlacement.clamped(
          origin: frame.origin, size: frame.size, into: screen.visibleFrame
        ).x
      // Only pull down if expanding upward pushed the preview bubble above the screen top.
      if preview, frame.maxY > screen.visibleFrame.maxY {
        frame.origin.y = screen.visibleFrame.maxY - frame.size.height
      }
    }
    if width == Self.pillSize.width, !preview, let origin = standardPanelOrigin(for: frame.size) {
      frame.origin = origin
    }
    suppressOriginPersist = true
    panel.setFrame(frame, display: false)
    suppressOriginPersist = false
  }

  func reposition() {
    guard let origin = standardPanelOrigin(for: panel.frame.size) else {
      return
    }
    suppressOriginPersist = true
    panel.setFrameOrigin(origin)
    suppressOriginPersist = false
  }

  private func standardPanelOrigin(for size: CGSize) -> CGPoint? {
    guard let main = NSScreen.main else {
      return nil
    }
    // All the placement policy — which screen, default bottom-center, the
    // clearance, the pill-vs-panel shadow correction, and clamping a stale
    // dragged origin back on screen — is the engine's `OverlayPlacement`,
    // unit-tested there. This passes only what the shell owns: the panel size,
    // the screens, and the shadow inset.
    let extraWidth = size.width - Self.panelSize.width
    let customOrigin = Self.originStore.origin.map { CGPoint(x: $0.x - extraWidth / 2, y: $0.y) }
    let visibleFrame = OverlayPlacement.visibleFrame(
      for: customOrigin,
      panelSize: size,
      among: NSScreen.screens.map(\.visibleFrame),
      fallback: main.visibleFrame
    )
    return OverlayPlacement.panelOrigin(
      panelSize: size,
      visibleFrame: visibleFrame,
      customOrigin: customOrigin,
      shadowMargin: Self.shadowMargin
    )
  }

  func handleDidMove() {
    guard !suppressOriginPersist else {
      return
    }
    let origin = panel.frame.origin
    Self.originStore.origin = CGPoint(x: origin.x + extraPanelWidth / 2, y: origin.y)
  }
}
