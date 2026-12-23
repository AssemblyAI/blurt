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
  /// Highlight on contact. Only the cap fill fades back on release, so the
  /// key's label, hit target and action never wait for a visual transition.
  func keyboardHighlight(pressed: Bool, reduceMotion: Bool) -> some View {
    animation(pressed || reduceMotion ? nil : .linear(duration: 0.016), value: pressed)  // literal-ok: key release
  }

  /// The host passes taps through fully transparent pixels, even inside
  /// a content shape. Keep the padded area between keys tappable.
  func keyboardHitArea(_ fill: Color = .white) -> some View {
    background(fill.opacity(DesignTokens.Metrics.opacityHitArea))
      .contentShape(Rectangle())
  }
}
