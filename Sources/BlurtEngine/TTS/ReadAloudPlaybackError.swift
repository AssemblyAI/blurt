import Foundation

/// Why a read stopped part-way without being stopped by the user.
enum ReadAloudPlaybackError: Error, Equatable, LocalizedError {
  /// Queued audio stopped playing for `SelectionSpeaker.bufferStallTimeout`:
  /// no output device is advancing the clock, so the rest would never be heard.
  case stalled

  var errorDescription: String? {
    switch self {
    case .stalled:
      "Reading stopped because the audio output stopped playing."
    }
  }
}
