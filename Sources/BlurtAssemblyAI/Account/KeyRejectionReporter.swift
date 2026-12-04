import AssemblyAI
public import BlurtEngine
public import Foundation

/// Wraps a transcriber to report a dictation the API refused for its key, so a
/// signed-in account can renew at once (`AssemblyAIAccount.keyWasRejected`)
/// instead of waiting for its scheduled renewal, and to name the refusal the
/// engine's way (`TranscriberError.credentialRejected`), which the pipeline
/// routes to the key as a setup blocker — the one route a pasted key, with no
/// account to renew, has to its fix. The dictation still fails: the utterance
/// can't be retried, because its audio was streamed as it was spoken.
///
/// What counts as a refused key is the SDK's call (`AssemblyAIError.isKeyRejected`);
/// every other error reaches the caller unchanged.
public struct KeyRejectionReporter: TranscriberProtocol {
  private let base: any TranscriberProtocol
  private let onRejected: @Sendable () -> Void

  @preconcurrency
  public init(_ base: any TranscriberProtocol, onRejected: @escaping @Sendable () -> Void) {
    self.base = base
    self.onRejected = onRejected
  }

  public func transcribe(
    frames: AsyncStream<Data>, sampleRate: Int, context: TranscriptionContext?, rewrite: RewriteMode?
  ) async throws -> DictationTranscript {
    do {
      return try await base.transcribe(frames: frames, sampleRate: sampleRate, context: context, rewrite: rewrite)
    } catch let error as AssemblyAIError {
      guard error.isKeyRejected else { throw error }
      onRejected()
      throw TranscriberError.credentialRejected
    }
  }

  public func warmUp() async {
    await base.warmUp()
  }
}
