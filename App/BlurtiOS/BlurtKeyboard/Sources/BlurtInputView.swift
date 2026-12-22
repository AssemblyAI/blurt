import UIKit

/// Input view that enables Apple's system keyboard click sound via `UIDevice.current.playInputClick()`.
final class BlurtInputView: UIInputView, UIInputViewAudioFeedback {
  var enableInputClicksWhenVisible: Bool { true }
}
