/// Shift state for alphabetic keys.
package nonisolated enum KeyboardCase: Equatable, Hashable, Sendable {
  case lowercased
  case uppercased
  case capsLocked

  package var isUppercased: Bool {
    self != .lowercased
  }

  /// A letter key's text in this case. Digits and punctuation are unchanged.
  package func applied(to text: String) -> String {
    isUppercased ? text.uppercased() : text.lowercased()
  }
}
