import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The active style's name at the bar's leading end: what the next dictation
/// will be styled with, as a small pill in a key's colours — a sparkle in the
/// signal green before the name, a ▾ after it. A tap opens the row of styles in the bar (`StylePicker`). Only while
/// ready and idle, and only with a style beside Default to pick
/// (`KeyboardModel.showsStyleChip`).
struct StyleKey: View {
  var model: BlurtiOSCore.KeyboardModel
  @EnvironmentObject private var keyboardContext: KeyboardContext

  var body: some View {
    let scheme = keyboardContext.colorScheme
    let name = model.styleMenu?.active.name ?? ""
    Button {
      model.toggleStylePicker()
    } label: {
      HStack(spacing: DesignTokens.Metrics.styleChipGap) {
        // Blurt's mark on Apple's bar: the sparkle in the signal green says
        // the name is a style the words will be written in.
        Image(systemName: "sparkles")
          .font(.system(size: DesignTokens.Typography.sizeStyleIcon, weight: DesignTokens.Typography.weightStyleIcon))
          .foregroundStyle(BlurtTint.signal(scheme))
          .accessibilityHidden(true)
        Text(name)
          .font(.system(size: DesignTokens.Typography.sizeStyle, weight: DesignTokens.Typography.weightStyle))
          .foregroundStyle(BlurtTint.legend(scheme))
          .lineLimit(1)
          .truncationMode(.tail)
        Image(systemName: "chevron.down")
          .font(.system(size: DesignTokens.Typography.sizeChevron, weight: DesignTokens.Typography.weightChevron))
          .foregroundStyle(BlurtTint.legend(scheme).opacity(DesignTokens.Metrics.opacityLegendMuted))
          .accessibilityHidden(true)
      }
      .styleChip(lit: true, scheme: scheme)
    }
    .buttonStyle(KeyPressStyle())
    // As wide as the name, up to the chip's cap; the rest of the bar stays the bar's.
    .frame(maxWidth: DesignTokens.Metrics.addtermChipMaxWidth, alignment: .leading)
    .accessibilityLabel("Style: \(name)")
    .accessibilityHint("Pick the style for your dictations")
    .accessibilityIdentifier("blurt-style")
  }
}

extension View {
  /// A style's pill: the name's height and side padding, filled in a key's
  /// colour while `lit` (the chip, the active style in the row), bare
  /// otherwise — flat, as the keys are. The touch area is the pill, not the
  /// space around it.
  func styleChip(lit: Bool, scheme: ColorScheme) -> some View {
    padding(.horizontal, DesignTokens.Metrics.styleChipPad)
      .frame(height: DesignTokens.Metrics.styleChipHeight)
      .background(Capsule().fill(lit ? BlurtTint.field(scheme) : .clear))
      .contentShape(Capsule())
  }

  /// No soft edge on a scroll view: iOS 26 blurs a scroll view's edges —
  /// its top and bottom too, whichever way it scrolls — and over a row as
  /// short as the bar's the blur covers every name in it.
  @ViewBuilder
  func crispScrollEdges() -> some View {
    if #available(iOS 26.0, *) {
      scrollEdgeEffectHidden(true, for: .all)
    } else {
      self
    }
  }
}
