import BlurtDesign
import SwiftUI

/// Extend the hit area to the leading edge and across the adjacent gap
/// without displacing suggestions, Start, or the first row of keys.
struct KeyboardMenuButton: View {
  let scheme: ColorScheme
  let closing: Bool
  let action: () -> Void

  var body: some View {
    let leading = DesignTokens.Metrics.styleChipPad
    let gap = DesignTokens.Metrics.keyGap
    let diameter = DesignTokens.Metrics.glyphHit
    Button(action: action) {
      Image(systemName: closing ? "xmark" : "line.3.horizontal")
        .accessibilityHidden(true)
        .font(.title2.weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(BlurtTint.legend(scheme))
        .frame(width: diameter, height: diameter)
        .background(BlurtTint.field(scheme), in: Circle())
        .padding(.leading, leading)
        .padding(.trailing, gap)
        .padding(.bottom, gap)
        // The keyboard host passes through taps on fully transparent
        // pixels, even inside a SwiftUI content shape.
        .background(Color.white.opacity(DesignTokens.Metrics.opacityHitArea))
        .contentShape(Rectangle())
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel(closing ? "Close menu" : "Keyboard menu")
    .accessibilitySortPriority(1)
  }
}
