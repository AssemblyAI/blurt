import SwiftUI

// Blurt deploys to macOS 26+, where Liquid Glass button styles are always
// available. This helper centralizes the brand choice between `.glass` and
// `.borderedProminent` so call sites stay a single modifier.
extension View {
  /// Liquid Glass button style for standard actions and `.borderedProminent`
  /// for primary actions.
  ///
  /// `prominent` stays `.borderedProminent` rather than `.glassProminent`.
  /// `.glassProminent` tints its *material* rather than filling with the
  /// accent, which lands a filled button at `#007723` while the wordmark and
  /// every plain accent use render `#01762F` — close, but visibly less blue
  /// side by side. `.borderedProminent` paints the accent flat, so the filled
  /// buttons match the brand exactly. It's still a system style, so
  /// hover/press chrome, sizing and the accessibility fallbacks all come from
  /// AppKit rather than a hand-rolled fill.
  @ViewBuilder
  func glassButtonStyle(prominent: Bool = false) -> some View {
    if prominent {
      buttonStyle(.borderedProminent)
    } else {
      buttonStyle(.glass)
    }
  }
}
