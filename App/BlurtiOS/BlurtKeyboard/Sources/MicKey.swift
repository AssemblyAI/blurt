import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// Keep one visible mic and one gesture owner through every phase. A hold
/// that starts before recording must still deliver its release.
struct MicKey: View {
  let model: BlurtiOSCore.KeyboardModel
  let actionHandler: any KeyboardActionHandler
  let canOpenApp: Bool
  @EnvironmentObject private var keyboardContext: KeyboardContext
  @GestureState private var down = false

  var body: some View {
    let state = model.voiceState
    let acceptsPress = (state.isReady || canOpenApp) && (!state.isWorking || state.isRecording)
    let scheme = keyboardContext.colorScheme
    let diameter = DesignTokens.Metrics.glyphHit
    Image(systemName: "mic.fill")
      .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: .semibold))
      .foregroundStyle(scheme == .dark ? DesignTokens.Keyboard.appCtaTextDark : DesignTokens.Keyboard.appCtaTextLight)
      .frame(width: diameter, height: diameter)
      .background(BlurtTint.signal(scheme), in: Circle())
      .keyboardHitArea(BlurtTint.field(scheme))
      .allowsHitTesting(down || acceptsPress)
      .gesture(DragGesture(minimumDistance: 0).updating($down) { _, pressed, _ in pressed = true })
      .onChange(of: down) { _, pressed in
        actionHandler.handle(pressed ? .press : .release, on: .blurtMic)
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
