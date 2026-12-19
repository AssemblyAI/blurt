import SwiftUI

/// A vertical text field in a Form grows under the keyboard if left
/// unbounded. Scroll within the field so the insertion point stays visible.
private struct DraftLines: ViewModifier {
  let minimum: Int
  @Environment(\.dynamicTypeSize)
  private var size

  func body(content: Content) -> some View {
    content.lineLimit(minimum...(size.isAccessibilitySize ? 3 : 6))
  }
}

extension View {
  func draftLines(minimum: Int = 3) -> some View {
    modifier(DraftLines(minimum: minimum))
  }
}
