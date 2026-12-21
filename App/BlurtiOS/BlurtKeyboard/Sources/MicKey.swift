import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// One tap target for starting and finishing dictation.
struct MicKey: View {
  let model: BlurtiOSCore.KeyboardModel
  let actionHandler: any KeyboardActionHandler
  let canOpenApp: Bool
  @EnvironmentObject private var keyboardContext: KeyboardContext

  var body: some View {
    let state = model.voiceState
    let acceptsPress = !state.dimmed || (canOpenApp && !state.isReady)
    let scheme = keyboardContext.colorScheme
    let disabledFill = BlurtTint.legend(scheme).opacity(DesignTokens.Metrics.opacityDisabled)
    let diameter = DesignTokens.Metrics.glyphHit
    Image(systemName: state.isRecording ? "checkmark" : "mic.fill")
      .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: .semibold))
      .foregroundStyle(scheme == .dark ? DesignTokens.Keyboard.appCtaTextDark : DesignTokens.Keyboard.appCtaTextLight)
      .frame(width: diameter, height: diameter)
      .background(state.dimmed ? disabledFill : BlurtTint.signal(scheme), in: Circle())
      .keyboardHitArea(BlurtTint.field(scheme))
      .allowsHitTesting(acceptsPress)
      .onTapGesture {
        actionHandler.triggerFeedback(for: .press, on: .blurtMic)
        model.tapMic()
      }
      .accessibilityElement(children: .ignore)
      .accessibilityIdentifier("blurt-mic")
      .accessibilityLabel(state.accessibilityLabel)
      .accessibilityValue(state.accessibilityValue)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { model.tapMic() }
      .accessibilityHidden(!acceptsPress)
  }
}
