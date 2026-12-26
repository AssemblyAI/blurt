import UIKit.UIGestureRecognizerSubclass

/// Zero-delay touch recognizer for `KeyTouchGesture`.
///
/// Tracks a single touch from contact through lift without letting ancestor
/// window gesture gates or double-tap recognizers delay or cancel it.
final class KeyTouchGestureRecognizer: UIGestureRecognizer {
  var onChanged: ((KeyTouchGesture.Sample) -> Void)?
  var onEnded: ((KeyTouchGesture.Sample) -> Void)?
  var onCancelled: (() -> Void)?

  private var trackedTouch: UITouch?
  private var startLocation: CGPoint = .zero

  override init(target: Any?, action: Selector?) {
    super.init(target: target, action: action)
    cancelsTouchesInView = false
    delaysTouchesBegan = false
    delaysTouchesEnded = false
  }

  override func canPrevent(_: UIGestureRecognizer) -> Bool {
    false
  }

  override func canBePrevented(by _: UIGestureRecognizer) -> Bool {
    false
  }

  override func shouldRequireFailure(of _: UIGestureRecognizer) -> Bool {
    false
  }

  override func shouldBeRequiredToFail(by _: UIGestureRecognizer) -> Bool {
    false
  }

  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesBegan(touches, with: event)
    guard trackedTouch == nil, let touch = touches.first else {
      return
    }
    trackedTouch = touch
    startLocation = touch.location(in: view)
    state = .began
    onChanged?(KeyTouchGesture.Sample(location: startLocation, translation: .zero))
  }

  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesMoved(touches, with: event)
    guard let trackedTouch, touches.contains(trackedTouch) else {
      return
    }
    state = .changed
    onChanged?(sample(for: trackedTouch))
  }

  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesEnded(touches, with: event)
    guard let trackedTouch, touches.contains(trackedTouch) else {
      return
    }
    let finalSample = sample(for: trackedTouch)
    self.trackedTouch = nil
    state = .ended
    onEnded?(finalSample)
  }

  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
    super.touchesCancelled(touches, with: event)
    guard let trackedTouch, touches.contains(trackedTouch) else {
      return
    }
    self.trackedTouch = nil
    state = .cancelled
    onCancelled?()
  }

  override func reset() {
    trackedTouch = nil
    startLocation = .zero
    super.reset()
  }

  private func sample(for touch: UITouch) -> KeyTouchGesture.Sample {
    let location = touch.location(in: view)
    let translation = CGSize(width: location.x - startLocation.x, height: location.y - startLocation.y)
    return KeyTouchGesture.Sample(location: location, translation: translation)
  }
}
