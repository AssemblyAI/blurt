import BlurtiOSCore
import KeyboardKit

/// KeyboardKit's feedback, without its haptics while Settings › Haptic Feedback
/// is off. Key clicks are unaffected.
final class BlurtFeedbackService: StandardKeyboardFeedbackService {
  override func triggerHapticFeedback(_ feedback: KeyboardHapticFeedback) {
    if SharedStore.live.hapticFeedback { super.triggerHapticFeedback(feedback) }
  }
}
