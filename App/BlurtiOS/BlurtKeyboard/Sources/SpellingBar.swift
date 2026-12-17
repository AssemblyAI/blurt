import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// At most two choices fit between the menu and Start without moving either.
struct SpellingBar: View {
  let model: KeyboardModel
  let scheme: ColorScheme

  var body: some View {
    let suggestions = model.suggestions
    HStack(spacing: 0) {
      ForEach(suggestions.choices, id: \.self) { word in
        let automatic = suggestions.correction == word
        let original = suggestions.correction != nil && !automatic
        Button {
          if let proxy = model.proxy { suggestions.choose(word, in: proxy) }
        } label: {
          Text(verbatim: original ? "“\(word)”" : word)
            .font(.system(size: DesignTokens.Typography.sizeTerm, weight: automatic ? .semibold : .regular))
            .foregroundStyle(BlurtTint.legend(scheme))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, DesignTokens.Metrics.keyGap)
            .frame(maxWidth: .infinity)
            .frame(height: DesignTokens.Metrics.termHeight)
            .background(
              automatic ? BlurtTint.field(scheme) : Color.clear,
              in: .rect(cornerRadius: DesignTokens.Metrics.termRadius)
            )
            // Each half of the visible gap belongs to the nearest suggestion.
            .padding(.horizontal, DesignTokens.Metrics.styleChipGap)
            .frame(height: DesignTokens.Metrics.glyphHit)
            .background(Color.white.opacity(DesignTokens.Metrics.opacityHitArea))
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle())
        .accessibilityLabel(original ? "Keep \(word)" : "Use \(word)")
        .accessibilityHint(automatic ? "Space also accepts this correction." : "")
      }
    }
  }
}
