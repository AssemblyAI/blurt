import Foundation

/// Only resume an explicitly requested app session or hands-free mode.
/// Opening Library should not activate the microphone for standalone dictation.
package nonisolated enum SessionAutoStart {
  /// Set while the user's last word on the session was the switch turning it off.
  package static let turnedOffKey = "SessionTurnedOff"

  /// A new session needs the user's opt-in and a keyboard that can use it.
  package static func shouldStart(windowOpen: Bool, setupComplete: Bool, handsFree: Bool, turnedOff: Bool) -> Bool {
    handsFree && setupComplete && !windowOpen && !turnedOff
  }

  package static func isTurnedOff(in defaults: UserDefaults = .standard) -> Bool {
    defaults.bool(forKey: turnedOffKey)
  }

  /// The user turned the session off (true) or asked for one (false).
  package static func setTurnedOff(_ turnedOff: Bool, in defaults: UserDefaults = .standard) {
    defaults.set(turnedOff, forKey: turnedOffKey)
  }
}
