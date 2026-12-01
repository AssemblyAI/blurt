public import Foundation

/// The file-transcription seam: a recording or a dropped file, of any length,
/// to a transcript (`TranscriptsModel`). A provider package conforms
/// (`BlurtAssemblyAI`'s `FileTranscriber`, over AssemblyAI's async API).
public protocol FileTranscribing: Sendable {
  /// The transcript of the file at `url`. `onPhase` hears the upload's
  /// progress, then transcription as it starts.
  func transcribe(
    fileAt url: URL,
    onPhase: @escaping @Sendable (FileTranscriptionPhase) -> Void
  ) async throws -> FileTranscription
}
