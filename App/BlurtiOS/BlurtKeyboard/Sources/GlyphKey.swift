import BlurtDesign
import SwiftUI

/// A keyboard icon with a full-size touch target.
struct GlyphKey: View {
  let symbol: String
  let tint: Color
  let label: String
  var fill: Color = .clear
  let action: () -> Void
  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion
  @State private var pressed = false

  var body: some View {
    let slop = KeyboardTouchCoordinator.modifierSlop
    Circle()
      .fill(fill)
      .frame(width: DesignTokens.Metrics.glyphHit, height: DesignTokens.Metrics.glyphHit)
      .overlay {
        Image(systemName: symbol)
          .accessibilityHidden(true)
          .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: DesignTokens.Typography.weightGlyph))
          .foregroundStyle(tint)
      }
      .brightness(pressed ? DesignTokens.Metrics.opacityPressBrighten : 0)
      .keyboardHighlight(pressed: pressed, reduceMotion: reduceMotion)
      .keyboardHitArea()
      .gesture(
        KeyTouchGesture(
          onChanged: { sample in
            pressed = abs(sample.translation.width) <= slop && abs(sample.translation.height) <= slop
          },
          onEnded: { sample in
            let hit = abs(sample.translation.width) <= slop && abs(sample.translation.height) <= slop
            pressed = false
            if hit { action() }
          },
          onCancelled: { pressed = false }
        )
      )
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(label)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { action() }
  }
}
