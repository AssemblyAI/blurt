import BlurtDesign
import SwiftUI

/// Keeps prominent actions legible when enabled or disabled on Liquid Glass toolbars.
private struct ConfirmAction: ViewModifier {
  @Environment(\.isEnabled)
  private var isEnabled

  func body(content: Content) -> some View {
    content
      .buttonStyle(.borderedProminent)
      .tint(BlurtBrand.cta)
      .foregroundStyle(isEnabled ? BlurtBrand.ctaText : Color.secondary)
  }
}

extension View {
  func confirmAction() -> some View {
    modifier(ConfirmAction())
  }
}
