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
    suppressOriginPersist = true
    panel.setFrame(frame, display: false)
    suppressOriginPersist = false
    if width == Self.pillSize.width, !preview { reposition() }
  }

  func reposition() {
    guard let main = NSScreen.main else {
      return
    }
    // All the placement policy — which screen, default bottom-center, the
    // clearance, the pill-vs-panel shadow correction, and clamping a stale
    // dragged origin back on screen — is the engine's `OverlayPlacement`,
    // unit-tested there. This passes only what the shell owns: the panel size,
    // the screens, and the shadow inset.
    let customOrigin = Self.originStore.origin.map { CGPoint(x: $0.x - extraPanelWidth / 2, y: $0.y) }
    let visibleFrame = OverlayPlacement.visibleFrame(
      for: customOrigin,
      panelSize: panel.frame.size,
      among: NSScreen.screens.map(\.visibleFrame),
      fallback: main.visibleFrame
    )
    let origin = OverlayPlacement.panelOrigin(
      panelSize: panel.frame.size,
      visibleFrame: visibleFrame,
      customOrigin: customOrigin,
      shadowMargin: Self.shadowMargin
    )
    suppressOriginPersist = true
    panel.setFrameOrigin(origin)
    suppressOriginPersist = false
  }

  func handleDidMove() {
    guard !suppressOriginPersist else {
      return
    }
    let origin = panel.frame.origin
    Self.originStore.origin = CGPoint(x: origin.x + extraPanelWidth / 2, y: origin.y)
  }
}
