import BlurtEngine
import Foundation

/// Why a microphone couldn't open or start. Each case is its own sentence,
/// for the home screen; `CaptureFailure` turns each into the keyboard's
/// `FailureReason`. `CaptureFailureWording` tells the engine the sentence is
/// written for the user, so a failed phase says it without the
/// "Audio capture failed: …" prefix.
nonisolated enum ListeningSourceFailure: LocalizedError, CaptureFailureWording, Equatable {
  /// A press arrived with no listening window open — the keyboard's job is to
  /// open the app first, so this is a plumbing fault, not a user error.
  case windowClosed
  /// The phone has no audio input at all.
  case noInputDevice
  case startTimedOut
  /// iOS has the input: a call, Siri, another app recording. `reason` is the
  /// system's name for why.
  case interrupted(reason: String)
  /// The capture session died while running; `code` is the system's.
  case runtimeError(code: Int)
  /// The session refused its input or output; `code` is the system's, 0 when
  /// it gave none.
  case configureFailed(code: Int)
  /// The microphone came up and delivered only digital silence.
  case inputSilent
  /// An interruption ended and the session didn't come back.
  case couldNotResume
  /// A parked start from the background that iOS refused: the session was
  /// left not running with no interruption to blame, and `code` is the error
  /// it posted, 0 when it posted none. The remedy is the foreground.
  case backgroundStartRefused(code: Int)

  var errorDescription: String? {
    switch self {
    case .windowClosed:
      "The session is off."

    case .startTimedOut:
      "The microphone took too long to start. Try again."

    case .noInputDevice:
      "No microphone is available."

    case .interrupted:
      "A call or another app is using the microphone. Try again when it’s available."

    case .runtimeError:
      "The microphone stopped working. Try dictating again."

    case .configureFailed:
      "Blurt couldn’t start the microphone. Try again."

    case .inputSilent:
      "Blurt isn’t receiving audio. Check your microphone and try again."

    case .couldNotResume:
      "Blurt couldn’t reconnect to the microphone. Restart your dictation session."

    case .backgroundStartRefused:
      "Open Blurt to start the microphone."
    }
  }
}
