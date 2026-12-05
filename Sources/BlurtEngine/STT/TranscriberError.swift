public import Foundation

/// Failures every transcriber names the same way, so the pipeline can act on
/// them without knowing the provider.
public enum TranscriberError: Error, Equatable, LocalizedError {
  /// The recording ended below `RecordingLimits.minPCMBytes`, so no request was
  /// completed — a belt on top of `DictationSession.performRelease`'s own guard
  /// rather than the only thing between a stray tap and a request billed for
  /// transcribing nothing. `awaitUpload` maps it to the same quiet `.idle` that
  /// guard produces, so whichever layer notices first the user sees the same
  /// nothing; the description is a backstop, not a message anyone is expected
  /// to read.
  case audioTooShort
  /// The provider refused the credential the request carried — mistyped,
  /// rotated, revoked or deleted. Not a fault in the dictation but in the
  /// setup: `DictationSession` lifts it to `BlurtError.apiKeyRejected`, a
  /// setup blocker the host routes to where the key is entered, instead of a
  /// red flash that every following press repeats. The dictation itself still
  /// fails: its audio was streamed as it was spoken, so there is nothing to
  /// retry with a better key.
  ///
  /// It names the key the request sent (nil when the transcriber can't tell),
  /// so a host remembering the refusal can tell it from a key saved since.
  case credentialRejected(CredentialFingerprint?)

  public var errorDescription: String? {
    switch self {
    case .audioTooShort:
      "That recording was too short to transcribe."

    case .credentialRejected:
      "The transcription service refused the API key."
    }
  }
}
