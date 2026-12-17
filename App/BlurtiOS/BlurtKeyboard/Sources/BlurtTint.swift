import BlurtDesign
import KeyboardKit
import SwiftUI

/// Start, finish and term editing use Blurt green in the host's scheme.
/// Keys and toolbar labels follow KeyboardKit's palette.
enum BlurtTint {
  static func signal(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? DesignTokens.Themes.darkSignal : DesignTokens.Themes.lightSignal
  }

  static func modifier() -> Color {
    Color.black.opacity(DesignTokens.Metrics.keyModifierOpacity)
  }

  /// A key's legend on Apple's keyboard: the words and glyphs in the bar.
  static func legend(_ scheme: ColorScheme) -> Color { Color.keyboardButtonForeground(for: scheme) }

  /// A key's cap on Apple's keyboard: the term field and the chip.
  static func field(_ scheme: ColorScheme) -> Color { Color.keyboardButtonBackground(for: scheme) }

  /// The hairline under a key on Apple's keyboard: the field's and the chip's edge.
  static func edge(_ scheme: ColorScheme) -> Color { Color.keyboardButtonShadow(for: scheme) }
}
