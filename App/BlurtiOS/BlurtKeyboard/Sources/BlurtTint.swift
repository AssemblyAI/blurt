import BlurtDesign
import SwiftUI

/// The mic and meter use Blurt green in the host's scheme.
/// Keys and toolbar labels match Apple's measured iOS keyboard palette
/// for both iOS 26 Liquid Glass and iOS 18 Classic appearances.
enum BlurtTint {
  /// Classic Shift / Caps Lock uses a light cap with a black symbol.
  static let activeShiftLegend = Color.black

  /// Accented primary return key (Go, Search, Send, Done, Join, Route, Continue).
  static let accentedReturnFill = Color(uiColor: .systemBlue)
  static let accentedReturnLegend = Color.white

  /// The disabled key lets the keyboard material show through.
  static func disabledReturnFill(_ scheme: ColorScheme) -> Color {
    legend(scheme).opacity(scheme == .dark ? 0.40 : 0.15)  // literal-ok: measured disabled Return fill
  }

  static func disabledReturnLegend(_ scheme: ColorScheme) -> Color {
    legend(scheme).opacity(0.10)  // literal-ok: measured disabled Return glyph
  }

  static func signal(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? DesignTokens.Themes.darkSignal : DesignTokens.Themes.lightSignal
  }

  static func activeShiftFill(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(white: 214 / 255.0) : .white
  }

  /// A key's legend on Apple's keyboard: the words and glyphs in the bar and on keys.
  static func legend(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color.white : Color.black
  }

  /// Secondary muted legend on iPad dual-legend keys.
  static func secondaryLegend(_ scheme: ColorScheme) -> Color {
    legend(scheme).opacity(scheme == .dark ? 0.50 : 0.45)  // literal-ok: Apple iPad dual-legend opacity
  }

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

  /// A standard letter key's cap on Apple's keyboard (also menu, status and cancel controls).
  static func field(_ scheme: ColorScheme) -> Color {
    if KeyboardState.isGlass {
      return scheme == .dark ? Color(white: 61 / 255.0) : .white
    }
    return scheme == .dark ? Color(red: 0.420, green: 0.420, blue: 0.420) : Color.white
  }

  /// A modifier key's cap (Shift, Delete, 123, Return, Emoji, Globe, Dismiss).
  /// On iOS 26 Liquid Glass, modifier caps match letter caps; on iOS 18 Classic they are darker.
  static func modifier(_ scheme: ColorScheme) -> Color {
    if KeyboardState.isGlass {
      return field(scheme)
    }
    return scheme == .dark
      ? Color(red: 0.275, green: 0.275, blue: 0.275)
      : Color(red: 0.678, green: 0.702, blue: 0.737)
  }

  /// Pressed key cap fill.
  static func pressed(_ scheme: ColorScheme, isModifier: Bool) -> Color {
    if scheme == .dark {
      return isModifier ? Color(red: 0.52, green: 0.52, blue: 0.52) : Color(red: 0.48, green: 0.48, blue: 0.48)
    }
    // Classic modifiers brighten on touch. Glass modifiers already start white.
    if KeyboardState.isGlass {
      return Color(red: 196 / 255.0, green: 196 / 255.0, blue: 200 / 255.0)
    }
    return isModifier ? Color.white : Color(red: 0.84, green: 0.85, blue: 0.88)
  }

  /// Subtle bottom drop shadow under each key cap on classic (iOS 18) keyboards.
  /// iOS 26 Liquid Glass keys sit flat without a drop shadow.
  static func keyShadow(_ scheme: ColorScheme) -> Color {
    if KeyboardState.isGlass {
      return Color.clear
    }
    return Color.black.opacity(scheme == .dark ? 0.45 : 0.35)  // literal-ok: Apple classic iOS 18 key cap shadow
  }
}
