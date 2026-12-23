import BlurtDesign
import SwiftUI

/// Extend the hit area to the leading edge and across the adjacent gap
/// without displacing suggestions, the mic, or the first row of keys.
struct KeyboardMenuButton: View {
  enum Control: String {
    case menu = "Keyboard menu"
    case close = "Close menu"
    case back = "Back"

    var symbol: String {
      switch self {
      case .menu:
        "line.3.horizontal"

      case .close:
        "xmark"

      case .back:
        "chevron.backward"
      }
    }
  }

  let scheme: ColorScheme
  let control: Control
  var besideSuggestions = false
  let action: () -> Void

  var body: some View {
    let leading = DesignTokens.Metrics.styleChipPad
    let gap = DesignTokens.Metrics.keyGap
    let diameter = DesignTokens.Metrics.glyphHit
    Button(action: action) {
      Image(systemName: control.symbol)
        .accessibilityHidden(true)
        .font(.title2.weight(.semibold))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .foregroundStyle(BlurtTint.legend(scheme))
        .frame(width: diameter, height: diameter)
        .background(BlurtTint.field(scheme), in: Circle())
        .padding(.leading, leading)
        // Only extend the hit area when the first suggestion doesn't use the gap.
        .padding(.trailing, besideSuggestions ? 0 : gap)
        .padding(.bottom, gap)
        .keyboardHitArea(BlurtTint.field(scheme))
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel(control.rawValue)
    .accessibilitySortPriority(1)
  }
}
