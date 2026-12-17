import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// A stable target through press, recording and release. The gesture resets
/// even if iOS takes the touch away. VoiceOver activates a single tap.
struct MicKey: View {
  let model: BlurtiOSCore.KeyboardModel
  let actionHandler: any KeyboardActionHandler
  @EnvironmentObject private var keyboardContext: KeyboardContext
  @GestureState private var down = false

  var body: some View {
    let state = model.voiceState
    let dark = keyboardContext.colorScheme == .dark
    // Keep a single gesture owner across phase changes. A Group distributes
    // the gesture to its children and loses an in-progress hold at startup.
    HStack(spacing: DesignTokens.Metrics.keyGap) {
      if state.isReady {
        Image(systemName: state.isRecording ? "checkmark" : "waveform").accessibilityHidden(true)
      }
      Text(state.buttonTitle).lineLimit(1).minimumScaleFactor(0.8)
    }
    .padding(.horizontal, DesignTokens.Metrics.keyGap)
    .frame(width: DesignTokens.Metrics.voicebarButtonWidth)
    .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: .semibold))
    .foregroundStyle(dark ? DesignTokens.Keyboard.appCtaTextDark : DesignTokens.Keyboard.appCtaTextLight)
    .frame(height: DesignTokens.Metrics.voicebarHeight)
    .background(BlurtTint.signal(keyboardContext.colorScheme), in: Capsule())
    .opacity(state.isWorking && !state.isRecording ? 0 : 1)
    .allowsHitTesting(down || !state.isWorking || state.isRecording)
    .accessibilityHidden(state.isWorking && !state.isRecording)
    .brightness(down ? DesignTokens.Metrics.opacityPressBrighten : 0)
    .contentShape(Rectangle())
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
  }
}
