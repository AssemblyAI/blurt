import UIKit.UIGestureRecognizerSubclass

/// Shared zero-delay `UIGestureRecognizer` base for keyboard keys so ancestor
/// `_UIHostedWindow` gesture gates or double-tap recognizers never delay or
/// cancel rapid key presses.
class ImmediateTouchRecognizer: UIGestureRecognizer {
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
}
