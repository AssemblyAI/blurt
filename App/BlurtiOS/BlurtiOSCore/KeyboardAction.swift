/// Every action a key on the Blurt keyboard can perform.
package nonisolated enum KeyboardAction: Equatable, Hashable, Sendable {
  case character(String)
  case shift
  case capsLock
  case backspace
  case space
  case tab
  case primary(KeyboardReturnKey)
  case page(KeyboardPage)
  case emoji
  case nextKeyboard
  case dismissKeyboard
  case urlDomain
  case mic
}
