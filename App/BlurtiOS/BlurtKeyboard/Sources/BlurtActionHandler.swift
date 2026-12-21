import BlurtiOSCore
import KeyboardKit

/// Route the emoji key and update spelling suggestions when a key edits text.
final class BlurtActionHandler: StandardKeyboardActionHandler {
  /// Set right after `init(controller:)`: a convenience initialiser cannot
  /// take a stored property, and the standard handler has no designated one
  /// short of its whole service list.
  var model: BlurtiOSCore.KeyboardModel?
  var field: KeyboardField?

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
      if gesture == .release { field?.emojiCategory = 0 }
      return
    }
    // A tap already inserted its space on release. The standard end
    // handler publishes another drag reset, redrawing every key before
    // the host sees the edit. Keep real drag cleanup and registered actions.
    if action == .space, gesture == .end, !keyboardContext.isSpacebarDragGestureActive,
      spacebarDragGestureStartPoint == nil, !canHandle(gesture, on: action)
    {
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
}
