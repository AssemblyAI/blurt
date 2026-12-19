import SwiftUI

/// A capsule of a fixed width, centered in whatever space it's given — the
/// overlay pill's body shape, which the morph animates from a circle (width ==
/// height) out to the full pill. An `InsettableShape` so it can both fill and
/// `strokeBorder`, and so `width` is animatable by `OverlayView`'s
/// `.animation(value: state)`.
nonisolated struct CenteredCapsule: InsettableShape {
  var width: CGFloat
  var inset: CGFloat = 0

  var animatableData: CGFloat {
    get { width }
    set { width = newValue }
  }

  func path(in rect: CGRect) -> Path {
    let clamped = min(width, rect.width)
    let box = CGRect(
      x: rect.midX - clamped / 2 + inset,
      y: rect.minY + inset,
      width: max(0, clamped - inset * 2),
      height: max(0, rect.height - inset * 2)
    )
    return Capsule().path(in: box)
  }

  func inset(by amount: CGFloat) -> some InsettableShape {
    var copy = self
    copy.inset += amount
    return copy
  }
}
