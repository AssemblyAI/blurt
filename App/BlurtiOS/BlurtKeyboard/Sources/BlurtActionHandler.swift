import BlurtiOSCore
import KeyboardKit

/// KeyboardKit handles typing. Blurt handles the mic and updates spelling
/// suggestions when a key changes the host text.
final class BlurtActionHandler: StandardKeyboardActionHandler {
  /// Set right after `init(controller:)`: a convenience initialiser cannot
  /// take a stored property, and the standard handler has no designated one
  /// short of its whole service list.
  var model: BlurtiOSCore.KeyboardModel?
  var field: KeyboardField?
  /// The mic's finger is down: a lift anywhere — off the key too — is a lift.
  private var micPressed = false

  /// The gestures on which the standard handler edits the host's text.
  private static func editsHost(_ gesture: Keyboard.Gesture, on action: KeyboardAction) -> Bool {
    switch (gesture, action) {
    case (.release, .character), (.release, .space), (.release, .primary), (.release, .emoji), (.release, .text),
      (.press, .backspace), (.repeatPress, .backspace):
      true

    default:
      false
    }
  }

  override func handle(_ gesture: Keyboard.Gesture, on action: KeyboardAction) {
    guard let model else {
      super.handle(gesture, on: action)
      return
    }
    if action == .blurtEmoji {
      if gesture == .press { triggerFeedback(for: gesture, on: action) }
      if gesture == .release { field?.showingEmoji = true }
      return
    }
    if action == .blurtMic {
      handleMic(gesture, model: model)
      return
    }
    let edits = Self.editsHost(gesture, on: action)
    if edits, let proxy = model.proxy {
      if action == .backspace, model.suggestions.undo(in: proxy) {
        triggerFeedback(for: gesture, on: action)
        return
      }
      if action == .space {
        model.suggestions.correct(before: " ", in: proxy)
      } else if case .character(let character) = action {
        model.suggestions.correct(before: character, in: proxy)
      }
    }
    super.handle(gesture, on: action)
    if edits { model.hostEdited() }
  }

  /// The mic: finger down presses, finger up lifts — tap against hold is the
  /// handshake's to decide from the stamps. The key clicks on the press as
  /// every key does; what the dictation does from there has its own haptics
  /// (`KeyboardModel+Phase`).
  private func handleMic(_ gesture: Keyboard.Gesture, model: BlurtiOSCore.KeyboardModel) {
    switch gesture {
    case .press:
      triggerFeedback(for: gesture, on: .blurtMic)
      micPressed = true
      model.micDown()

    case .release, .end:
      guard micPressed else {
        return
      }
      micPressed = false
      model.micUp()

    default:
      break
    }
  }
}
