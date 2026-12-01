import BlurtDesign
import BlurtiOSCore
import KeyboardKit
import SwiftUI

/// The mic at the trailing edge of the bar above the keys, when the user put it
/// there (`MicPlacement.bar`): the same glyph as the row's mic key
/// (`MicKey`), on a pill in a key's colour. Its touches go through the same
/// action handler as the row's key — finger down is the press, finger up
/// the lift, and the click with them — so a tap, a hold and a latch behave
/// exactly as they do in the row (`BlurtActionHandler`).
struct BarMicKey: View {
  var model: BlurtiOSCore.KeyboardModel
  var actionHandler: any KeyboardActionHandler
  @EnvironmentObject private var keyboardContext: KeyboardContext
  /// The finger is on the pill. A gesture state, so a touch the system takes
  /// away (a call, the keyboard dismissed mid-hold) lifts it too, and the
  /// lift reaches the handler as a release.
  @GestureState private var down = false

  var body: some View {
    let scheme = keyboardContext.colorScheme
    MicKey(model: model)
      .font(.system(size: DesignTokens.Typography.sizeGlyph, weight: DesignTokens.Typography.weightGlyph))
      .frame(width: DesignTokens.Metrics.micbarWidth, height: DesignTokens.Metrics.styleChipHeight)
      .background(Capsule().fill(BlurtTint.field(scheme)))
      .brightness(down ? DesignTokens.Metrics.opacityPressBrighten : 0)
      // The whole bar's height takes the touch, not only the pill.
      .frame(height: DesignTokens.Metrics.voicebarHeight)
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).updating($down) { _, isDown, _ in isDown = true })
      .onChange(of: down) { _, isDown in
        actionHandler.handle(isDown ? .press : .release, on: .blurtMic)
      }
      .accessibilityAddTraits(.isButton)
      // VoiceOver's double tap is a tap: no drag reaches the gesture above.
      .accessibilityAction { model.tapMic() }
  }
}
