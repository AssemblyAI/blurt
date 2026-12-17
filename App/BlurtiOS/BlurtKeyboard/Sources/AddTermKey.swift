import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// Highlight a word to add it in one tap or hold to edit its spelling.
struct AddTermKey: View {
  var model: BlurtiOSCore.KeyboardModel
  @EnvironmentObject private var keyboardContext: KeyboardContext
  /// Lit while a finger is on the chip. A gesture state, so a touch the
  /// system takes away (a call, the keyboard dismissed mid-press) unlights it
  /// too; a plain state would stay lit.
  @GestureState private var pressed = false
  @State private var held = false

  var body: some View {
    let scheme = keyboardContext.colorScheme
    if let term = model.selectedTerm {
      chip(term, scheme: scheme)
    }
  }

  private var saved: Bool { model.termSavedAt != nil }

  private static func muted(_ scheme: ColorScheme) -> Color {
    BlurtTint.legend(scheme).opacity(DesignTokens.Metrics.opacityLegendMuted)
  }

  /// The chip: the highlighted word, ready to add with one tap.
  private func chip(_ term: String, scheme: ColorScheme) -> some View {
    let known = model.selectedTermIsKnown
    return HStack(spacing: DesignTokens.Metrics.addtermChipGap) {
      Text(known ? (saved ? "Added" : "In Dictionary") : "Add to Dictionary")
        .font(.system(size: DesignTokens.Typography.sizeTerm, weight: DesignTokens.Typography.weightTerm))
        .foregroundStyle(BlurtTint.legend(scheme))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
      glyph(known ? "checkmark" : "plus", tint: known && !saved ? Self.muted(scheme) : BlurtTint.signal(scheme))
    }
    .padding(.horizontal, DesignTokens.Metrics.addtermChipPad)
    .frame(height: DesignTokens.Metrics.termHeight)
    .frame(maxWidth: DesignTokens.Metrics.addtermChipMaxWidth)
    .background(
      RoundedRectangle(cornerRadius: DesignTokens.Metrics.termRadius)
        .fill(BlurtTint.field(scheme))
        .strokeBorder(BlurtTint.edge(scheme), lineWidth: DesignTokens.Metrics.termBorder)
    )
    .frame(height: DesignTokens.Metrics.voicebarHeight)
    .brightness(pressed ? DesignTokens.Metrics.opacityPressBrighten : 0)
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(known ? "“\(term)” is in the Blurt dictionary" : "Add to Dictionary")
    .accessibilityValue(known ? "" : term)
    .accessibilityHint(known ? "Dismiss this suggestion" : "Hold to edit it first")
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier("blurt-add-selected")
    .accessibilityAction { model.addSelectedTerm() }
    .accessibilityAction(named: "Edit before adding") { model.beginAddingTerm() }
    // A hold opens the field with the word in it. The system's long press:
    // it fails on its own when the finger travels or the touch is taken
    // away, so no timer of ours can open the field after the finger is gone.
    .simultaneousGesture(
      LongPressGesture(minimumDuration: DesignTokens.Motion.chipHold, maximumDistance: KeyboardInteraction.tapTravel)
        .onEnded { _ in
          held = true
          model.beginAddingTerm()
        }
    )
    // A tap adds; a touch that travelled, or one the hold already answered,
    // does nothing.
    .simultaneousGesture(
      DragGesture(minimumDistance: 0)
        .updating($pressed) { _, state, _ in state = true }
        .onEnded { value in
          defer { held = false }
          guard !held,
            KeyboardInteraction.isTap(width: value.translation.width, height: value.translation.height)
          else {
            return
          }
          model.addSelectedTerm()
        }
    )
  }

  private func glyph(_ symbol: String, tint: Color) -> some View {
    Image(systemName: symbol)
      .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: DesignTokens.Typography.weightGlyph))
      .foregroundStyle(tint)
      // Decoration: the chip it sits in is one element whose label already says
      // whether the word is added or known.
      .accessibilityHidden(true)
  }
}
