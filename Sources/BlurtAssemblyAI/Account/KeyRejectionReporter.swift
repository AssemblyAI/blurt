import BlurtEngine
import Foundation

/// Wraps a transcriber to report a dictation refused for its key, so a
/// signed-in account can renew at once (`AssemblyAIAccount.keyWasRejected`)
/// instead of waiting for its scheduled renewal, and the host can remember the
/// refusal (`APIKeyModel.rejectionRecorder()`). `onRejected` hears which key was
/// refused, as the error names it. The error still reaches the
/// caller unchanged: the utterance can't be retried, because its audio was
/// streamed as it was spoken.
///
/// It reports, and only reports: naming the refusal the engine's way
/// (`TranscriberError.credentialRejected`, from the SDK's
/// `AssemblyAIError.isKeyRejected`) is `AssemblyAITranscriber`'s job, so the
/// pipeline routes a refused key to the key with or without this wrapper.
struct KeyRejectionReporter: TranscriberProtocol {
  private let base: any TranscriberProtocol
  private let onRejected: @Sendable (CredentialFingerprint?) -> Void

  init(_ base: any TranscriberProtocol, onRejected: @escaping @Sendable (CredentialFingerprint?) -> Void) {
    self.base = base
    self.onRejected = onRejected
  }

  func transcribe(
    frames: AsyncStream<Data>, sampleRate: Int, context: TranscriptionContext?, rewrite: RewriteMode?
  ) async throws -> DictationTranscript {
    try await reportingRejection {
      try await base.transcribe(frames: frames, sampleRate: sampleRate, context: context, rewrite: rewrite)
    }
  }

  func transcribe(
    frames: AsyncStream<Data>,
    sampleRate: Int,
    context: TranscriptionContext?,
    rewrite: RewriteMode?,
    preview: (@Sendable (String) async -> Void)?
  ) async throws -> DictationTranscript {
    try await reportingRejection {
      try await base.transcribe(
        frames: frames, sampleRate: sampleRate, context: context, rewrite: rewrite, preview: preview
      )
    }
  }

  func warmUp() async {
    await base.warmUp()
  }

  private func reportingRejection(_ work: () async throws -> DictationTranscript) async throws -> DictationTranscript {
    do {
      return try await work()
    } catch TranscriberError.credentialRejected(let refused) {
      onRejected(refused)
      throw TranscriberError.credentialRejected(refused)
    }
  }
}
