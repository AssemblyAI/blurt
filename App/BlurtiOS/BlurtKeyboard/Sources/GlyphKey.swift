import BlurtDesign
import SwiftUI

/// A keyboard icon with a full-size touch target.
struct GlyphKey: View {
  let symbol: String
  let tint: Color
  let label: String
  var fill: Color = .clear
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: DesignTokens.Typography.weightGlyph))
        .foregroundStyle(tint)
        .frame(width: DesignTokens.Metrics.glyphHit, height: DesignTokens.Metrics.glyphHit)
        .background(fill, in: Circle())
        .contentShape(Rectangle())
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel(label)
  }
}
