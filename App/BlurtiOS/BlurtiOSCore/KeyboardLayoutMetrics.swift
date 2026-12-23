package import CoreFoundation

/// Key cap and row geometry for a keyboard profile.
package nonisolated struct KeyboardLayoutMetrics: Equatable, Hashable, Sendable {
  /// Platform-neutral edge insets for `BlurtiOSCore` (no SwiftUI dependency).
  package struct EdgeInsets: Equatable, Hashable, Sendable {
    package let top: CGFloat
    package let leading: CGFloat
    package let bottom: CGFloat
    package let trailing: CGFloat

    package init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
      self.top = top
      self.leading = leading
      self.bottom = bottom
      self.trailing = trailing
    }
  }

  package let rowHeight: CGFloat
  package let keyGap: CGFloat
  package let rowGap: CGFloat
  package let cornerRadius: CGFloat
  package let edgeInsets: EdgeInsets
  package let sideGap: CGFloat
  /// Minimum center gap separating the left and right halves on a split keyboard.
  package let splitGap: CGFloat
  /// Maximum width of each half on a split keyboard so outer keys stay within thumb reach.
  package let maxSplitHalfWidth: CGFloat

  package var capHeight: CGFloat {
    rowHeight - rowGap
  }

  package init(
    rowHeight: CGFloat,
    keyGap: CGFloat,
    rowGap: CGFloat,
    cornerRadius: CGFloat,
    edgeInsets: EdgeInsets,
    sideGap: CGFloat = 0,
    splitGap: CGFloat = 0,
    maxSplitHalfWidth: CGFloat = 0
  ) {
    self.rowHeight = rowHeight
    self.keyGap = keyGap
    self.rowGap = rowGap
    self.cornerRadius = cornerRadius
    self.edgeInsets = edgeInsets
    self.sideGap = sideGap
    self.splitGap = splitGap
    self.maxSplitHalfWidth = maxSplitHalfWidth
  }
}
