/// How far a file's transcription has got, for its progress bar.
public enum FileTranscriptionPhase: Sendable, Equatable {
  /// The file going up, with the share of its bytes sent so far, 0 to 1.
  case uploading(fractionSent: Double)
  /// Uploaded; the service is transcribing, for however long that takes —
  /// nothing measures it.
  case transcribing
}
