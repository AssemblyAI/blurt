import BlurtDesign
import SwiftUI

private struct TabContentMargins: ViewModifier {
  @Environment(\.dynamicTypeSize)
  private var size

  func body(content: Content) -> some View {
    content
      .contentMargins(.top, DesignTokens.Metrics.appFormInset, for: .scrollContent)
      .contentMargins(
        .bottom,
        size.isAccessibilitySize ? DesignTokens.Metrics.glyphHit : DesignTokens.Metrics.appStackGap,
        for: .scrollContent
      )
  }
}

extension View {
  /// Native lists already account for the tab bar. Leave a little more room
  /// to scroll the final line clear of its floating edge at large sizes.
  func tabContentMargins() -> some View {
    modifier(TabContentMargins())
  }

  func compactForm() -> some View {
    listSectionSpacing(.compact)
      .contentMargins(.top, DesignTokens.Metrics.appFormInset, for: .scrollContent)
  }

  func secondaryAction() -> some View {
    buttonStyle(.borderedProminent)
      .tint(Color(uiColor: .secondarySystemGroupedBackground))
      .foregroundStyle(Color.primary)
  }

  func confirmAction() -> some View {
    buttonStyle(.borderedProminent).foregroundStyle(BlurtBrand.ctaText)
  }
}
