/// Shift state for alphabetic keys.
package nonisolated enum KeyboardCase: Equatable, Hashable, Sendable {
  case lowercased
  case uppercased
  case capsLocked

  package var isUppercased: Bool {
    self != .lowercased
  }
}
