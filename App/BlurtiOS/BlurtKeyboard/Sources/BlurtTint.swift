import BlurtDesign
import KeyboardKit
import SwiftUI

/// The mic and meter use Blurt green in the host's scheme.
/// Keys and toolbar labels follow KeyboardKit's palette.
enum BlurtTint {
  static func signal(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? DesignTokens.Themes.darkSignal : DesignTokens.Themes.lightSignal
  }

  /// A key's legend on Apple's keyboard: the words and glyphs in the bar.
  static func legend(_ scheme: ColorScheme) -> Color { Color.keyboardButtonForeground(for: scheme) }

  /// The suggestion row has lighter lettering than the keys below it.
  static func suggestion(_ scheme: ColorScheme, automatic: Bool = false) -> Color {
    if #unavailable(iOS 26) {
      return legend(scheme).opacity(automatic ? 1 : DesignTokens.Metrics.opacityClassicTerm)
    }
    let dark = scheme == .dark
    if automatic {
      return legend(scheme).opacity(dark ? 1 : DesignTokens.Metrics.opacityAutoText)
    }
    return legend(scheme).opacity(dark ? DesignTokens.Metrics.opacityTermDark : DesignTokens.Metrics.opacityTermLight)
  }

  /// A key's cap on Apple's keyboard: menu, status and cancel controls.
  static func field(_ scheme: ColorScheme) -> Color { Color.keyboardButtonBackground(for: scheme) }
}
