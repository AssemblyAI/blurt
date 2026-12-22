import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The quoted word stays on the left and a correction stays in the middle,
/// even when the checker has no further alternatives.
struct SpellingBar: View {
  private typealias Metrics = DesignTokens.Metrics

  static var contentOffset: CGFloat {
    if #available(iOS 26, *) {
      return Metrics.termOffset
    }
    return Metrics.termClassicOffset
  }

  let model: BlurtiOSCore.KeyboardModel
  let scheme: ColorScheme
  let capsLocked: Bool

  var body: some View {
    let suggestions = model.suggestions
    let choices = suggestions.choices(capsLocked: capsLocked)
    HStack(spacing: 0) {
      ForEach(0..<3) { index in
        Group {
          if index < choices.count {
            choice(choices[index], original: index == 0 && suggestions.original == choices[index])
          } else {
            Color.clear.accessibilityHidden(true)
          }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .overlay(alignment: .trailing) {
          if index < 2, suggestions.correction == nil { divider }
        }
      }
    }
  }

  private var divider: some View {
    let opacity = scheme == .dark ? Metrics.opacityDividerDark : Metrics.opacityDividerLight
    return Capsule()
      .fill(BlurtTint.legend(scheme).opacity(opacity))
      .frame(width: 1, height: Metrics.termDividerHeight)
      .offset(y: Self.contentOffset)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  @ViewBuilder private var highlight: some View {
    if #available(iOS 26, *) {
      let fill = Color.white.opacity(scheme == .dark ? Metrics.opacityAutoDark : Metrics.opacityAutoLight)
      Capsule(style: .continuous).fill(fill).frame(height: Metrics.termHighlightHeight)
    } else {
      let opacity = scheme == .dark ? Metrics.opacityClassicAutoDark : Metrics.opacityClassicAutoLight
      RoundedRectangle(cornerRadius: Metrics.termRadius, style: .continuous)
        .fill(Color.white.opacity(opacity))
        .frame(height: Metrics.termClassicHeight)
    }
  }

  private func choice(_ word: String, original: Bool) -> some View {
    let automatic = model.suggestions.correction == word
    let restore = model.suggestions.restoration == word
    return Button {
      guard let proxy = model.proxy, model.suggestions.choose(word, in: proxy, capsLocked: capsLocked) else {
        return
      }
      // A suggestion edits the proxy directly, bypassing KeyboardKit's key release.
      if !capsLocked { (model.controller as? KeyboardInputViewController)?.setPreferredKeyboardCase() }
    } label: {
      HStack(spacing: Metrics.keyGap) {
        if restore { Image(systemName: "arrow.uturn.backward").accessibilityHidden(true) }
        Text(verbatim: original ? "“\(word)”" : word)
      }
      .font(.system(size: DesignTokens.Typography.sizeTerm, weight: .regular))
      .foregroundStyle(BlurtTint.suggestion(scheme, automatic: automatic))
      .lineLimit(1)
      .minimumScaleFactor(0.75)
      .padding(.horizontal, Metrics.styleChipGap)
      .frame(minWidth: 0, maxWidth: .infinity)
      .background { if automatic { highlight } }
      // Move the artwork without moving the hit area into the first row of keys.
      .offset(y: Self.contentOffset)
      .frame(height: Metrics.glyphHit)
      .keyboardHitArea(BlurtTint.field(scheme))
    }
    .buttonStyle(KeyPressStyle())
    .accessibilityLabel(restore ? "Restore \(word)" : original ? "Keep \(word)" : "Use \(word)")
    .accessibilityHint(automatic ? "Press Space to accept this correction." : "")
  }
}
