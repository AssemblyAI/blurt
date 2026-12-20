import BlurtDesign
import SwiftUI

/// A key lightens while the finger is on it, the way the system's change
/// shade, instead of the default button dimming.
struct KeyPressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .brightness(configuration.isPressed ? DesignTokens.Metrics.opacityPressBrighten : 0)
  }
}

extension View {
  /// The host passes taps through fully transparent pixels, even inside
  /// a content shape. Keep the padded area between keys tappable.
  func keyboardHitArea(_ fill: Color = .white) -> some View {
    background(fill.opacity(DesignTokens.Metrics.opacityHitArea))
      .contentShape(Rectangle())
  }
}
