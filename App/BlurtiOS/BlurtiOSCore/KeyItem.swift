package import CoreFoundation

/// One key cell in a keyboard row.
package nonisolated struct KeyItem: Equatable, Hashable, Sendable {
  /// Width specification for a single key cell in a keyboard row.
  package enum Width: Equatable, Hashable, Sendable {
    case input
    case available
    case percentage(CGFloat)
    case inputMultiple(CGFloat)
  }

  /// Legend alignment inside a key cap (iPad edge modifiers align to bottom corners).
  package enum Alignment: Equatable, Hashable, Sendable {
    case center
    case bottomLeading
    case bottomTrailing
  }

  package let action: KeyboardAction
  package let width: Width
  package let secondary: String?
  package let isModifier: Bool
  package let alignment: Alignment

  /// Stable accessibility label matching Apple's system keyboard labels for parity probes.
  package var accessibilityLabel: String {
    switch action {
    case .character(let text):
      text

    case .shift:
      "Shift"

    case .capsLock:
      "Caps Lock"

    case .backspace:
      "Delete"

    case .space:
      "space"

    case .tab:
      "Tab"

    case .primary(let key):
      key.accessibilityLabel

    case .page(.numeric), .page(.numberPad):
      "123"

    case .page(.symbolic):
      "symbols"

    case .page(.alphabetic):
      "ABC"

    case .emoji:
      "Emoji"

    case .nextKeyboard:
      "Next keyboard"

    case .dismissKeyboard:
      "Hide keyboard"

    case .urlDomain:
      ".com"

    case .mic:
      "Dictate"
    }
  }

  /// Accessibility identifier when probes look up a key by identifier.
  package var accessibilityIdentifier: String? {
    switch action {
    case .emoji:
      "emoji"

    case .space:
      "space"

    case .primary(.return):
      "return"

    default:
      nil
    }
  }

  package init(
    action: KeyboardAction,
    width: Width = .input,
    secondary: String? = nil,
    isModifier: Bool = false,
    alignment: Alignment = .center
  ) {
    self.action = action
    self.width = width
    self.secondary = secondary
    self.isModifier = isModifier
    self.alignment = alignment
  }
}
