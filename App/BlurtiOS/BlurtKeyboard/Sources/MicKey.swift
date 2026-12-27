import BlurtDesign
import BlurtiOSCore
import SwiftUI

/// One tap target for starting and finishing dictation.
struct MicKey: View {
  let model: BlurtiOSCore.KeyboardModel
  let scheme: ColorScheme
  let onClick: () -> Void
  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion
  @State private var pressed = false

  var body: some View {
    let state = model.voiceState
    let disabledFill = BlurtTint.legend(scheme).opacity(DesignTokens.Metrics.opacityDisabled)
    let glyphTint = scheme == .dark ? DesignTokens.Keyboard.appCtaTextDark : DesignTokens.Keyboard.appCtaTextLight
    let diameter = DesignTokens.Metrics.glyphHit
    Circle()
      .fill(state.dimmed ? disabledFill : BlurtTint.signal(scheme))
      .frame(width: diameter, height: diameter)
      .overlay {
        Image(systemName: state.isRecording ? "checkmark" : "mic.fill")
          .accessibilityHidden(true)
          .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: .semibold))
          .foregroundStyle(glyphTint)
      }
      .brightness(pressed ? DesignTokens.Metrics.opacityPressBrighten : 0)
      .keyboardHighlight(pressed: pressed, reduceMotion: reduceMotion)
      .keyboardHitArea(BlurtTint.field(scheme))
      .allowsHitTesting(!state.dimmed)
      .gesture(
        KeyTouchGesture(
          isEnabled: !state.dimmed,
          onChanged: { _ in
            guard !pressed else {
              return
            }
            pressed = true
            onClick()
            model.tapMic()
          },
          onEnded: { _ in pressed = false },
          onCancelled: { pressed = false }
        )
      )
      .onChange(of: state.dimmed) { _, dimmed in
        if dimmed { pressed = false }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityIdentifier("blurt-mic")
      .accessibilityLabel(state.accessibilityLabel)
      .accessibilityValue(state.activity ?? "")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { model.tapMic() }
      .accessibilityHidden(state.dimmed)
  }
}
