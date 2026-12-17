import Foundation

/// What the home screen says: the session, on
/// or off, and one line about it, rather than every phase of every dictation
/// (the keyboard shows those where the user is typing). Plus whether setup is
/// complete. Pure, so the wording is tested and the view only lays it out.
///
/// The session is read off the window's own record (`ListeningState`): the
/// same record the keyboard decides on, so the card and the orb can't disagree
/// about whether a press records.
package nonisolated struct HomeStatus: Equatable {
  /// How long a failed dictation's sentence stays on the card. Any change of
  /// the window's state clears it sooner, so a headline about a failure never
  /// outlives the session it happened in (DESIGN.md).
  package static let errorDwell: TimeInterval = 3

  /// The session is on: the window is open, opening, or waiting out an interruption.
  package let isOn: Bool
  package var label: String { "Dictation Session" }
  /// The line under it: what to do now, and how long the session lasts.
  package let message: String
  /// A dictation that failed, said plainly; nil when nothing did.
  package let error: String?
  /// A key, the microphone and the keyboard, all in place.
  package let isSetUp: Bool

  package init(
    state: ListeningState?,
    windowMinutes: Int,
    error: String?,
    micDenied: Bool,
    hasKey: Bool,
    needsFullAccess: Bool,
    micGranted: Bool,
    keyboard: KeyboardSetup
  ) {
    let keyboardSeen = keyboard == .ready
    let window = state?.window ?? .closed
    isOn = [.opening, .open, .interrupted].contains(window)
    if !isOn, !hasKey {
      message = "Connect to AssemblyAI in Settings."
    } else if micDenied {
      message = "Blurt needs microphone access to dictate. Turn it on in Settings."
    } else if !isOn, !micGranted {
      message = "Allow microphone access to dictate."
    } else if !isOn, keyboard == .missing {
      message = "Add the Blurt keyboard in Settings to dictate."
    } else if !isOn, needsFullAccess {
      message = "Turn on Allow Full Access for the Blurt keyboard."
    } else if !isOn, !keyboardSeen {
      message = "Hold the globe key in a text field and choose Blurt."
    } else {
      let ready = keyboardSeen && !needsFullAccess
      let instruction = ready ? "Tap Start on the Blurt keyboard." : "Finish setting up the Blurt keyboard."
      message = Self.message(window: window, state: state, windowMinutes: windowMinutes, instruction: instruction)
    }
    self.error = error
    isSetUp = hasKey && micGranted && keyboardSeen && !needsFullAccess
  }

  private static func message(
    window: ListeningState.Window, state: ListeningState?, windowMinutes: Int, instruction: String
  ) -> String {
    switch window {
    case .closed, .closing:
      return
        "Tap Start on the Blurt keyboard. A session keeps the microphone ready between dictations."

    case .opening:
      return "Starting the session…"

    case .interrupted:
      return "Microphone paused. If it doesn’t reconnect, turn the session off and on again."

    case .open:
      let minutes = state?.windowUntil == nil ? 0 : windowMinutes
      return "\(instruction) \(micLine(idle: state?.idle ?? .held, minutes: minutes))"
    }
  }

  /// The microphone disclosure must match the idle mode, even with no timeout.
  private static func micLine(idle: ListeningState.Idle, minutes: Int) -> String {
    if minutes <= ListeningWindowMachine.untilStopped {
      switch idle {
      case .held:
        return "The microphone stays on until you turn off Dictation Session."

      case .pip:
        return "The microphone is active only while you dictate. Turn off Dictation Session to end it."
      }
    }
    let timeout = "The session ends after \(KeepOpen.duration(minutes: minutes)) of inactivity."
    switch idle {
    case .held:
      return "The microphone stays on. \(timeout)"

    case .pip:
      return "\(timeout) The microphone is active only while you dictate."
    }
  }
}
