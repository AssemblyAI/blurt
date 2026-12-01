import Foundation

enum RealtimeError: Error, Equatable, LocalizedError {
  /// The socket failed or the service closed it, with its reason.
  case connection(String)
  /// `finish` sent `Terminate` and no `Termination` came back in time, so the
  /// last turn's final may be missing from what was read.
  case terminationTimedOut

  var errorDescription: String? {
    switch self {
    case .connection(let reason):
      "The live transcription stopped: \(reason)"

    case .terminationTimedOut:
      "The live transcription didn't confirm its last words in time, so the end of the transcript may be missing."
    }
  }
}
