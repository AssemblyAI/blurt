import SwiftUI

/// Direct UIKit touch gesture for keyboard keys.
///
/// SwiftUI's `DragGesture(minimumDistance: 0)` waits on iOS 27's `_UIHostedWindow`
/// system gesture gates (~80 ms) and drops the second tap of rapid double-taps
/// (Shift Caps Lock, double-Space period, repeated letters). A `UIGestureRecognizer`
/// receives UIKit touch phases immediately and prevents host window double-tap or
/// gate recognizers from swallowing rapid key presses.
struct KeyTouchGesture: UIGestureRecognizerRepresentable {
  struct Sample {
    let location: CGPoint
    let translation: CGSize
  }

  let isEnabled: Bool
  let onChanged: (Sample) -> Void
  let onEnded: (Sample) -> Void
  let onCancelled: () -> Void

  init(
    isEnabled: Bool = true,
    onChanged: @escaping (Sample) -> Void,
    onEnded: @escaping (Sample) -> Void,
    onCancelled: @escaping () -> Void
  ) {
    self.isEnabled = isEnabled
    self.onChanged = onChanged
    self.onEnded = onEnded
    self.onCancelled = onCancelled
  }

  func makeUIGestureRecognizer(context _: Context) -> KeyTouchGestureRecognizer {
    let recognizer = KeyTouchGestureRecognizer()
    configure(recognizer)
    return recognizer
  }

  func updateUIGestureRecognizer(_ recognizer: KeyTouchGestureRecognizer, context _: Context) {
    configure(recognizer)
  }

  func handleUIGestureRecognizerAction(_ recognizer: KeyTouchGestureRecognizer, context _: Context) {
    // Touch callbacks run directly from UIKit's touch phase overrides so rapid
    // back-to-back taps cannot be coalesced before action dispatch.
    _ = recognizer
  }

  private func configure(_ recognizer: KeyTouchGestureRecognizer) {
    recognizer.isEnabled = isEnabled
    recognizer.onChanged = onChanged
    recognizer.onEnded = onEnded
    recognizer.onCancelled = onCancelled
  }
}
