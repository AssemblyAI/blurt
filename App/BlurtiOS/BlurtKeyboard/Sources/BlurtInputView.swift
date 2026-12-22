import UIKit

/// Lightweight transparent subview that enables Apple's system keyboard click sound
/// via `UIDevice.current.playInputClick()` without replacing `UIInputViewController`'s
/// native `UIInputView` (which owns the iOS 26 rounded glass container mask).
final class BlurtInputView: UIView, UIInputViewAudioFeedback {
  var enableInputClicksWhenVisible: Bool { true }
}
