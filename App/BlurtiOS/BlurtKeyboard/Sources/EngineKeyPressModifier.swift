import BlurtiOSCore
import CoreFoundation
import SwiftUI

/// Shared press / slide-off-cancel / teardown lifecycle for standalone keys
/// (`DigitPad`, `EmojiPalette`) driven directly by `KeyTouchGesture`.
struct EngineKeyPressModifier: ViewModifier {
  let action: KeyboardAction
  @Binding var press: KeyPressOrder.Press?
  let engine: BlurtKeyboardEngine
  let cancelDistance: CGFloat?

  func body(content: Content) -> some View {
    content
      .gesture(
        KeyTouchGesture(
          onChanged: { sample in
            if press == nil {
              press = engine.press(action)
            } else if let cancelDistance,
              abs(sample.translation.width) > cancelDistance || abs(sample.translation.height) > cancelDistance
            {
              clearPress()
            }
          },
          onEnded: { _ in
            if let press { engine.release(press) }
            press = nil
          },
          onCancelled: clearPress
        )
      )
      .onDisappear { clearPress() }
      .onChange(of: engine.state.gestureResetID) { clearPress() }
  }

  private func clearPress() {
    if let press { engine.cancel(press) }
    press = nil
  }
}

extension View {
  /// Slide-off distance (pt) that cancels a repeating backspace hold.
  static var backspaceCancelDistance: CGFloat { 60 }

  func engineKeyPress(
    _ action: KeyboardAction,
    press: Binding<KeyPressOrder.Press?>,
    engine: BlurtKeyboardEngine,
    cancelDistance: CGFloat? = nil
  ) -> some View {
    modifier(
      EngineKeyPressModifier(
        action: action,
        press: press,
        engine: engine,
        cancelDistance: cancelDistance
      )
    )
  }
}
