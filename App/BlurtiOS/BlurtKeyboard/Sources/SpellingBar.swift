import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The quoted word stays on the left and a correction stays in the middle,
/// even when the checker has no further alternatives.
struct SpellingBar: View {
  let model: BlurtiOSCore.KeyboardModel
  let scheme: ColorScheme
  let capsLocked: Bool

  var body: some View {
    let suggestions = model.suggestions
    let choices = suggestions.choices(capsLocked: capsLocked)
    HStack(spacing: 0) {
      ForEach(0..<3) { index in
        if index > 0 {
          Divider()
            .frame(height: DesignTokens.Metrics.voicebarHeight / 2)  // literal-ok: half the toolbar
            .accessibilityHidden(true)
        }
        if index < choices.count {
          choice(choices[index], original: index == 0 && suggestions.original == choices[index])
        } else {
          Color.clear.frame(minWidth: 0, maxWidth: .infinity).accessibilityHidden(true)
        }
      }
    }
  }

  private var highlight: some Shape {
    if #available(iOS 26, *) {
      return AnyShape(Capsule())
    }
    return AnyShape(RoundedRectangle(cornerRadius: DesignTokens.Metrics.termRadius))
  }

  private func choice(_ word: String, original: Bool) -> some View {
    let automatic = model.suggestions.correction == word
    return Button {
      guard let proxy = model.proxy, model.suggestions.choose(word, in: proxy, capsLocked: capsLocked) else {
        return
      }
      // A suggestion edits the proxy directly, bypassing KeyboardKit's key release.
      if !capsLocked { (model.controller as? KeyboardInputViewController)?.setPreferredKeyboardCase() }
    } label: {
      Text(verbatim: original ? "“\(word)”" : word)
        .font(.system(size: DesignTokens.Typography.sizeTerm, weight: .regular))
        .foregroundStyle(BlurtTint.legend(scheme))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: DesignTokens.Metrics.termHeight)
        .background(
          automatic ? BlurtTint.field(scheme).opacity(DesignTokens.Metrics.opacityCorrection) : Color.clear,
          in: highlight
        )
        // Each half of the visible gap belongs to the nearest suggestion.
        .padding(.horizontal, DesignTokens.Metrics.styleChipGap)
        .frame(height: DesignTokens.Metrics.glyphHit)
        .keyboardHitArea()
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel(original ? "Keep \(word)" : "Use \(word)")
    .accessibilityHint(automatic ? "Press Space to accept this correction." : "")
  }
}
