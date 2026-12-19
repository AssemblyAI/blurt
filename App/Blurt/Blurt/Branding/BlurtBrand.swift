import SwiftUI

/// The brand palette comes from `App/BlurtiOS/Design/tokens.json` through
/// `DesignTokens`. Use `accent` for surfaces that follow system appearance.
/// The overlay uses fixed colors because it always has an ink background.
/// `scripts/design-sync.sh` generates the matching AccentColor asset so AppKit
/// controls, focus rings and text selection use the same greens.
enum BlurtBrand {
  /// `#67AD82` — the brand hue lifted for dark chrome (the overlay pill, and
  /// the wordmark on the app icon's near-black gradient).
  nonisolated static let greenOnDark = DesignTokens.Brand.green400

  /// The appearance-adaptive accent — `green700` under Aqua, `greenOnDark` under
  /// Dark Aqua — resolved from the asset catalog rather than rebuilt here, so
  /// a view that names it and a control the system tints for us can't disagree.
  ///
  /// Spelled out as a name of its own instead of leaving call sites to write
  /// `Color.accentColor`, because at those call sites the color is a *brand*
  /// decision (the row glyphs, the granted checkmark) and reads as one here.
  nonisolated static let accent = Color.accentColor

  /// `#1D1B16` — the brand ink, and the overlay pill's body in every state.
  /// Fixed rather than appearance-adaptive: the pill floats over whatever app
  /// the user is dictating into, so it can't take its cue from the app's own
  /// appearance the way a window can.
  nonisolated static let ink = DesignTokens.Brand.ink

  /// `#E67F36` — the pill's error text. The design keeps the body ink in every
  /// state and lets this carry the alarm, rather than flashing a red capsule.
  nonisolated static let errorOrange = DesignTokens.Brand.orange
}

extension BlurtBrand {
  /// The main window's backdrop: a pale wash of the brand green over the
  /// window colour, nearly white at the top and a touch greener down the
  /// window. The system background adapts to Dark Mode.
  nonisolated static var backdrop: some View {
    LinearGradient(colors: [accent.opacity(0.05), accent.opacity(0.16)], startPoint: .top, endPoint: .bottom)
      .background(Color(nsColor: .windowBackgroundColor))
  }
}
