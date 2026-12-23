/// The system keyboard's three key sounds.
package nonisolated enum KeyClick: Equatable, Sendable {
  case input
  case delete
  case modifier

  /// Apple's sound for this kind of key. The numbers are not documented,
  /// but the system keyboard and third-party ones have long used them.
  package var soundID: UInt32 {
    switch self {
    case .input:
      1_104

    case .delete:
      1_155

    case .modifier:
      1_156
    }
  }

  package init(_ action: KeyboardAction) {
    switch action {
    case .character, .space, .urlDomain, .mic:
      self = .input

    case .backspace:
      self = .delete

    case .shift, .capsLock, .tab, .primary, .page, .emoji, .nextKeyboard, .dismissKeyboard:
      self = .modifier
    }
  }
}
