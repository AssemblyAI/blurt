import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The bar as a field, in a key's own colours: × to leave, what has been
/// typed with a caret, ✓ to save. Return saves too. × and ✓ are the same
/// glyph keys as the +.
struct TermField: View {
  var model: BlurtiOSCore.KeyboardModel
  @EnvironmentObject private var keyboardContext: KeyboardContext

  var body: some View {
    let scheme = keyboardContext.colorScheme
    HStack(spacing: DesignTokens.Metrics.termGap) {
      GlyphKey(
        symbol: "xmark",
        tint: BlurtTint.legend(scheme),
        label: "Cancel",
        fill: BlurtTint.field(scheme)
      ) {
        model.cancelAddingTerm()
      }
      field(scheme)
      GlyphKey(
        symbol: "checkmark",
        tint: scheme == .dark ? DesignTokens.Keyboard.appCtaTextDark : DesignTokens.Keyboard.appCtaTextLight,
        label: "Save the key term",
        fill: BlurtTint.signal(scheme)
      ) { model.saveTerm() }
      .disabled(!model.canSaveTerm)
      .opacity(model.canSaveTerm ? 1 : DesignTokens.Metrics.opacityDisabled)
    }
    .padding(.horizontal, DesignTokens.Metrics.styleChipPad)
  }

  private func field(_ scheme: ColorScheme) -> some View {
    HStack(spacing: 0) {
      if let draft = model.termDraft, !draft.isEmpty {
        Text(draft).foregroundStyle(BlurtTint.legend(scheme))
        Caret(gap: .leading)
      } else {
        Caret(gap: .trailing)
        Text("New key term")
          .foregroundStyle(BlurtTint.legend(scheme).opacity(DesignTokens.Metrics.opacityPlaceholder))
      }
      Spacer(minLength: 0)
      if let warning = model.termWarning {
        Text(warning)
          .font(.caption.weight(.medium))
          .foregroundStyle(BlurtTint.legend(scheme))
          .padding(.leading, DesignTokens.Metrics.termGap)
          .layoutPriority(1)
      }
    }
    .font(.system(size: DesignTokens.Typography.sizeTerm, weight: DesignTokens.Typography.weightTerm))
    .lineLimit(1)
    .truncationMode(.head)
    .padding(.horizontal, DesignTokens.Metrics.termPad)
    .frame(maxWidth: .infinity)
    .frame(height: DesignTokens.Metrics.termHeight)
    .background(
      RoundedRectangle(cornerRadius: DesignTokens.Metrics.termRadius)
        .fill(BlurtTint.field(scheme))
        .strokeBorder(BlurtTint.edge(scheme), lineWidth: DesignTokens.Metrics.termBorder)
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Key term")
    .accessibilityValue([model.termDraft, model.termWarning].compactMap(\.self).joined(separator: ", "))
    .onChange(of: model.termWarning) { _, warning in
      if let warning { AccessibilityNotification.Announcement(warning).post() }
    }
  }
}
