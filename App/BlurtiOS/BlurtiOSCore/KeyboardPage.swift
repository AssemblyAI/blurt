/// The active key page on the Blurt keyboard.
package nonisolated enum KeyboardPage: String, Equatable, Hashable, Sendable, CaseIterable {
  case alphabetic
  case numeric
  case symbolic
  case numberPad
}
